import Foundation

extension ArchiveStore {
    // İş kuralı: docs/memory-bank/print-builds.md (PB-11).
    public func printLesson(for job: PrintJob) throws -> PrintLesson? {
        try locked {
            guard job.isEnded, job.isLinked, let project = job.project, let version = job.version_id else { return nil }
            guard project.components(separatedBy: "/").allSatisfy(ArchiveFiles.isSingleComponent),
                  ArchiveFiles.isSingleComponent(job.id), ArchiveFiles.isSingleComponent(version) else {
                throw ArchiveError("Geçersiz proje veya baskı kimliği.")
            }
            let path = projectsPath + "/" + project + "/diagnostics/print_results/" + job.id + ".json"
            guard let data = try readPrintLesson(path) else { return nil }
            guard let lesson = try? JSONDecoder().decode(PrintLesson.self, from: data) else {
                throw ArchiveError("Baskı sonucu geçerli biçimde kaydedilmemiş.")
            }
            try lesson.validate(for: job)
            return lesson
        }
    }

    private func readPrintLesson(_ path: String) throws -> Data? {
        // Ara klasörlerden biri de bağlantı olabilir. Boyut ve türü okumada kullandığımız tanıtıcıda denetliyoruz.
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw ArchiveError("Baskı sonucuna güvenli biçimde erişilemedi.")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let limit = 32 * 1024
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              info.st_size > 0, info.st_size <= limit,
              let data = try? handle.read(upToCount: limit + 1), data.count == info.st_size else {
            throw ArchiveError("Baskı sonucu okunamadı veya 32 KiB sınırını aşıyor.")
        }
        return data
    }
}
