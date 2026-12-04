import AppKit
import SwiftUI
import CabrioDomain
import CabrioApplication
import CabrioAdapters

/// Panel que nunca toma el foco ni se vuelve ventana principal.
final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    convenience init(level: NSWindow.Level) {
        self.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        isFloatingPanel = true
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }
}

/// Estado visual del ícono de la barra de menú durante un arrastre.
enum IconDragState { case idle, near, targeted }

/// Detecta un arrastre de archivos en curso (monitor global de ratón + pasteboard de arrastre, sin permisos extra),
/// muestra la bandeja de acciones junto al ícono y amplía la zona de soltado. Sin trabajo por evento fuera de un arrastre de archivos.
@MainActor
final class TrayController {
    let model = TrayModel()
    var iconFrame: () -> NSRect? = { nil }
    var trial: () -> TrialState = { .licensed }
    var onIconState: (IconDragState) -> Void = { _ in }
    var onTileDrop: (TrayTile, [URL]) -> Void = { _, _ in }
    /// Soltado sobre la zona ampliada del ícono (hace lo mismo que soltar sobre el ícono).
    var onIconDrop: ([URL]) -> Void = { _ in }

    private enum Phase { case idle, waiting(changeCount: Int), rejected, active }
    private var phase = Phase.idle
    private var monitors: [Any] = []
    private let detector = FileKindDetector()
    private var panel: NSPanel?
    private var hosting: NSHostingView<TrayView>?
    private var catcher: NSPanel?
    private var hideWork: DispatchWorkItem?
    private var watchdog: Timer?
    private var near = false { didSet { if near != oldValue { publishIcon() } } }
    private var targeted = false { didSet { if targeted != oldValue { publishIcon() } } }

    func start() {
        model.onDrop = { [weak self] tile, urls in
            self?.onTileDrop(tile, urls)
            self?.finish()
        }
        let down = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDown() }
        }
        let up = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseUp() }
        }
        let drag = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDragged() }
        }
        monitors = [down, up, drag].compactMap { $0 }
    }

    /// Las vistas de soltado (ícono y zona ampliada) avisan cuando un arrastre entra o sale.
    func setTargeted(_ on: Bool) { targeted = on }

    // MARK: Eventos

    private func mouseDown() {
        if case .active = phase { finish() }
        phase = .waiting(changeCount: NSPasteboard(name: .drag).changeCount)
    }

    private func mouseUp() {
        guard case .active = phase else { phase = .idle; return }
        phase = .idle
        // Un margen para que un soltado sobre una baldosa llegue antes de retirar la bandeja.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            if case .active = self.phase { return }
            self.finish()
        }
    }

    private func mouseDragged() {
        switch phase {
        case .idle, .rejected: return
        case .waiting(let count):
            let pb = NSPasteboard(name: .drag)
            guard pb.changeCount != count else { return }   // aún no hay un arrastre real
            beginDrag(pb)
        case .active: update()
        }
    }

    private func beginDrag(_ pb: NSPasteboard) {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let items = urls.map { detector.item(for: $0) }
        guard TrayPlan.isSupported(items) else { phase = .rejected; return }
        model.configure(items: items, suffix: Prefs.suffix)
        phase = .active
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Arrastre cancelado (Esc) o terminado sin que llegara el «soltar».
                if case .active = self.phase, NSEvent.pressedMouseButtons & 1 == 0 { self.finish() }
            }
        }
        update()
    }

    // MARK: Estado

    private func update() {
        guard let icon = iconFrame() else { return }
        let point = NSEvent.mouseLocation
        let trayFrame = (panel?.isVisible == true) ? panel?.frame : nil
        near = TrayGeometry.isNear(point, icon: icon, tray: trayFrame)
        if near { showCatcher(around: icon) } else { catcher?.orderOut(nil) }
        let wants = TrayPolicy.shouldShow(mode: Prefs.trayMode, trial: trial(), nearIcon: near)
        if wants {
            hideWork?.cancel(); hideWork = nil
            showTray(below: icon)
        } else if panel?.isVisible == true, hideWork == nil {
            let work = DispatchWorkItem { [weak self] in
                self?.hideWork = nil
                self?.hideTray()
            }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }
    }

    /// Termina el arrastre: todo vuelve a su sitio.
    func finish() {
        watchdog?.invalidate(); watchdog = nil
        hideWork?.cancel(); hideWork = nil
        if case .active = phase { phase = .idle }
        hideTray()
        catcher?.orderOut(nil)
        model.hovered = nil
        near = false
        targeted = false
    }

    private func publishIcon() {
        onIconState(targeted ? .targeted : (near ? .near : .idle))
    }

    // MARK: Ventanas

    private func showTray(below icon: NSRect) {
        let panel = self.panel ?? makePanel()
        guard !model.tiles.isEmpty else { return }
        hosting?.rootView = TrayView(model: model)
        hosting?.layoutSubtreeIfNeeded()
        let size = hosting?.fittingSize ?? NSSize(width: 300, height: 100)
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: icon.midX, y: icon.midY)) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let frame = TrayGeometry.trayFrame(size: size, below: icon, visible: visible)
        if panel.isVisible { panel.setFrame(frame, display: true); return }
        panel.setFrame(frame, display: true)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = reduce ? 1 : 0
        panel.orderFrontRegardless()
        if !reduce {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }
        }
    }

    private func hideTray() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    private func makePanel() -> NSPanel {
        let panel = NonActivatingPanel(level: .popUpMenu)
        panel.hasShadow = true
        let host = NSHostingView(rootView: TrayView(model: model))
        host.autoresizingMask = [.width, .height]
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = Self.roundedMask(radius: 14)
        host.frame = effect.bounds
        effect.addSubview(host)
        panel.contentView = effect
        panel.setAccessibilityLabel(L("Acciones de Cabrio"))
        self.panel = panel
        self.hosting = host
        return panel
    }

    private func showCatcher(around icon: NSRect) {
        let frame = TrayGeometry.dropTargetFrame(around: icon)
        if catcher == nil {
            let p = NonActivatingPanel(level: NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1))
            p.hasShadow = false
            let view = StatusDropView(frame: NSRect(origin: .zero, size: frame.size))
            view.autoresizingMask = [.width, .height]
            view.onTargetChanged = { [weak self] on in self?.setTargeted(on) }
            view.onDrop = { [weak self] urls in
                self?.onIconDrop(urls)
                self?.finish()
            }
            p.contentView = view
            catcher = p
        }
        guard let catcher else { return }
        if catcher.frame != frame { catcher.setFrame(frame, display: false) }
        if !catcher.isVisible { catcher.orderFrontRegardless() }
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}
