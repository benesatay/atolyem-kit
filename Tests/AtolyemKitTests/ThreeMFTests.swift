import XCTest
@testable import AtolyemKit

/// Test 3MF'leri `Tests/Fixtures` altındadır: `model.3mf` ve `sliced.gcode.3mf` Bambu Studio gibi DEFLATE ile,
/// bozuk örnekler tek bir kuralı çiğneyecek şekilde üretildi. `plates.gcode.3mf` iki plaka ve yalnız 2. plakanın
/// süre tahminini taşıyan bir `slice_info.config` içerir.
final class ThreeMFTests: XCTestCase {
    private func assertRejected(_ name: String, sliced: Bool = false, _ message: String, line: UInt = #line) {
        XCTAssertThrowsError(try ThreeMF.validate(Fixture.file(name), sliced: sliced), line: line) { error in
            XCTAssertEqual((error as? ArchiveError)?.message, message, line: line)
        }
    }

    func testPreviewUsesGlobalOrSinglePlateAndValidatesArchive() throws {
        XCTAssertNotNil(try ThreeMF.preview(Fixture.file("preview-single.3mf")))
        XCTAssertNotNil(try ThreeMF.preview(Fixture.file("preview-global.3mf")))
        XCTAssertNil(try ThreeMF.preview(Fixture.file("preview-multiple.3mf")))
        XCTAssertNil(try ThreeMF.preview(Fixture.file("model.3mf")))
        XCTAssertNil(try ThreeMF.preview(Fixture.file("preview-oversized.3mf")))
        XCTAssertThrowsError(try ThreeMF.preview(Fixture.file("preview-unsafe.3mf")))
        XCTAssertThrowsError(try ThreeMF.preview(Fixture.file("corrupt.3mf")))
    }

    func testCoverIdentityRequiresExplicitModelURL() {
        XCTAssertEqual(ExternalLinks.makerWorldModelID("https://makerworld.com/en/models/123-name#profileId-456"), "123")
        for source in ["", "123", "https://evil.example/en/models/123", "https://makerworld.com/en/models/123abc",
                       "https://makerworld.com/en/models/123/extra", "https://user@makerworld.com/en/models/123"] {
            XCTAssertNil(ExternalLinks.makerWorldModelID(source), source)
        }
    }

    func testValidFilesReturnDigest() throws {
        XCTAssertEqual(try ThreeMF.validate(Fixture.file("model.3mf")), try ArchiveFiles.sha256(Fixture.file("model.3mf")))
        XCTAssertNoThrow(try ThreeMF.validate(Fixture.file("sliced.gcode.3mf"), sliced: true))
    }

    func testUnsafeEntriesAreRejected() {
        let unsafe = "3MF güvenli olmayan dosya yolları veya şifreli içerik taşıyor."
        assertRejected("traversal.3mf", unsafe)
        assertRejected("backslash.3mf", unsafe)
        assertRejected("symlink.3mf", unsafe)
        assertRejected("encrypted.3mf", unsafe)
        assertRejected("duplicate.3mf", "3MF içinde yinelenen dosya adı var.")
    }

    func testContentRequirements() {
        assertRejected("model.3mf", sliced: true, "Dilimlenmiş dosyada .gcode bulunamadı. Studio’dan dilimlenmiş tabla dışa aktarın.")
        assertRejected("corrupt.3mf", "3MF bütünlük kontrolü başarısız; dosyayı Studio’dan yeniden kaydedip seçin.")
        assertRejected("not_a_zip.3mf", "Geçerli bir 3MF arşivi değil; Studio’nun kaydettiği .3mf dosyasını seçin.")
    }

    func testEditableFileNeedsModel() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("plate.3mf").path
        try FileManager.default.copyItem(atPath: Fixture.file("sliced.gcode.3mf"), toPath: copy)
        XCTAssertNoThrow(try ThreeMF.validate(copy))
        let renamed = dir.appendingPathComponent("plate.zip").path
        try FileManager.default.copyItem(atPath: copy, toPath: renamed)
        XCTAssertThrowsError(try ThreeMF.validate(renamed))
    }

    func testCRC32MatchesKnownValue() {
        var crc = CRC32()
        crc.update(Data("123456789".utf8))
        XCTAssertEqual(crc.value, 0xCBF4_3926)
    }

    func testPlatesReadNumbersAndPrediction() throws {
        XCTAssertNoThrow(try ThreeMF.validate(Fixture.file("plates.gcode.3mf"), sliced: true))
        XCTAssertEqual(try ThreeMF.plates(Fixture.file("plates.gcode.3mf")), [SlicedPlate(number: 1, seconds: nil), SlicedPlate(number: 2, seconds: 3127)])
        XCTAssertEqual(try ThreeMF.plates(Fixture.file("sliced.gcode.3mf")), [SlicedPlate(number: 1, seconds: nil)])
        XCTAssertEqual(try ThreeMF.plates(Fixture.file("model.3mf")), [])
    }

    func testSourcePlatesReadNumberAndNameOnlyFromThePlateBlock() throws {
        XCTAssertEqual(try ThreeMF.sourcePlates(Fixture.file("preparation-plates.3mf")),
                       [SourcePlate(number: 1, name: "test"), SourcePlate(number: 2, name: "Smart_govde_01"), SourcePlate(number: 3, name: "Smart_govde_02")])
        XCTAssertEqual(try ThreeMF.sourcePlates(Fixture.file("preparation.3mf")), [])
    }

    /// `single-plate.gcode.3mf` Studio'nun `--slice 3` çıktısının biçimidir: `<filament>` yok, katman listesi var.
    func testSinglePlateOutputReadsSlotsFromLayerListAndSummarisesTheGcodeConfig() throws {
        let path = Fixture.file("single-plate.gcode.3mf")
        XCTAssertNoThrow(try ThreeMF.validate(path, sliced: true))
        XCTAssertEqual(try ThreeMF.plates(path), [SlicedPlate(number: 3, seconds: 13824, filamentSlots: [1])])
        XCTAssertEqual(try ThreeMF.plateSummaries(path), [SlicedPlateSummary(
            number: 3, name: "Smart_govde_02", seconds: 13824, grams: 80.57, layerHeight: 0.2, nozzleTemperatures: [1: 230],
            bedType: "Textured PEI Plate", bedTemperature: 55, printerModel: "N2S")])
        let multi = try ThreeMF.plateSummaries(Fixture.file("prepared.gcode.3mf"))
        XCTAssertEqual(multi.map(\.number), [1, 2])
        XCTAssertEqual(multi[1].grams, 12.40)
        XCTAssertNil(multi[1].layerHeight)
        XCTAssertNil(multi[1].bedTemperature)
    }

    /// Studio 2.09 tek plaka çıktısında son katman için boş `filament_list` yazar; kullanılan yuva yine okunur.
    func testEmptyLayerFilamentListDoesNotInvalidateThePlate() {
        func slots(_ layers: String) -> [Int: [Int]] {
            PlateFilaments.slots(Data("<config><plate><metadata key=\"index\" value=\"2\"/><layer_filament_lists>\(layers)</layer_filament_lists></plate></config>".utf8))
        }
        let used = "<layer_filament_list filament_list=\"0\" layer_ranges=\"0 23\" />"
        XCTAssertEqual(slots(used + "<layer_filament_list filament_list=\"\" layer_ranges=\"24 24\" />"), [2: [1]])
        XCTAssertEqual(slots(used + "<layer_filament_list filament_list=\"x\" layer_ranges=\"24 24\" />"), [:])
        XCTAssertEqual(slots("<layer_filament_list filament_list=\"\" layer_ranges=\"0 0\" />"), [:])
    }

    /// Studio dosya adına seçilen plakayı yazar ama tek plakalı dışa aktarımda içerideki gcode `plate_1`'dir.
    func testPlateComesFromArchiveEntriesNotFileName() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("kutu_plate_2.gcode.3mf").path
        try FileManager.default.copyItem(atPath: Fixture.file("sliced.gcode.3mf"), toPath: copy)
        XCTAssertEqual(try ThreeMF.plates(copy).map(\.number), [1])
    }

    func testPrintInfoReadsStudioMetadataAndUnescapesTwice() throws {
        let info = try ThreeMF.printInfo(Fixture.file("printed.gcode.3mf"))
        XCTAssertEqual(info.title, "Kapı Kolu & Askı")
        XCTAssertEqual(info.designer, "Test Tasarımcı")
        XCTAssertEqual(info.designID, "US0123abcdef")
        XCTAssertEqual(info.profileTitle, "160mm Profil")
        XCTAssertEqual(try ThreeMF.printInfo(Fixture.file("sliced.gcode.3mf")), PrintInfo())
    }

    func testPrintInfoReadsMakerWorldModelNumberAndPlainDescription() throws {
        let info = try ThreeMF.printInfo(Fixture.file("described.3mf"))
        // Görsel adresi açıklamanın 5000. karakterinden sonra; kısa alan sınırı numarayı kaçırmamalı.
        XCTAssertEqual(info.makerWorldModelIDs, ["123456"])
        XCTAssertEqual(info.designID, "US0123abcdef")
        XCTAssertTrue(info.description.hasPrefix("Kablo düzenleyici & askı.\nDuvar: 3\nDolgu: %25\nxxx"), info.description)
        XCTAssertFalse(info.description.contains("<"))
        XCTAssertLessThanOrEqual(info.description.unicodeScalars.count, 4000)
        XCTAssertEqual(info.profileDescription, "Brim açık")
        XCTAssertTrue(try ThreeMF.printInfo(Fixture.file("printed.gcode.3mf")).makerWorldModelIDs.isEmpty)
    }

    func testPlatePreviewsUseSlicedPlateImageAndSliceInfo() throws {
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10]) + Data("plaka".utf8)
        let info = """
        <config><plate><metadata key="index" value="1"/><metadata key="prediction" value="3600"/><metadata key="weight" value="12.5"/>\
        <filament id="2" type="PLA" color="#F9A846" used_g="12.5"/></plate>\
        <plate><metadata key="index" value="2"/><filament id="1" type="PETG" color="kırmızı"/><filament id="99" type="PLA"/></plate></config>
        """
        let path = try Fixture.zip(data: [
            "Metadata/plate_1.gcode": Data("G28\n".utf8), "Metadata/plate_2.gcode": Data("G28\n".utf8),
            "Metadata/plate_1.png": png, "Metadata/plate_2.png": Data("png değil".utf8), "Metadata/top_2.png": png,
            "Metadata/slice_info.config": Data(info.utf8),
            "Metadata/model_settings.config": Data(#"<config><plate><metadata key="plater_id" value="1"/><metadata key="plater_name" value="govde"/></plate></config>"#.utf8),
        ], suffix: ".gcode.3mf")
        let previews = try ThreeMF.platePreviews(path)
        XCTAssertEqual(previews, [
            PlatePreview(number: 1, name: "govde", seconds: 3600, grams: 12.5, filaments: [.init(slot: 2, type: "PLA", color: "#F9A846", grams: 12.5)], image: png),
            // Kaynaktan kalma `top_2.png` plakanın görüntüsü sayılmaz; geçersiz renk ve yuva tahmin edilmez.
            PlatePreview(number: 2, name: "", seconds: nil, grams: nil, filaments: [.init(slot: 1, type: "PETG", color: "", grams: nil)], image: nil),
        ])
        XCTAssertEqual(previews.map(\.title), ["Plaka 1 · govde", "Plaka 2"])
    }

    func testSourceObjectSettingsAreBoundedBeforeReachingTheAgent() throws {
        let many = (0..<300).map { "<metadata key=\"k\($0)\" value=\"1\"/>" }.joined()
        let long = String(repeating: "x", count: 5000), longKey = String(repeating: "a", count: 101)
        let settings = "<config><object id=\"1\"><metadata key=\"layer_height\" value=\"\(long)\"/><metadata key=\"\(longKey)\" value=\"1\"/>\(many)</object></config>"
        let path = try Fixture.zip(["3D/3dmodel.model": "<model/>", "Metadata/model_settings.config": settings], suffix: ".3mf")
        let object = try XCTUnwrap(try ThreeMF.sourceObjects(path).first)
        XCTAssertEqual(object.settings.count, 200, "anahtar sayısı sınırlı")
        XCTAssertEqual(object.settings["layer_height"]?.count, 1024, "uzun değer kesilir")
        XCTAssertNil(object.settings[longKey], "uzun anahtar alınmaz")
    }

    func testLayerCodesAllowOnlyThePrintersOwnPauseAndColorChange() throws {
        let layers = [("5.08", "1", "M400 U1"), ("10.08", "0", "M600"), ("15.08", "4", "M104 S300"), ("20.08", "3", ""),
                      ("25.08", "1", "M104 S300"), ("30.08", "9", "")]
            .map { "<layer top_z=\"\($0.0)\" type=\"\($0.1)\" extruder=\"1\" color=\"\" extra=\"\" gcode=\"\($0.2)\"/>" }.joined()
        let xml = "<custom_gcodes_per_layer><plate><plate_info id=\"1\"/>\(layers)<mode value=\"SingleExtruder\"/></plate></custom_gcodes_per_layer>"
        let path = try Fixture.zip(["3D/3dmodel.model": "<model/>", "Metadata/custom_gcode_per_layer.xml": xml], suffix: ".3mf")
        let codes = try ThreeMF.layerCodes(path)
        XCTAssertEqual(codes.map(\.kind), [.pause, .colorChange, .custom, .template, .pause, .unknown(9)])
        XCTAssertEqual(codes.map(\.isAllowed), [true, true, false, false, false, false], "serbest kod duraklatma kılığında da reddedilir")
        XCTAssertEqual(codes.first, LayerCode(plate: 1, height: 5.08, kind: .pause, gcode: "M400 U1"))
        XCTAssertEqual(try ThreeMF.layerCodes(Fixture.file("model.3mf")), [], "girdisi olmayan dosya")
    }

    func testTooManyLayerCodesRejectTheFile() throws {
        let layers = String(repeating: "<layer top_z=\"1\" type=\"1\" gcode=\"\"/>", count: 1001)
        let path = try Fixture.zip(["3D/3dmodel.model": "<model/>", "Metadata/custom_gcode_per_layer.xml": "<c><plate>\(layers)</plate></c>"], suffix: ".3mf")
        XCTAssertThrowsError(try ThreeMF.layerCodes(path))
    }

    func testMalformedLayerCodesRejectTheFile() throws {
        let xml = "<c><plate><layer top_z=\"1\" type=\"1\" gcode=\"\"/><bozuk</plate><layer top_z=\"2\" type=\"4\" gcode=\"M104 S300\"/></c>"
        let path = try Fixture.zip(["3D/3dmodel.model": "<model/>", "Metadata/custom_gcode_per_layer.xml": xml], suffix: ".3mf")
        XCTAssertThrowsError(try ThreeMF.layerCodes(path))
    }

    func testProjectNameSlugAndUniqueID() {
        XCTAssertEqual(ProjectName.slug("Kedi Kapısı Tutucu"), "kedi_kapisi_tutucu")
        XCTAssertEqual(ProjectName.slug("  İğne & Şiş — 2 "), "igne_sis_2")
        XCTAssertEqual(ProjectName.slug("!!!"), "")
        XCTAssertEqual(ProjectName.uniqueID(for: "Raf", taken: ["raf", "raf_2"]), "raf_3")
    }
}
