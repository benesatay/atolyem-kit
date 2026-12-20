import Foundation
@testable import AtolyemKit

/// Bulutun yerine geçen bellek. Uygulamaların yaptığı gibi arşivin ve kuralların döndürdüğü kayıtları yazar; en yeni iş önce.
final class MemoryCloud {
    let store: ArchiveStore
    private(set) var jobs: [PrintJob] = []
    private(set) var filaments: [Filament] = []
    /// En yeni sürüm önce.
    private(set) var versions: [ArchiveVersion] = []
    private(set) var projects: [Project] = []
    private(set) var feedback: [CatalogFeedback] = []
    private(set) var builds: [PrintBuild] = []
    private(set) var lastObservation: JobObservation?

    init(store: ArchiveStore, jobs: [PrintJob] = []) { self.store = store; self.jobs = jobs }

    func job(_ id: String) throws -> PrintJob {
        guard let job = jobs.first(where: { $0.id == id }) else { throw ArchiveError("İş yok") }
        return job
    }

    func spool(_ id: String) -> Filament? { filaments.first { $0.id == id } }

    func version(_ id: String) throws -> ArchiveVersion {
        guard let version = versions.first(where: { $0.id == id }) else { throw ArchiveError("Sürüm bulunamadı; liste yenilendikten sonra yeniden deneyin.") }
        return version
    }

    @discardableResult
    func importVersion(project: String, variant: String, modelPath: String, slicedPath: String, source: String = "", note: String = "") throws -> ArchiveVersion {
        let version = try store.importVersion(project: project, variant: variant, modelPath: modelPath, slicedPath: slicedPath, source: source, note: note)
        write(version)
        return version
    }

    /// `model` yoksa dilim kendi kaynağıdır; yazıcıdan alınan baskılar böyle saklanır.
    @discardableResult
    func addVersion(project: String = "test", variant: String, model: String?, sliced: String) throws -> ArchiveVersion {
        let version = try store.locked { try store.addVersion(project: project, variant: variant, modelPath: model, slicedPath: sliced, source: "", note: "") }
        write(version)
        return version
    }

    func createProject(id: String, title: String) throws -> Project {
        let project = try store.createProject(id: id, title: title)
        projects.append(project)
        return project
    }

    func saveRecipe(versionID: String, recipe: PreparationRecipe) throws {
        write(try store.saveRecipe(version(versionID), recipe: recipe))
    }

    func setSource(versionID: String, url: String) throws {
        if let updated = try store.setSource(version(versionID), url: url) { write(updated) }
    }

    @discardableResult
    func addFilament(brand: String, material: String, color: String, hex: String, profile: String = "", status: FilamentStatus = .available,
                     label: String = "", limits: FilamentLimits = FilamentLimits(), remaining: Double? = nil) throws -> Filament {
        let spool = try FilamentRules.validated(Filament(id: Filament.newID(), brand: brand, material: material, color: color, hex: hex, profile: profile,
                                                         created: "", status: status, label: label, limits: limits, remaining: remaining))
        filaments.append(spool)
        return spool
    }

    func updateFilament(_ spool: Filament) throws {
        let saved = try FilamentRules.validated(spool)
        try FilamentRules.validateEdit(from: self.spool(spool.id), to: saved, jobs: jobs)
        write([saved])
    }

    func deleteFilament(_ id: String) throws {
        try FilamentRules.validateDelete(id, jobs: jobs)
        filaments.removeAll { $0.id == id }
    }

    /// Bitiş ve iptal raporunda işin kimliği.
    @discardableResult
    func observe(serial: String, report: PrinterReport) throws -> String? {
        let result = try store.observe(serial: serial, report: report, jobs: jobs)
        lastObservation = result
        if let job = result.job { write(job) }
        if let removed = result.removed {
            jobs.removeAll { $0.id == removed.id }
            write(FilamentRules.release(removed, inventory: filaments, jobs: jobs))
        }
        return result.ended ? result.job?.id : nil
    }

    /// Uygulamanın bitişte yaptığı düşüm: son gözlemin ilerlemesi ve makara bitişiyle.
    @discardableResult
    func consume(jobID: String, grams: Double?) throws -> Bool {
        let observed = lastObservation ?? JobObservation()
        guard let result = FilamentRules.consume(try job(jobID), grams: grams, progress: observed.progress, runout: observed.runout,
                                                 inventory: filaments, jobs: jobs) else { return false }
        write(result.job); write(result.filaments)
        return true
    }

    func reserveSend(versionID: String, serial: String, fileName: String, filamentIDs: [String] = [], plate: Int = 1,
                     intent: BuildIntent = .automatic) throws {
        let result = try store.reserveSend(version: version(versionID), serial: serial, fileName: fileName, filamentIDs: filamentIDs, plate: plate,
                                           inventory: filaments, jobs: jobs, builds: builds, intent: intent)
        write(result.job); write(result.filaments); write(result.build)
    }

    func linkBuild(jobID: String, plate: Int? = nil, intent: BuildIntent = .automatic) throws {
        let job = try job(jobID)
        let result = try store.linkBuild(job: job, version: version(job.version_id ?? ""), plate: plate, builds: builds, jobs: jobs, intent: intent)
        write(result.job); write(result.build)
    }

    func reconcileBuilds() {
        let result = store.reconcileBuilds(versions: versions, builds: builds, jobs: jobs)
        result.jobs.forEach(write); result.builds.forEach(write)
    }

    func build(_ id: String) throws -> PrintBuild {
        guard let build = builds.first(where: { $0.id == id }) else { throw ArchiveError("İş yok") }
        return build
    }

    func reviewBuild(_ id: String, liked: Bool) throws { write(try BuildRules.review(build(id), liked: liked, jobs: jobs)) }

    func assignPlate(jobID: String, plate: Int) throws {
        let job = try job(jobID)
        write(try BuildRules.assign(job, plate: plate, in: build(job.build_id ?? "")))
    }

    func removeVersion(_ id: String) throws {
        let removed = try store.removeVersion(version(id), jobs: jobs)
        jobs.removeAll { removed.contains($0.id) }
        versions.removeAll { $0.id == id }
    }

    func setFinal(_ id: String) throws {
        let result = try store.setFinal(version(id), versions: versions, jobs: jobs)
        result.versions.forEach(write)
        if let printed = result.feedback { feedback.removeAll { $0.id == printed.id }; feedback.append(printed) }
    }

    func cancelSend(serial: String) throws {
        guard let id = try store.cancelSend(serial: serial), let job = jobs.first(where: { $0.id == id }) else { return }
        jobs.removeAll { $0.id == id }
        write(FilamentRules.release(job, inventory: filaments, jobs: jobs))
    }

    func assignFilaments(jobID: String, filamentIDs: [String], plate: Int) throws {
        let result = try FilamentRules.assign(filamentIDs, plate: plate, to: job(jobID), inventory: filaments, jobs: jobs)
        write(result.job); write(result.filaments)
    }

    func answerFilamentCheck(jobID: String, checks: [FilamentCheck], plate: Int = 1) throws {
        let result = try FilamentRules.answer(checks, plate: plate, for: job(jobID), inventory: filaments, jobs: jobs)
        write(result.job); write(result.filaments)
    }

    func dismissFilamentCheck(jobID: String) throws {
        let result = try FilamentRules.dismiss(job(jobID), inventory: filaments, jobs: jobs)
        write(result.job); write(result.filaments)
    }

    func prepared(_ versionID: String) throws -> String {
        let job = try store.prepared(version(versionID))
        write(job)
        return job.id
    }

    func linkJob(_ id: String, versionID: String) throws { write(try store.linkJob(job(id), version: version(versionID))) }

    func review(_ id: String, verdict: String, note: String = "") throws {
        let result = try store.review(job(id), verdict: verdict, note: note, versions: versions)
        write(result.job); result.versions.forEach(write)
        if let printed = result.feedback { feedback.removeAll { $0.id == printed.id }; feedback.append(printed) }
    }

    func archivePrinted(jobID: String, file: String, name: String) throws -> ArchiveVersion? {
        guard let printed = try store.archivePrinted(job: job(jobID), file: file, name: name, versions: versions) else { return nil }
        write(printed.job)
        if printed.isNew { write(printed.version) }
        if let project = printed.project { projects.append(project) }
        return printed.version
    }

    /// Uygulamaların gözlenen işi buluta yazması gibi; testler buluttaki eski kaydı kurar.
    func write(_ job: PrintJob) {
        if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index] = job } else { jobs.insert(job, at: 0) }
    }

    private func write(_ build: PrintBuild) {
        if let index = builds.firstIndex(where: { $0.id == build.id }) { builds[index] = build } else { builds.insert(build, at: 0) }
    }

    private func write(_ version: ArchiveVersion) {
        if let index = versions.firstIndex(where: { $0.id == version.id }) { versions[index] = version } else { versions.insert(version, at: 0) }
    }

    private func write(_ spools: [Filament]) {
        for spool in spools {
            if let index = filaments.firstIndex(where: { $0.id == spool.id }) { filaments[index] = spool } else { filaments.append(spool) }
        }
    }
}
