import XCTest
import SwiftUI
import CabrioDomain
import CabrioApplication
@testable import CabrioApp

@MainActor
final class TrayViewTests: XCTestCase {
    func model(_ items: [FileItem], hovered: String?) -> TrayModel {
        let m = TrayModel()
        m.configure(items: items, suffix: "_cabrio")
        m.hovered = hovered
        return m
    }

    func render(_ m: TrayModel, scheme: ColorScheme) throws -> NSImage {
        let view = TrayView(model: m, interactive: false)
            .background(scheme == .dark ? Color(white: 0.18) : Color(white: 0.96))
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return try XCTUnwrap(renderer.nsImage)
    }

    func testTrayRendersAndPreviewTextFollowsHover() throws {
        let pdf = [FileItem(url: URL(fileURLWithPath: "/tmp/Contrato.pdf"), kind: .pdf, byteSize: 1)]
        let m = model(pdf, hovered: "compress")
        XCTAssertEqual(m.tiles.count, 6)
        XCTAssertEqual(m.previewText, "→ Contrato_cabrio.pdf")
        m.hovered = nil
        XCTAssertNil(m.previewText)
        m.hovered = "more"
        XCTAssertEqual(m.previewText, "→ Eliges las opciones en el panel")
        let image = try render(model(pdf, hovered: "compress"), scheme: .light)
        XCTAssertGreaterThan(image.size.width, 300)
        XCTAssertGreaterThan(image.size.height, 70)
        if let dir = ProcessInfo.processInfo.environment["CABRIO_TRAY_RENDER_DIR"] {
            let imgs = [FileItem(url: URL(fileURLWithPath: "/tmp/foto.png"), kind: .image, byteSize: 1)]
            let cases: [(String, TrayModel, ColorScheme)] = [
                ("pdf-claro", model(pdf, hovered: "compress"), .light),
                ("pdf-oscuro", model(pdf, hovered: "split"), .dark),
                ("imagen-claro", model(imgs, hovered: nil), .light),
            ]
            for (name, m, scheme) in cases {
                let img = try render(m, scheme: scheme)
                let rep = NSBitmapImageRep(data: try XCTUnwrap(img.tiffRepresentation))
                try XCTUnwrap(rep?.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
            }
        }
    }
}
