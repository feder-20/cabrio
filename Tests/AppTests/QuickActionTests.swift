import XCTest
import CabrioApplication

final class QuickActionTests: XCTestCase {
    var workflow: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("QuickAction/Workflows/es/Cabrio.workflow/Contents") }

    func plist(_ name: String) throws -> [String: Any] {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: workflow.appendingPathComponent(name)), format: nil) as? [String: Any])
    }

    func testWorkflowOpensSelectionInCabrioFromFinder() throws {
        let service = try XCTUnwrap((try plist("Info.plist")["NSServices"] as? [[String: Any]])?.first)
        XCTAssertEqual((service["NSMenuItem"] as? [String: String])?["default"], "Cabrio")
        XCTAssertEqual(service["NSSendFileTypes"] as? [String], ["public.item"], "archivos y carpetas")
        XCTAssertEqual((service["NSRequiredContext"] as? [String: String])?["NSApplicationIdentifier"], "com.apple.finder")

        let doc = try plist("document.wflow")
        let action = try XCTUnwrap((doc["actions"] as? [[String: Any]])?.first?["action"] as? [String: Any])
        let params = try XCTUnwrap(action["ActionParameters"] as? [String: Any])
        XCTAssertEqual(params["COMMAND_STRING"] as? String, "/usr/bin/open -b com.chocolitossoft.cabrio \"$@\"")
        XCTAssertEqual(params["inputMethod"] as? Int, 1, "los archivos llegan como argumentos")
        let meta = try XCTUnwrap(doc["workflowMetaData"] as? [String: Any])
        XCTAssertEqual(meta["serviceInputTypeIdentifier"] as? String, "com.apple.Automator.fileSystemObject")
    }

    func testBundleIdentifierMatchesTheOneUsedByTheWorkflowAndEntitlements() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("make-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("<string>com.chocolitossoft.cabrio</string>"))
        let ent = try String(contentsOf: root.appendingPathComponent("Distribution/Cabrio.entitlements"), encoding: .utf8)
        XCTAssertTrue(ent.contains("com.apple.security.automation.apple-events"), "con hardened runtime, AppleScript al Finder lo exige")
        XCTAssertFalse(ent.contains("app-sandbox"), "la venta directa no usa sandbox")
    }

    // MARK: Acciones rápidas por acción

    var workflowsRoot: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("QuickAction/Workflows") }

    func contents(_ lang: String, _ name: String) -> URL {
        workflowsRoot.appendingPathComponent("\(lang)/\(name).workflow/Contents")
    }

    func command(_ dir: URL) throws -> String {
        let doc = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: dir.appendingPathComponent("document.wflow")), format: nil) as? [String: Any])
        let action = try XCTUnwrap((doc["actions"] as? [[String: Any]])?.first?["action"] as? [String: Any])
        return try XCTUnwrap((action["ActionParameters"] as? [String: Any])?["COMMAND_STRING"] as? String)
    }

    func testEveryManifestActionHasAValidWorkflowInBothLanguages() throws {
        for spec in QuickActionManifest.all {
            for (lang, spanish) in [("es", true), ("en", false)] {
                let dir = contents(lang, spec.name(spanish: spanish))
                for f in ["Info.plist", "document.wflow"] {
                    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/plutil")
                    p.arguments = ["-lint", dir.appendingPathComponent(f).path]
                    p.standardOutput = Pipe()
                    try p.run(); p.waitUntilExit()
                    XCTAssertEqual(p.terminationStatus, 0, "\(lang)/\(spec.id)/\(f)")
                }
                let info = try plist(in: dir, "Info.plist")
                let service = try XCTUnwrap((info["NSServices"] as? [[String: Any]])?.first)
                XCTAssertEqual((service["NSMenuItem"] as? [String: String])?["default"], spec.name(spanish: spanish))
                XCTAssertEqual(service["NSSendFileTypes"] as? [String], spec.types)
                XCTAssertEqual((service["NSRequiredContext"] as? [String: String])?["NSApplicationIdentifier"], "com.apple.finder")

                let cmd = try command(dir)
                XCTAssertTrue(cmd.hasSuffix("/usr/bin/open -b com.chocolitossoft.cabrio \"$@\""), spec.id)
                XCTAssertEqual(cmd.components(separatedBy: "$@").count, 2, "una sola vez, entre comillas")
                XCTAssertFalse(cmd.contains("$*") || cmd.contains("$1") || cmd.contains("`"), "las rutas nunca se interpolan")
                XCTAssertEqual(cmd.contains("quick-action.json"), !spec.isGeneric)
                if !spec.isGeneric { XCTAssertTrue(cmd.contains("\"action\":\"\(spec.id)\""), spec.id) }
            }
        }
    }

    func plist(in dir: URL, _ name: String) throws -> [String: Any] {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: dir.appendingPathComponent(name)), format: nil) as? [String: Any])
    }

    /// Ejecuta el script del flujo con HOME temporal y `open` sustituido por `echo`: nombres hostiles llegan intactos como argumentos.
    func testScriptWritesAtomic0600RequestAndPassesHostileNamesUntouched() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("cabrio-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let cmd = try command(contents("es", "Proteger con Cabrio")).replacingOccurrences(of: "/usr/bin/open -b com.chocolitossoft.cabrio", with: "/usr/bin/printf '%s|'")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", cmd, "zsh", "a b; touch PWNED", "$(touch PWNED2)", "`id`"]
        p.environment = ["HOME": home.path]
        p.currentDirectoryURL = home
        let out = Pipe(); p.standardOutput = out
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8), "a b; touch PWNED|$(touch PWNED2)|`id`|")
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("PWNED").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("PWNED2").path))
        let dir = home.appendingPathComponent("Library/Application Support/Cabrio")
        let file = dir.appendingPathComponent("quick-action.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["quick-action.json"], "sin temporales")
        let request = try XCTUnwrap(QuickActionRequest.decode(Data(contentsOf: file)))
        XCTAssertEqual(request.action, .protect)
        XCTAssertTrue(request.isFresh(now: Date()))
    }
}
