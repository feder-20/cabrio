import Foundation
import CabrioDomain

/// Instala y quita las Acciones rápidas copiando sus `.workflow` a la carpeta de Servicios.
/// Las carpetas y el «refresco» del sistema se inyectan: las pruebas nunca tocan `~/Library/Services`.
public struct QuickActionInstaller: Sendable {
    public let servicesDirectory: URL
    /// Carpeta con `es/` y `en/` (en la app: Contents/Resources/QuickActions).
    public let bundleDirectory: URL?
    public let spanish: Bool
    private let refresh: @Sendable () -> Void

    public init(servicesDirectory: URL, bundleDirectory: URL?, spanish: Bool, refresh: @escaping @Sendable () -> Void) {
        self.servicesDirectory = servicesDirectory
        self.bundleDirectory = bundleDirectory
        self.spanish = spanish
        self.refresh = refresh
    }

    private func installedURL(_ spec: QuickActionSpec, spanish: Bool) -> URL {
        servicesDirectory.appendingPathComponent("\(spec.name(spanish: spanish)).workflow", isDirectory: true)
    }

    private func bundledURL(_ spec: QuickActionSpec) -> URL? {
        bundleDirectory?.appendingPathComponent(spanish ? "es" : "en", isDirectory: true)
            .appendingPathComponent("\(spec.name(spanish: spanish)).workflow", isDirectory: true)
    }

    /// Instalada con el nombre de cualquiera de los dos idiomas (por si cambió el idioma del sistema).
    public func isInstalled(_ spec: QuickActionSpec) -> Bool {
        [true, false].contains { FileManager.default.fileExists(atPath: installedURL(spec, spanish: $0).path) }
    }

    /// Mensaje de error (clave de localización o del sistema) o nil.
    public func install(_ specs: [QuickActionSpec]) -> String? {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: servicesDirectory, withIntermediateDirectories: true)
            for spec in specs {
                guard let src = bundledURL(spec), fm.fileExists(atPath: src.path) else {
                    return tr("Esta copia de Cabrio no incluye la Acción rápida.")
                }
                for lang in [true, false] { try removeIfPresent(installedURL(spec, spanish: lang)) }
                try fm.copyItem(at: src, to: installedURL(spec, spanish: spanish))
            }
            refresh()
            return nil
        } catch { refresh(); return error.localizedDescription }
    }

    public func remove(_ specs: [QuickActionSpec]) -> String? {
        do {
            for spec in specs { for lang in [true, false] { try removeIfPresent(installedURL(spec, spanish: lang)) } }
            refresh()
            return nil
        } catch { refresh(); return error.localizedDescription }
    }

    private func removeIfPresent(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
