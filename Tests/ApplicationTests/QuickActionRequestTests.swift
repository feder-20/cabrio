import XCTest
import CabrioDomain
import CabrioPorts
@testable import CabrioApplication

final class QuickActionRequestTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let nonce = "3F2A9C1E-77B4-4D0A-9A55-0C1D2E3F4A5B"
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("cabrio-qa-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func req(_ a: QuickActionID = .compress, at d: Date? = nil) -> QuickActionRequest { QuickActionRequest(action: a, createdAt: d ?? t0, nonce: nonce) }
    func json(_ s: String) -> QuickActionRequest? { QuickActionRequest.decode(Data(s.utf8)) }
    func write(_ data: Data, mode: Int = 0o600, name: String = "quick-action.json") throws -> URL {
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        return url
    }
    func item(_ kind: FileKind, _ name: String = "a") -> FileItem { FileItem(url: URL(fileURLWithPath: "/tmp/\(name)"), kind: kind, byteSize: 1) }

    // MARK: Codificación

    func testRoundTripForEveryAction() {
        for a in QuickActionID.allCases { XCTAssertEqual(QuickActionRequest.decode(req(a).encoded()), req(a)) }
    }

    func testStrictDecoding() {
        let ok = #"{"action":"zip","createdAt":1800000000,"nonce":"abcdefgh-1234"}"#
        XCTAssertNotNil(json(ok))
        XCTAssertNil(json(#"{"action":"open","createdAt":1800000000,"nonce":"abcdefgh-1234"}"#), "la genérica no usa petición")
        XCTAssertNil(json(#"{"action":"rm -rf","createdAt":1800000000,"nonce":"abcdefgh-1234"}"#))
        XCTAssertNil(json(#"{"action":"zip","createdAt":1800000000,"nonce":"abcdefgh-1234","path":"/etc"}"#), "campos extra")
        XCTAssertNil(json(#"{"action":"zip","createdAt":1800000000}"#), "falta nonce")
        XCTAssertNil(json(#"{"action":"zip","createdAt":true,"nonce":"abcdefgh-1234"}"#))
        XCTAssertNil(json(#"{"action":"zip","createdAt":1800000000.5,"nonce":"abcdefgh-1234"}"#))
        XCTAssertNil(json(#"{"action":"zip","createdAt":"1800000000","nonce":"abcdefgh-1234"}"#))
        XCTAssertNil(json(#"{"action":"zip","createdAt":-5,"nonce":"abcdefgh-1234"}"#))
        XCTAssertNil(json(#"{"action":"zip","createdAt":1800000000,"nonce":"short"}"#), "nonce corto")
        XCTAssertNil(json(#"{"action":"zip","createdAt":1800000000,"nonce":"abc defgh;rm"}"#), "nonce con caracteres raros")
        XCTAssertNil(json(#"{"action":"zip","createdAt":1800000000,"nonce":"\#(String(repeating: "a", count: 65))"}"#))
        XCTAssertNil(json("no es json"))
        XCTAssertNil(json("[]"))
        XCTAssertNil(QuickActionRequest.decode(Data()))
        XCTAssertNil(QuickActionRequest.decode(Data(repeating: 0x20, count: 2000) + Data(ok.utf8)), "demasiado grande")
    }

    // MARK: Caducidad

    func testFreshnessBoundaryAt15Seconds() {
        let r = req()
        XCTAssertTrue(r.isFresh(now: t0))
        XCTAssertTrue(r.isFresh(now: t0.addingTimeInterval(15)))
        XCTAssertFalse(r.isFresh(now: t0.addingTimeInterval(15.001)))
        XCTAssertFalse(r.isFresh(now: t0.addingTimeInterval(3600)))
        XCTAssertTrue(r.isFresh(now: t0.addingTimeInterval(-2)), "reloj ligeramente atrasado")
        XCTAssertFalse(r.isFresh(now: t0.addingTimeInterval(-2.5)), "petición del futuro")
    }

    // MARK: Consumo

    func testConsumeReturnsValidRequestAndDeletesFile() throws {
        let url = try write(req().encoded())
        XCTAssertEqual(QuickActionRequest.consume(at: url, now: t0.addingTimeInterval(5)), req())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(QuickActionRequest.consume(at: url, now: t0), "no se puede consumir dos veces")
    }

    func testConsumeDeletesExpiredMalformedAndForeignRequests() throws {
        var url = try write(req().encoded())
        XCTAssertNil(QuickActionRequest.consume(at: url, now: t0.addingTimeInterval(16)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "la caducada se borra")

        url = try write(Data("basura".utf8))
        XCTAssertNil(QuickActionRequest.consume(at: url, now: t0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        url = try write(req().encoded())
        XCTAssertNil(QuickActionRequest.consume(at: url, now: t0, uid: getuid() &+ 1), "propietario distinto")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        url = try write(req().encoded(), mode: 0o666)
        XCTAssertNil(QuickActionRequest.consume(at: url, now: t0), "escribible por otros")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testConsumeIgnoresSymlinksAndMissingFile() throws {
        let real = try write(req().encoded(), name: "real.json")
        let link = dir.appendingPathComponent("quick-action.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertNil(QuickActionRequest.consume(at: link, now: t0))
        XCTAssertNil(QuickActionRequest.consume(at: dir.appendingPathComponent("nada.json"), now: t0))
    }

    func testFilesMustExistAndBeRegularOrFolders() throws {
        let file = try write(Data("x".utf8), name: "a.pdf")
        let folder = dir.appendingPathComponent("carpeta"); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let link = dir.appendingPathComponent("enlace"); try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertTrue(QuickActionRequest.filesAreValid([file, folder]))
        XCTAssertFalse(QuickActionRequest.filesAreValid([]))
        XCTAssertFalse(QuickActionRequest.filesAreValid([file, dir.appendingPathComponent("no-existe")]))
        XCTAssertFalse(QuickActionRequest.filesAreValid([link]))
        XCTAssertFalse(QuickActionRequest.filesAreValid([URL(string: "https://example.com/a.pdf")!]))
    }

    // MARK: Mapeo al catálogo

    func perform(_ a: QuickActionID, _ items: [FileItem]) -> String? {
        if case .perform(let id) = req(a).resolve(items: items) { return id } else { return nil }
    }
    func notApplicable(_ a: QuickActionID, _ items: [FileItem]) -> Bool {
        if case .notApplicable = req(a).resolve(items: items) { return true } else { return false }
    }

    func testCompressMapsByKind() {
        XCTAssertEqual(perform(.compress, [item(.pdf)]), "compress")
        XCTAssertEqual(perform(.compress, [item(.pdf, "a"), item(.pdf, "b")]), "compress")
        XCTAssertEqual(perform(.compress, [item(.image)]), "icompress")
        XCTAssertEqual(perform(.compress, [item(.video)]), "vcompress")
        XCTAssertTrue(notApplicable(.compress, [item(.pdf), item(.image)]))
        XCTAssertTrue(notApplicable(.compress, [item(.folder)]))
        XCTAssertTrue(notApplicable(.compress, [item(.audio)]))
        XCTAssertTrue(notApplicable(.compress, [item(.officeDocument)]))
    }

    func testProtectOcrOnlyForPDF() {
        XCTAssertEqual(perform(.protect, [item(.pdf)]), "protect")
        XCTAssertEqual(perform(.ocr, [item(.pdf)]), "ocr")
        XCTAssertEqual(perform(.ocr, [item(.pdf, "a"), item(.pdf, "b")]), "ocr")
        for k in [FileKind.image, .video, .folder, .other] {
            XCTAssertTrue(notApplicable(.protect, [item(k)]), "\(k)")
            XCTAssertTrue(notApplicable(.ocr, [item(k)]), "\(k)")
        }
        XCTAssertTrue(notApplicable(.protect, [item(.pdf), item(.folder)]))
    }

    func testToPDFOnlyForImages() {
        XCTAssertEqual(perform(.topdf, [item(.image)]), "topdf")
        XCTAssertEqual(perform(.topdf, [item(.image, "a"), item(.image, "b")]), "topdf")
        XCTAssertTrue(notApplicable(.topdf, [item(.pdf)]))
        XCTAssertTrue(notApplicable(.topdf, [item(.image), item(.pdf)]))
    }

    func testZipAppliesToAnySelection() {
        for k in FileKind.allCases { XCTAssertEqual(perform(.zip, [item(k)]), "zip", "\(k)") }
        XCTAssertEqual(perform(.zip, [item(.pdf), item(.folder)]), "zip")
        XCTAssertEqual(ActionCatalog.zipAction(for: [item(.pdf, "x.pdf")]).kind, .immediate(.cleanZip(name: "x")))
    }

    func testNotApplicableMessagesAreNonEmptyAndDistinct() {
        let msgs = QuickActionID.allCases.map { QuickActionRequest.message(for: $0) }
        XCTAssertEqual(Set(msgs).count, msgs.count)
        XCTAssertTrue(msgs.allSatisfy { !$0.isEmpty })
    }

    // MARK: Ruta completa y bloqueo

    final class Clock: @unchecked Sendable { var now: Date; init(_ d: Date) { now = d } }

    func testRouterOutcomes() throws {
        let file = try write(Data("x".utf8), name: "a.pdf")
        let url = dir.appendingPathComponent("quick-action.json")
        func route(expired: Bool = false, now: Date? = nil) -> QuickActionOutcome {
            QuickActionRouter.route(files: [file], requestURL: url, now: now ?? t0, isExpired: expired, item: { FileItem(url: $0, kind: .pdf, byteSize: 1) })
        }
        XCTAssertEqual(route(), .openPanel, "sin petición: Acción rápida genérica")
        _ = try write(req(.protect).encoded())
        XCTAssertEqual(route(), .perform(actionID: "protect"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        _ = try write(req(.protect).encoded())
        XCTAssertEqual(route(now: t0.addingTimeInterval(60)), .openPanel, "caducada: abre el panel")
        _ = try write(req(.topdf).encoded())
        guard case .notApplicable(let m) = route() else { return XCTFail("debía no aplicar") }
        XCTAssertFalse(m.isEmpty)
        // Petición con archivos inexistentes: genérica, y la petición se consume.
        _ = try write(req(.zip).encoded())
        let gone = QuickActionRouter.route(files: [dir.appendingPathComponent("no")], requestURL: url, now: t0, isExpired: false, item: { FileItem(url: $0, kind: .pdf, byteSize: 0) })
        XCTAssertEqual(gone, .openPanel)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testExpiredTrialLocksQuickActionsWithInjectedClock() throws {
        let store = InMemoryPreferenceStore()
        store.set(String(t0.timeIntervalSince1970), forKey: "trial.firstLaunch")
        let clock = Clock(t0.addingTimeInterval(10 * 86_400))
        let manager = LicenseManager(publicKey: nil, store: store, backup: InMemoryPreferenceStore(), now: { clock.now })
        let file = try write(Data("x".utf8), name: "a.pdf")
        let url = dir.appendingPathComponent("quick-action.json")
        func route() -> QuickActionOutcome {
            QuickActionRouter.route(files: [file], requestURL: url, now: t0, isExpired: manager.state() == .expired, item: { FileItem(url: $0, kind: .pdf, byteSize: 1) })
        }
        _ = try write(req(.compress).encoded())
        XCTAssertEqual(route(), .perform(actionID: "compress"))
        clock.now = t0.addingTimeInterval(91 * 86_400)
        _ = try write(req(.compress).encoded())
        XCTAssertEqual(route(), .locked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "con bloqueo también se consume la petición")
    }

    // MARK: Manifiesto

    func testManifestHasTheSixActionsAndMatchesActionsJSON() throws {
        let m = QuickActionManifest.all
        XCTAssertEqual(m.map(\.id), ["open", "compress", "protect", "ocr", "topdf", "zip"])
        XCTAssertEqual(Set(m.dropFirst().map(\.id)), Set(QuickActionID.allCases.map(\.rawValue)))
        XCTAssertEqual(m.first { $0.id == "compress" }?.spanishName, "Comprimir con Cabrio")
        XCTAssertEqual(m.first { $0.id == "compress" }?.englishName, "Compress with Cabrio")
        XCTAssertEqual(m.first { $0.id == "topdf" }?.types, ["public.image"])
        XCTAssertEqual(m.first { $0.id == "protect" }?.types, ["com.adobe.pdf"])
        XCTAssertEqual(Set(m.map(\.spanishName)).count, 6)
        XCTAssertEqual(Set(m.map(\.englishName)).count, 6)

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("QuickAction/actions.json"))
        let list = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["actions"] as? [[String: Any]])
        XCTAssertEqual(list.count, m.count)
        for (j, s) in zip(list, m) {
            XCTAssertEqual(j["id"] as? String, s.id)
            XCTAssertEqual(j["es"] as? String, s.spanishName)
            XCTAssertEqual(j["en"] as? String, s.englishName)
            XCTAssertEqual(j["types"] as? [String], s.types)
        }
    }

    // MARK: Instalación (carpetas inyectadas: nunca ~/Library/Services)

    final class Counter: @unchecked Sendable { var n = 0 }

    func makeBundle() throws -> URL {
        let b = dir.appendingPathComponent("bundle")
        for (lang, key) in [("es", true), ("en", false)] {
            for s in QuickActionManifest.all {
                let w = b.appendingPathComponent(lang).appendingPathComponent("\(s.name(spanish: key)).workflow/Contents")
                try FileManager.default.createDirectory(at: w, withIntermediateDirectories: true)
                try Data(lang.utf8).write(to: w.appendingPathComponent("marca.txt"))
            }
        }
        return b
    }

    func testInstallAndRemoveWithInjectedDirectories() throws {
        let services = dir.appendingPathComponent("Services")
        let counter = Counter()
        let es = QuickActionInstaller(servicesDirectory: services, bundleDirectory: try makeBundle(), spanish: true, refresh: { counter.n += 1 })
        let compress = try XCTUnwrap(QuickActionManifest.all.first { $0.id == "compress" })
        XCTAssertFalse(es.isInstalled(compress))
        XCTAssertNil(es.install([compress]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: services.appendingPathComponent("Comprimir con Cabrio.workflow/Contents/marca.txt").path))
        XCTAssertTrue(es.isInstalled(compress))
        XCTAssertFalse(es.isInstalled(QuickActionManifest.all[0]))
        XCTAssertEqual(counter.n, 1)

        XCTAssertNil(es.install(QuickActionManifest.all))
        let names = try FileManager.default.contentsOfDirectory(atPath: services.path).sorted()
        XCTAssertEqual(names.count, 6)
        XCTAssertTrue(names.contains("Cabrio.workflow"))

        // Cambio de idioma: se reemplaza la variante antigua, sin duplicados.
        let en = QuickActionInstaller(servicesDirectory: services, bundleDirectory: es.bundleDirectory, spanish: false, refresh: {})
        XCTAssertNil(en.install([compress]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: services.appendingPathComponent("Compress with Cabrio.workflow").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: services.appendingPathComponent("Comprimir con Cabrio.workflow").path))

        XCTAssertNil(en.remove(QuickActionManifest.all))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: services.path), [])
        XCTAssertNil(en.remove(QuickActionManifest.all), "quitar lo que no está no falla")
    }

    func testInstallFailsClearlyWhenBundleLacksTheAction() throws {
        let services = dir.appendingPathComponent("Services")
        let i = QuickActionInstaller(servicesDirectory: services, bundleDirectory: nil, spanish: true, refresh: {})
        XCTAssertNotNil(i.install([QuickActionManifest.all[1]]))
        XCTAssertFalse(i.isInstalled(QuickActionManifest.all[1]))
    }
}
