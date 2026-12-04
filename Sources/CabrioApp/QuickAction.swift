import AppKit
import CabrioDomain
import CabrioApplication

/// Acciones rápidas de Cabrio en el menú del Finder (clic derecho → Acciones rápidas → …).
/// Son flujos de Automator que se instalan en ~/Library/Services; ver QuickAction/make-workflow.py.
enum QuickAction {
    static var specs: [QuickActionSpec] { QuickActionManifest.all }

    static var spanish: Bool { Bundle.main.preferredLocalizations.first == "es" }

    static var installer: QuickActionInstaller {
        QuickActionInstaller(
            servicesDirectory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Services", isDirectory: true),
            bundleDirectory: Bundle.main.resourceURL?.appendingPathComponent("QuickActions", isDirectory: true),
            spanish: spanish, refresh: refreshServices)
    }

    /// Petición que deja el flujo antes de abrir Cabrio.
    static var requestURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Cabrio/\(QuickActionRequest.fileName)")
    }

    /// Pide al sistema que relea los Servicios para que las acciones aparezcan sin cerrar sesión.
    @Sendable static func refreshServices() {
        let pbs = Process()
        pbs.executableURL = URL(fileURLWithPath: "/System/Library/CoreServices/pbs")
        pbs.arguments = ["-update"]
        try? pbs.run()
    }
}
