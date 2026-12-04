import Foundation
import CabrioDomain

/// Acciones rápidas del Finder con id propio (lista cerrada). `open` es la genérica: no deja petición.
public enum QuickActionID: String, CaseIterable, Sendable {
    case compress, protect, ocr, topdf, zip
}

/// Una Acción rápida instalable: nombre por idioma y tipos de entrada (UTI) con los que aparece en el Finder.
public struct QuickActionSpec: Sendable, Equatable, Identifiable {
    /// `open` (genérica) o uno de `QuickActionID`.
    public let id: String
    public let spanishName: String
    public let englishName: String
    public let types: [String]

    public func name(spanish: Bool) -> String { spanish ? spanishName : englishName }
    public var isGeneric: Bool { id == "open" }
}

public enum QuickActionManifest {
    /// Debe coincidir con QuickAction/actions.json (lo comprueba una prueba).
    public static let all: [QuickActionSpec] = [
        QuickActionSpec(id: "open", spanishName: "Cabrio", englishName: "Cabrio", types: ["public.item"]),
        QuickActionSpec(id: "compress", spanishName: "Comprimir con Cabrio", englishName: "Compress with Cabrio",
                        types: ["com.adobe.pdf", "public.image", "public.movie"]),
        QuickActionSpec(id: "protect", spanishName: "Proteger con Cabrio", englishName: "Protect with Cabrio", types: ["com.adobe.pdf"]),
        QuickActionSpec(id: "ocr", spanishName: "Hacer buscable con Cabrio", englishName: "Make Searchable with Cabrio", types: ["com.adobe.pdf"]),
        QuickActionSpec(id: "topdf", spanishName: "Convertir a PDF con Cabrio", englishName: "Convert to PDF with Cabrio", types: ["public.image"]),
        QuickActionSpec(id: "zip", spanishName: "ZIP para Windows con Cabrio", englishName: "ZIP for Windows with Cabrio", types: ["public.item"]),
    ]
}

/// Qué hacer con los archivos que entregó el Finder.
public enum QuickActionOutcome: Sendable, Equatable {
    /// Prueba vencida: solo se muestra la ventana de activación.
    case locked
    /// Acción rápida genérica: abrir el panel con los archivos.
    case openPanel
    /// Ejecutar (o dejar posicionada en sus opciones) esta acción del catálogo.
    case perform(actionID: String)
    /// La acción no aplica a lo seleccionado: mensaje localizado y panel abierto.
    case notApplicable(message: String)
}

/// Petición que deja el flujo de Automator antes de abrir Cabrio: `{action, createdAt, nonce}`.
/// Por sí sola no ejecuta nada: solo vale junto con archivos entregados por el sistema.
public struct QuickActionRequest: Sendable, Equatable {
    public static let maxAge: TimeInterval = 15
    /// Tolerancia a relojes ligeramente adelantados (el flujo y la app comparten reloj; basta con poco).
    static let futureSlack: TimeInterval = 2
    static let maxBytes = 1024
    public static let fileName = "quick-action.json"

    public let action: QuickActionID
    /// Segundos enteros desde 1970.
    public let createdAt: Date
    public let nonce: String

    public init(action: QuickActionID, createdAt: Date, nonce: String) {
        self.action = action
        self.createdAt = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down))
        self.nonce = nonce
    }

    // MARK: Codificar y decodificar (estricto)

    public func encoded() -> Data {
        let json = #"{"action":"\#(action.rawValue)","createdAt":\#(Int(createdAt.timeIntervalSince1970)),"nonce":"\#(nonce)"}"#
        return Data(json.utf8)
    }

    /// Exactamente tres campos con sus tipos; cualquier otra cosa se rechaza.
    public static func decode(_ data: Data) -> QuickActionRequest? {
        guard data.count <= maxBytes,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(obj.keys) == ["action", "createdAt", "nonce"],
              let rawAction = obj["action"] as? String, let action = QuickActionID(rawValue: rawAction),
              let number = obj["createdAt"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let seconds = Int(exactly: number.doubleValue), seconds > 0, Double(seconds) == number.doubleValue,
              let nonce = obj["nonce"] as? String, isValid(nonce: nonce)
        else { return nil }
        return QuickActionRequest(action: action, createdAt: Date(timeIntervalSince1970: TimeInterval(seconds)), nonce: nonce)
    }

    static func isValid(nonce: String) -> Bool {
        (8...64).contains(nonce.utf8.count) && nonce.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 }
    }

    /// Reciente: no más de 15 s de antigüedad (inclusive) ni más de unos segundos en el futuro.
    public func isFresh(now: Date) -> Bool {
        let age = now.timeIntervalSince(createdAt)
        return age >= -Self.futureSlack && age <= Self.maxAge
    }

    // MARK: Leer y consumir

    /// Lee la petición y la borra siempre (aunque sea inválida o caducada). Devuelve nil si no hay petición válida,
    /// reciente, del mismo usuario y sin permisos de escritura para otros. No sigue enlaces simbólicos.
    public static func consume(at url: URL, now: Date, uid: uid_t = getuid(), fileManager fm: FileManager = .default) -> QuickActionRequest? {
        defer { try? fm.removeItem(at: url) }
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              attrs[.type] as? FileAttributeType == .typeRegular,
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == uid,
              let mode = (attrs[.posixPermissions] as? NSNumber)?.uint16Value, mode & 0o022 == 0,
              let size = (attrs[.size] as? NSNumber)?.intValue, size <= maxBytes,
              let data = try? Data(contentsOf: url),
              let request = decode(data), request.isFresh(now: now)
        else { return nil }
        return request
    }

    /// Todos existen y son archivos regulares o carpetas (los enlaces simbólicos u otros tipos no valen).
    public static func filesAreValid(_ urls: [URL], fileManager fm: FileManager = .default) -> Bool {
        guard !urls.isEmpty else { return false }
        return urls.allSatisfy { url in
            guard url.isFileURL, let type = (try? fm.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType else { return false }
            return type == .typeRegular || type == .typeDirectory
        }
    }

    // MARK: Mapeo al catálogo

    /// Acción del catálogo que corresponde a la petición para esta selección, o el mensaje de por qué no aplica.
    public func resolve(items: [FileItem]) -> QuickActionOutcome {
        guard !items.isEmpty else { return .openPanel }
        let kinds = Set(items.map(\.kind))
        let catalog = ActionCatalog.actions(for: items)
        func pick(_ id: String) -> QuickActionOutcome {
            catalog.contains { $0.id == id } ? .perform(actionID: id) : .notApplicable(message: Self.message(for: action))
        }
        switch action {
        case .compress:
            if kinds == [.pdf] { return pick("compress") }
            if kinds == [.image] { return pick("icompress") }
            if kinds == [.video] { return pick("vcompress") }
            return .notApplicable(message: Self.message(for: action))
        case .protect: return kinds == [.pdf] ? pick("protect") : .notApplicable(message: Self.message(for: action))
        case .ocr: return kinds == [.pdf] ? pick("ocr") : .notApplicable(message: Self.message(for: action))
        case .topdf: return kinds == [.image] ? pick("topdf") : .notApplicable(message: Self.message(for: action))
        case .zip: return .perform(actionID: ActionCatalog.zipAction(for: items).id)
        }
    }

    public static func message(for action: QuickActionID) -> String {
        switch action {
        case .compress: return tr("Comprimir con Cabrio funciona con PDF, imágenes o videos (de un solo tipo a la vez). Elige otra acción abajo.")
        case .protect: return tr("Proteger con Cabrio funciona solo con PDF. Elige otra acción abajo.")
        case .ocr: return tr("Hacer buscable con Cabrio funciona solo con PDF. Elige otra acción abajo.")
        case .topdf: return tr("Convertir a PDF con Cabrio funciona solo con imágenes. Elige otra acción abajo.")
        case .zip: return tr("No se pudo preparar el ZIP con lo seleccionado.")
        }
    }
}

/// Decide qué hacer cuando el sistema entrega archivos a Cabrio (pura; la app solo ejecuta el resultado).
public enum QuickActionRouter {
    public static func route(files urls: [URL], requestURL: URL, now: Date, isExpired: Bool,
                             uid: uid_t = getuid(), fileManager: FileManager = .default,
                             item: (URL) -> FileItem) -> QuickActionOutcome {
        // Siempre se consume la petición, haya o no bloqueo, para que no quede una pendiente.
        let request = QuickActionRequest.consume(at: requestURL, now: now, uid: uid, fileManager: fileManager)
        if isExpired { return .locked }
        guard let request, QuickActionRequest.filesAreValid(urls, fileManager: fileManager) else { return .openPanel }
        return request.resolve(items: urls.map(item))
    }
}
