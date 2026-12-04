import SwiftUI
import CabrioDomain
import CabrioApplication

/// Estado de la bandeja: qué baldosas hay, sobre cuál está el archivo y qué se previsualiza.
@MainActor
final class TrayModel: ObservableObject {
    @Published var tiles: [TrayTile] = []
    @Published var hovered: String?
    private(set) var items: [FileItem] = []
    private(set) var urls: [URL] = []
    var suffix = Prefs.defaultSuffix
    var onDrop: (TrayTile, [URL]) -> Void = { _, _ in }

    func configure(items: [FileItem], suffix: String) {
        self.items = items
        self.urls = items.map(\.url)
        self.suffix = suffix
        self.tiles = TrayPlan.tiles(for: items)
        self.hovered = nil
    }

    var previewText: String? {
        guard let id = hovered, let tile = tiles.first(where: { $0.id == id }), let folder = items.first?.url.deletingLastPathComponent() else { return nil }
        let preview = TrayPlan.preview(for: tile, items: items, suffix: suffix) { name in
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
        }
        switch preview {
        case .name(let n): return L("→ %@", n)
        case .count(let n): return L("→ %d archivos", n)
        case .options: return L("→ Eliges las opciones en el panel")
        }
    }
}

extension TileFamily {
    var color: Color {
        switch self {
        case .sizeFormat: return .accentColor
        case .textBackgroundAudio: return .green
        case .cut: return Color(red: 0.93, green: 0.62, blue: 0.05)
        case .security: return .red
        case .neutral: return .secondary
        }
    }
}

/// Fila de baldosas; cada una es un destino de soltado.
struct TrayView: View {
    @ObservedObject var model: TrayModel
    /// Falso solo al dibujar a imagen (`ImageRenderer` no sabe pintar los destinos de soltado).
    var interactive = true

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(model.tiles) { tile in
                    TrayTileView(tile: tile, hovered: model.hovered == tile.id, interactive: interactive) { targeted in
                        if targeted { model.hovered = tile.id } else if model.hovered == tile.id { model.hovered = nil }
                    } onDrop: { urls in
                        model.onDrop(tile, urls.isEmpty ? model.urls : urls)
                    }
                }
            }
            Text(model.previewText ?? L("Suelta sobre una acción"))
                .font(.caption2).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity)
                .frame(height: 14)
        }
        .padding(10)
    }
}

struct TrayTileView: View {
    let tile: TrayTile
    let hovered: Bool
    var interactive = true
    let onTarget: (Bool) -> Void
    let onDrop: ([URL]) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let color = tile.family.color
        VStack(spacing: 5) {
            Image(systemName: tile.symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(color)
                .frame(height: 34)
            Text(L(tile.trayLabel))
                .font(.system(size: 11, weight: tile.isFeatured ? .semibold : .regular))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: 70, height: 68)
        .background(
            RoundedRectangle(cornerRadius: 11)
                .fill(color.opacity(hovered ? 0.28 : (tile.isFeatured ? 0.14 : 0.06)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(tile.isMore ? Color.secondary.opacity(0.6) : color.opacity(tile.isFeatured || hovered ? 0.9 : 0),
                              style: StrokeStyle(lineWidth: tile.isFeatured || hovered ? 1.5 : 1, dash: tile.isMore ? [4, 3] : []))
        )
        .scaleEffect(hovered ? 1.05 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .contentShape(RoundedRectangle(cornerRadius: 11))
        .modifier(TileDropModifier(enabled: interactive, help: L(tile.trayHelp), hovered: hovered, onTarget: onTarget, onDrop: onDrop))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L(tile.trayLabel))
        .accessibilityHint(L(tile.trayHelp))
        .accessibilityAddTraits(.isButton)
    }
}

private struct TileDropModifier: ViewModifier {
    let enabled: Bool
    let help: String
    let hovered: Bool
    let onTarget: (Bool) -> Void
    let onDrop: ([URL]) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .onDrop(of: [.fileURL], isTargeted: Binding(get: { hovered }, set: { onTarget($0) })) { providers in
                    FileURLLoader.load(providers) { onDrop($0) }
                    return true
                }
                .help(help)
        } else {
            content
        }
    }
}

/// Lee las URL de archivo de lo soltado, en el orden recibido.
enum FileURLLoader {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL?]
        init(count: Int) { urls = [URL?](repeating: nil, count: count) }
        func set(_ url: URL, at i: Int) { lock.withLock { urls[i] = url } }
        var all: [URL] { lock.withLock { urls.compactMap { $0 } } }
    }

    static func load(_ providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) {
        let box = Box(count: providers.count)
        let group = DispatchGroup()
        for (i, p) in providers.enumerated() {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL { box.set(url, at: i) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let urls = box.all
            MainActor.assumeIsolated { completion(urls) }
        }
    }
}
