import Foundation
import CoreGraphics
import CabrioDomain

/// Familia de color de una baldosa de la bandeja (nunca es lo único que la distingue: siempre lleva ícono y etiqueta).
public enum TileFamily: Sendable, Hashable {
    /// Tamaño y formato: azul de acento.
    case sizeFormat
    /// Texto, fondo y audio: verde.
    case textBackgroundAudio
    /// Cortar: ámbar.
    case cut
    /// Seguridad: rojo.
    case security
    /// «Más»: neutro.
    case neutral
}

public struct TrayTile: Identifiable, Sendable, Hashable {
    /// `id` de la acción del catálogo, o `more`.
    public let id: String
    /// Etiqueta corta en español (también es la clave de localización).
    public let trayLabel: String
    /// Ayuda / etiqueta larga para VoiceOver (clave de localización).
    public let trayHelp: String
    public let symbol: String
    public let family: TileFamily
    /// Primera acción del tipo: destacada y acción por defecto.
    public let isFeatured: Bool
    /// Al soltar sobre ella se abre el panel completo (opciones) en vez de ejecutarse.
    public let needsOptions: Bool
    public let isMore: Bool

    public static let moreID = "more"
}

/// Qué se muestra bajo la fila al pasar el archivo sobre una baldosa.
public enum TrayPreview: Equatable, Sendable {
    /// Nombre del resultado (una carpeta termina en «/»).
    case name(String)
    case count(Int)
    /// El resultado depende de opciones que se eligen en el panel.
    case options
}

/// Baldosas que ofrece la bandeja según lo que se arrastra. Lógica pura, sin AppKit.
public enum TrayPlan {
    public static let maxTiles = 6

    private struct Short {
        let id: String
        let trayLabel: String
        let trayHelp: String?
        let family: TileFamily
    }

    private static let shorts: [String: Short] = Dictionary(uniqueKeysWithValues: [
        Short(id: "compress", trayLabel: "Comprimir", trayHelp: nil, family: .sizeFormat),
        Short(id: "split", trayLabel: "Dividir", trayHelp: nil, family: .cut),
        Short(id: "ocr", trayLabel: "Buscable", trayHelp: "Hacer buscable (OCR)", family: .textBackgroundAudio),
        Short(id: "protect", trayLabel: "Proteger", trayHelp: nil, family: .security),
        Short(id: "unlock", trayLabel: "Sin clave", trayHelp: nil, family: .security),
        Short(id: "merge", trayLabel: "Unir PDF", trayHelp: nil, family: .sizeFormat),
        Short(id: "convert", trayLabel: "Formato", trayHelp: nil, family: .sizeFormat),
        Short(id: "icompress", trayLabel: "Comprimir", trayHelp: nil, family: .sizeFormat),
        Short(id: "resize", trayLabel: "1600 px", trayHelp: nil, family: .sizeFormat),
        Short(id: "bg", trayLabel: "Sin fondo", trayHelp: nil, family: .textBackgroundAudio),
        Short(id: "topdf", trayLabel: "A PDF", trayHelp: nil, family: .sizeFormat),
        Short(id: "vcompress", trayLabel: "Comprimir", trayHelp: nil, family: .sizeFormat),
        Short(id: "tomp4", trayLabel: "A MP4", trayHelp: nil, family: .sizeFormat),
        Short(id: "extract", trayLabel: "Audio", trayHelp: nil, family: .textBackgroundAudio),
        Short(id: "tom4a", trayLabel: "Audio", trayHelp: nil, family: .textBackgroundAudio),
        Short(id: "zip", trayLabel: "ZIP", trayHelp: nil, family: .sizeFormat),
    ].map { ($0.id, $0) })

    /// Tipos que Cabrio sabe tratar; un arrastre sin ninguno (solo texto, `.docx`, `.dmg`…) no abre la bandeja.
    private static let supportedKinds: Set<FileKind> = [.pdf, .image, .video, .audio, .folder]

    public static func isSupported(_ items: [FileItem]) -> Bool {
        items.contains { supportedKinds.contains($0.kind) }
    }

    /// Baldosas en orden estable: las acciones del catálogo (sin «Renombrar») y «Más» al final; máximo 6.
    /// Si hubiera más acciones que sitio, las últimas (menos usadas) quedan dentro de «Más».
    public static func tiles(for items: [FileItem]) -> [TrayTile] {
        guard isSupported(items) else { return [] }
        let plural = items.count >= 2
        let actions = ActionCatalog.actions(for: items).filter { $0.kind != .needsRenameOptions }
        var result: [TrayTile] = actions.prefix(maxTiles - 1).enumerated().map { index, a in
            let short = shorts[a.id]
            let label = (plural && (a.id == "compress" || a.id == "protect")) ? a.title : (short?.trayLabel ?? a.title)
            var needs = true
            if case .immediate = a.kind { needs = false }
            return TrayTile(id: a.id, trayLabel: label, trayHelp: short?.trayHelp ?? a.title, symbol: a.symbol,
                            family: short?.family ?? .sizeFormat, isFeatured: index == 0, needsOptions: needs, isMore: false)
        }
        result.append(TrayTile(id: TrayTile.moreID, trayLabel: "Más", trayHelp: "Más opciones y cambiar el nombre",
                               symbol: "ellipsis", family: .neutral, isFeatured: false, needsOptions: true, isMore: true))
        return result
    }

    /// Vista previa del resultado al pasar sobre una baldosa. `exists` recibe un nombre de archivo y dice si ya está ocupado.
    public static func preview(for tile: TrayTile, items: [FileItem], suffix: String,
                               exists: (String) -> Bool = { _ in false }) -> TrayPreview {
        guard let first = items.first, !tile.isMore else { return .options }
        let base = first.url.deletingPathExtension().lastPathComponent
        func name(_ base: String, _ suffix: String, _ ext: String) -> TrayPreview {
            .name(OutputNaming.firstFree(base: base, suffix: suffix, ext: ext, exists: exists))
        }
        switch tile.id {
        case "convert":
            return .options
        case "zip":
            return name(ActionCatalog.zipName(items), "", "zip")
        case "merge":
            return name(base, suffix, "pdf")
        case "topdf":
            return name(base, suffix, "pdf")
        default: break
        }
        if items.count > 1 { return .count(items.count) }
        switch tile.id {
        case "split":
            return .name(OutputNaming.firstFree(base: base, suffix: suffix, ext: "", exists: exists) + "/")
        case "compress", "ocr", "protect", "unlock": return name(base, suffix, "pdf")
        case "icompress", "resize": return name(base, suffix, ImageFormat(fileExtension: first.url.pathExtension).fileExtension)
        case "bg": return name(base, suffix, "png")
        case "vcompress", "tomp4": return name(base, suffix, "mp4")
        case "extract", "tom4a": return name(base, suffix, "m4a")
        default: return .options
        }
    }
}

// MARK: Geometría

/// Zonas de la bandeja en coordenadas de pantalla (origen abajo a la izquierda, como AppKit).
public enum TrayGeometry {
    /// Distancia al ícono a partir de la cual aparece la bandeja.
    public static let proximityRadius: CGFloat = 120
    /// Zona sensible mínima alrededor del ícono para soltar.
    public static let dropTargetSize = CGSize(width: 44, height: 28)
    public static let gap: CGFloat = 6

    /// Distancia del punto al rectángulo (0 si está dentro).
    public static func distance(from p: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - p.x, 0, p.x - rect.maxX)
        let dy = max(rect.minY - p.y, 0, p.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }

    /// ¿Está el cursor en la zona de aproximación? La propia bandeja (con un margen) cuenta como dentro,
    /// para que ir del ícono a una baldosa no la haga desaparecer.
    public static func isNear(_ p: CGPoint, icon: CGRect, tray: CGRect? = nil, radius: CGFloat = proximityRadius) -> Bool {
        if distance(from: p, to: icon) <= radius { return true }
        if let tray, tray.insetBy(dx: -8, dy: -8).contains(p) { return true }
        return false
    }

    /// Zona de soltado ampliada: centrada en el ícono y nunca menor que él.
    public static func dropTargetFrame(around icon: CGRect, size: CGSize = dropTargetSize) -> CGRect {
        let w = max(size.width, icon.width), h = max(size.height, icon.height)
        return CGRect(x: icon.midX - w / 2, y: icon.midY - h / 2, width: w, height: h)
    }

    /// Marco de la bandeja: centrada bajo el ícono, sin salirse de la zona visible de la pantalla.
    public static func trayFrame(size: CGSize, below icon: CGRect, visible: CGRect, margin: CGFloat = 8) -> CGRect {
        var x = icon.midX - size.width / 2
        x = min(max(x, visible.minX + margin), max(visible.minX + margin, visible.maxX - size.width - margin))
        let y = max(icon.minY - gap - size.height, visible.minY + margin)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

// MARK: Ajuste y política

/// Ajuste «Bandeja al arrastrar».
public enum TrayMode: String, Sendable, CaseIterable {
    case near, always, never
    public static let `default`: TrayMode = .near
}

public enum TrayPolicy {
    /// ¿Se muestra la bandeja? Nunca con la prueba vencida (soltar sobre el ícono abre la activación).
    public static func shouldShow(mode: TrayMode, trial: TrialState, nearIcon: Bool) -> Bool {
        if trial == .expired { return false }
        switch mode {
        case .never: return false
        case .near: return nearIcon
        case .always: return true
        }
    }
}
