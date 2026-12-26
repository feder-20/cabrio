import XCTest
import CoreGraphics
import CabrioDomain
import CabrioPorts
import CabrioApplication

final class TrayTests: XCTestCase {
    func item(_ name: String, _ kind: FileKind) -> FileItem {
        FileItem(url: URL(fileURLWithPath: "/tmp/docs/\(name)"), kind: kind, byteSize: 10)
    }
    func pdfs(_ n: Int) -> [FileItem] { (1...n).map { item("Contrato\($0 == 1 ? "" : "\($0)").pdf", .pdf) } }
    func ids(_ t: [TrayTile]) -> [String] { t.map(\.id) }

    // MARK: Baldosas por tipo

    func testSinglePDF() {
        let t = TrayPlan.tiles(for: pdfs(1))
        XCTAssertEqual(ids(t), ["compress", "split", "ocr", "protect", "unlock", "more"])
        XCTAssertEqual(t.map(\.trayLabel), ["Comprimir", "Dividir", "Buscable", "Proteger", "Sin clave", "Más"])
        XCTAssertEqual(t[2].trayHelp, "Hacer buscable (OCR)")
        XCTAssertEqual(t[1].family, .cut)
        XCTAssertEqual(t[3].family, .security)
        XCTAssertEqual(t[2].family, .textBackgroundAudio)
        XCTAssertEqual(t[0].family, .sizeFormat)
        XCTAssertTrue(t.dropLast().allSatisfy { $0.needsOptions }, "todas las acciones de un PDF piden opciones")
    }

    func testSeveralPDFsUsePluralsAndMerge() {
        let t = TrayPlan.tiles(for: pdfs(3))
        XCTAssertEqual(ids(t), ["compress", "merge", "ocr", "protect", "unlock", "more"])
        XCTAssertEqual(t[0].trayLabel, "Comprimir todos")
        XCTAssertEqual(t[3].trayLabel, "Proteger todos")
        XCTAssertEqual(t[1].trayLabel, "Unir PDF")
        XCTAssertFalse(t[1].needsOptions, "unir es inmediata")
    }

    func testImages() {
        let one = TrayPlan.tiles(for: [item("foto.png", .image)])
        XCTAssertEqual(ids(one), ["convert", "icompress", "resize", "bg", "topdf", "more"])
        XCTAssertEqual(one.map(\.trayLabel), ["Formato", "Comprimir", "1600 px", "Sin fondo", "A PDF", "Más"])
        XCTAssertEqual(one.map(\.needsOptions), [true, false, false, false, false, true])
        XCTAssertEqual(one[3].family, .textBackgroundAudio)
        let many = TrayPlan.tiles(for: [item("a.jpg", .image), item("b.jpg", .image)])
        XCTAssertEqual(ids(many), ids(one))
        XCTAssertEqual(many[4].trayHelp, "Unir en un PDF")
    }

    func testVideoAudioAndMixed() {
        let v = TrayPlan.tiles(for: [item("clip.mov", .video)])
        XCTAssertEqual(ids(v), ["vcompress", "tomp4", "extract", "more"])
        XCTAssertEqual(v.map(\.trayLabel), ["Comprimir", "A MP4", "Audio", "Más"])
        XCTAssertTrue(v[0].needsOptions)
        let a = TrayPlan.tiles(for: [item("voz.wav", .audio)])
        XCTAssertEqual(ids(a), ["tom4a", "more"])
        XCTAssertEqual(a[0].trayLabel, "Audio")
        let mixed = TrayPlan.tiles(for: [item("a.pdf", .pdf), item("b.png", .image)])
        XCTAssertEqual(ids(mixed), ["zip", "more"])
        XCTAssertEqual(mixed[0].trayLabel, "ZIP")
        let folder = TrayPlan.tiles(for: [item("Carpeta", .folder)])
        XCTAssertEqual(ids(folder), ["zip", "more"])
    }

    func testFeaturedIsFirstAndOnlyOne() {
        for items in [pdfs(1), pdfs(2), [item("f.png", .image)], [item("v.mp4", .video)], [item("a.m4a", .audio)], [item("d", .folder)]] {
            let t = TrayPlan.tiles(for: items)
            XCTAssertTrue(t.first!.isFeatured)
            XCTAssertEqual(t.filter(\.isFeatured).count, 1)
            XCTAssertTrue(t.last!.isMore)
            XCTAssertEqual(t.last!.family, .neutral)
            XCTAssertEqual(t.filter(\.isMore).count, 1)
        }
    }

    func testMaxSixAndEveryTileExistsInCatalog() {
        let sets: [[FileItem]] = [pdfs(1), pdfs(2), [item("f.png", .image)], [item("f.png", .image), item("g.png", .image)],
                                  [item("v.mp4", .video)], [item("a.m4a", .audio)], [item("d", .folder)],
                                  [item("a.pdf", .pdf), item("b.mp4", .video)]]
        for items in sets {
            let tiles = TrayPlan.tiles(for: items)
            XCTAssertLessThanOrEqual(tiles.count, TrayPlan.maxTiles)
            let catalog = ActionCatalog.actions(for: items)
            for tile in tiles where !tile.isMore {
                let action = catalog.first { $0.id == tile.id }
                XCTAssertNotNil(action, "\(tile.id) no está en el catálogo")
                XCTAssertEqual(tile.symbol, action?.symbol)
                XCTAssertNotEqual(action?.kind, .needsRenameOptions, "Renombrar no va en la bandeja")
            }
            XCTAssertEqual(ids(tiles), ids(TrayPlan.tiles(for: items)), "orden estable")
        }
    }

    func testUnsupportedDragsGiveNoTiles() {
        XCTAssertTrue(TrayPlan.tiles(for: []).isEmpty)
        XCTAssertFalse(TrayPlan.isSupported([item("a.docx", .officeDocument), item("b.dmg", .archive), item("c.xyz", .other)]))
        XCTAssertTrue(TrayPlan.tiles(for: [item("a.docx", .officeDocument)]).isEmpty)
        XCTAssertTrue(TrayPlan.isSupported([item("a.docx", .officeDocument), item("b.pdf", .pdf)]))
        XCTAssertEqual(ids(TrayPlan.tiles(for: [item("a.docx", .officeDocument), item("b.pdf", .pdf)])), ["zip", "more"])
    }

    // MARK: Vista previa

    func tile(_ id: String, _ items: [FileItem]) -> TrayTile { TrayPlan.tiles(for: items).first { $0.id == id }! }

    func testPreviewNames() {
        let one = pdfs(1)
        XCTAssertEqual(TrayPlan.preview(for: tile("compress", one), items: one, suffix: "_cabrio"), .name("Contrato_cabrio.pdf"))
        XCTAssertEqual(TrayPlan.preview(for: tile("compress", one), items: one, suffix: "_mini"), .name("Contrato_mini.pdf"))
        XCTAssertEqual(TrayPlan.preview(for: tile("split", one), items: one, suffix: "_cabrio"), .name("Contrato_cabrio/"))
        XCTAssertEqual(TrayPlan.preview(for: tile("unlock", one), items: one, suffix: "_cabrio"), .name("Contrato_cabrio.pdf"))
        let img = [item("foto.PNG", .image)]
        XCTAssertEqual(TrayPlan.preview(for: tile("icompress", img), items: img, suffix: "_cabrio"), .name("foto_cabrio.png"))
        XCTAssertEqual(TrayPlan.preview(for: tile("bg", img), items: img, suffix: "_cabrio"), .name("foto_cabrio.png"))
        XCTAssertEqual(TrayPlan.preview(for: tile("topdf", img), items: img, suffix: "_cabrio"), .name("foto_cabrio.pdf"))
        XCTAssertEqual(TrayPlan.preview(for: tile("convert", img), items: img, suffix: "_cabrio"), .options)
        let jpg = [item("a.jpeg", .image)]
        XCTAssertEqual(TrayPlan.preview(for: tile("resize", jpg), items: jpg, suffix: "_cabrio"), .name("a_cabrio.jpg"))
        let vid = [item("clip.mov", .video)]
        XCTAssertEqual(TrayPlan.preview(for: tile("tomp4", vid), items: vid, suffix: "_cabrio"), .name("clip_cabrio.mp4"))
        XCTAssertEqual(TrayPlan.preview(for: tile("extract", vid), items: vid, suffix: "_cabrio"), .name("clip_cabrio.m4a"))
        let folder = [item("Fotos", .folder)]
        XCTAssertEqual(TrayPlan.preview(for: tile("zip", folder), items: folder, suffix: "_cabrio"), .name("Fotos.zip"))
        XCTAssertEqual(TrayPlan.preview(for: tile("more", one), items: one, suffix: "_cabrio"), .options)
    }

    func testPreviewForSeveralFilesAndCollisions() {
        let many = pdfs(3)
        XCTAssertEqual(TrayPlan.preview(for: tile("compress", many), items: many, suffix: "_cabrio"), .count(3))
        XCTAssertEqual(TrayPlan.preview(for: tile("merge", many), items: many, suffix: "_cabrio"), .name("Contrato_cabrio.pdf"))
        let mixed = [item("a.pdf", .pdf), item("b.png", .image)]
        XCTAssertEqual(TrayPlan.preview(for: tile("zip", mixed), items: mixed, suffix: "_cabrio"), .name("Archivos.zip"))
        let one = pdfs(1)
        let taken: Set<String> = ["Contrato_cabrio.pdf"]
        XCTAssertEqual(TrayPlan.preview(for: tile("compress", one), items: one, suffix: "_cabrio", exists: { taken.contains($0) }),
                       .name("Contrato_cabrio-2.pdf"))
    }

    // MARK: Geometría

    func testProximityGeometry() {
        let icon = CGRect(x: 1000, y: 876, width: 24, height: 24)
        XCTAssertEqual(TrayGeometry.distance(from: CGPoint(x: 1010, y: 880), to: icon), 0)
        XCTAssertEqual(TrayGeometry.distance(from: CGPoint(x: 1024 + 30, y: 880), to: icon), 30)
        XCTAssertEqual(TrayGeometry.distance(from: CGPoint(x: 1024 + 3, y: 876 - 4), to: icon), 5, accuracy: 0.001)
        XCTAssertTrue(TrayGeometry.isNear(CGPoint(x: 1010, y: 800), icon: icon))
        XCTAssertTrue(TrayGeometry.isNear(CGPoint(x: 1024 + 120, y: 890), icon: icon))
        XCTAssertFalse(TrayGeometry.isNear(CGPoint(x: 1024 + 121, y: 890), icon: icon))
        XCTAssertFalse(TrayGeometry.isNear(CGPoint(x: 600, y: 300), icon: icon))
        XCTAssertFalse(TrayGeometry.isNear(CGPoint(x: 1010, y: 800), icon: icon, radius: 50))
        // La bandeja cuenta como zona segura aunque esté más lejos que el radio.
        let tray = CGRect(x: 850, y: 700, width: 340, height: 110)
        XCTAssertFalse(TrayGeometry.isNear(CGPoint(x: 860, y: 705), icon: icon))
        XCTAssertTrue(TrayGeometry.isNear(CGPoint(x: 860, y: 705), icon: icon, tray: tray))
        XCTAssertFalse(TrayGeometry.isNear(CGPoint(x: 700, y: 705), icon: icon, tray: tray))
    }

    func testDropTargetAndTrayFrames() {
        let icon = CGRect(x: 1000, y: 876, width: 24, height: 24)
        let target = TrayGeometry.dropTargetFrame(around: icon)
        XCTAssertEqual(target.size, CGSize(width: 44, height: 28))
        XCTAssertEqual(target.midX, icon.midX); XCTAssertEqual(target.midY, icon.midY)
        let big = CGRect(x: 0, y: 0, width: 60, height: 40)
        XCTAssertEqual(TrayGeometry.dropTargetFrame(around: big).size, CGSize(width: 60, height: 40))

        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let size = CGSize(width: 300, height: 100)
        let f = TrayGeometry.trayFrame(size: size, below: icon, visible: visible)
        XCTAssertEqual(f.midX, icon.midX)
        XCTAssertEqual(f.maxY, icon.minY - TrayGeometry.gap)
        // En el borde derecho se desplaza para no salirse.
        let edge = CGRect(x: 1420, y: 876, width: 24, height: 24)
        let g = TrayGeometry.trayFrame(size: size, below: edge, visible: visible)
        XCTAssertLessThanOrEqual(g.maxX, visible.maxX - 8)
        XCTAssertGreaterThanOrEqual(g.minX, visible.minX + 8)
    }

    // MARK: Ajuste y prueba vencida

    func testModes() {
        XCTAssertEqual(TrayMode.default, .near)
        XCTAssertEqual(TrayMode.allCases.map(\.rawValue).sorted(), ["always", "near", "never"])
        let ok = TrialState.trial(daysLeft: 20)
        XCTAssertTrue(TrayPolicy.shouldShow(mode: .near, trial: ok, nearIcon: true))
        XCTAssertFalse(TrayPolicy.shouldShow(mode: .near, trial: ok, nearIcon: false))
        XCTAssertTrue(TrayPolicy.shouldShow(mode: .always, trial: ok, nearIcon: false))
        XCTAssertFalse(TrayPolicy.shouldShow(mode: .never, trial: ok, nearIcon: true))
        XCTAssertTrue(TrayPolicy.shouldShow(mode: .always, trial: .licensed, nearIcon: false))
        XCTAssertTrue(TrayPolicy.shouldShow(mode: .near, trial: .lastDays(daysLeft: 1), nearIcon: true))
    }

    func testTrayInhibitedWhenTrialExpiredUsingInjectedClock() {
        final class Clock: @unchecked Sendable { var now: Date; init(_ d: Date) { now = d } }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Bogota")!
        let first = cal.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 15))!
        let store = InMemoryPreferenceStore()
        store.set(String(first.timeIntervalSince1970), forKey: "trial.firstLaunch")
        let clock = Clock(cal.date(from: DateComponents(year: 2026, month: 11, day: 22, hour: 12))!)
        let manager = LicenseManager(publicKey: nil, store: store, backup: InMemoryPreferenceStore(), now: { clock.now }, calendar: cal)
        for mode in TrayMode.allCases {
            XCTAssertEqual(TrayPolicy.shouldShow(mode: mode, trial: manager.state(), nearIcon: true), mode != .never)
        }
        clock.now = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 0, minute: 0, second: 1))!
        XCTAssertEqual(manager.state(), .expired)
        for mode in TrayMode.allCases {
            XCTAssertFalse(TrayPolicy.shouldShow(mode: mode, trial: manager.state(), nearIcon: true), "\(mode) con prueba vencida")
        }
    }
}
