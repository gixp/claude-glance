import AppKit
import SwiftUI
import Combine

// MARK: - Window plumbing

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class FirstMouseHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

func makeOverlayPanel() -> OverlayPanel {
    let p = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    // Just below the Dock: above normal windows, but a shown Dock covers it.
    p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    p.isMovable = false
    p.hidesOnDeactivate = false
    p.isReleasedWhenClosed = false
    p.alphaValue = 0
    return p
}

func screenContaining(_ p: NSPoint) -> NSScreen {
    NSScreen.screens.first { $0.frame.insetBy(dx: -2, dy: -2).contains(p) } ?? NSScreen.screens.first ?? NSScreen.main!
}

// Keeps a frame inside the screen's visible area (transparent padding may stick out).
func clampToScreen(_ f: NSRect, near p: NSPoint) -> NSRect {
    var f = f
    let vf = screenContaining(p).visibleFrame.insetBy(dx: -windowPad, dy: -windowPad)
    if f.maxX > vf.maxX { f.origin.x = vf.maxX - f.width }
    if f.minX < vf.minX { f.origin.x = vf.minX }
    if f.maxY > vf.maxY { f.origin.y = vf.maxY - f.height }
    if f.minY < vf.minY { f.origin.y = min(vf.minY, vf.maxY - f.height) }
    return f
}

// Click vs drag on an overlay element.
@MainActor
final class DragTracker {
    private var startMouse: NSPoint?
    private var startOrigin: NSPoint?
    private(set) var moving = false
    private var movingWindow = false     // the drag started with Command held

    func handle(_ phase: DragPhase, panel: NSWindow?, canMove: Bool = true,
                movedTo: (NSRect) -> Void, clicked: (Row) -> Void) {
        let mouse = NSEvent.mouseLocation
        switch phase {
        case .changed:
            if startMouse == nil { startMouse = mouse; startOrigin = panel?.frame.origin; moving = false }
            guard let sm = startMouse, let so = startOrigin else { return }
            let dx = mouse.x - sm.x, dy = mouse.y - sm.y
            if !moving && hypot(dx, dy) > 4 { moving = true }
            if moving && canMove { movingWindow = true }
            if movingWindow { panel?.setFrameOrigin(NSPoint(x: so.x + dx, y: so.y + dy)) }
        case .ended(let row):
            let wasMoving = moving, moved = movingWindow
            startMouse = nil; startOrigin = nil; moving = false; movingWindow = false
            if wasMoving { if moved, let f = panel?.frame { movedTo(f) } } else { clicked(row) }
        }
    }
}

@MainActor
func fade(_ panel: NSPanel, in show: Bool, done: (() -> Void)? = nil) {
    if show { panel.orderFrontRegardless() }
    NSAnimationContext.runAnimationGroup({ ctx in
        ctx.duration = show ? 0.12 : 0.09
        ctx.timingFunction = CAMediaTimingFunction(name: show ? .easeOut : .easeIn)
        panel.animator().alphaValue = show ? 1 : 0
    }, completionHandler: {
        MainActor.assumeIsolated { done?() }
    })
}

// MARK: - Card layout

@MainActor
final class CardController {
    let store: StatusStore
    let panel = makeOverlayPanel()
    let visibility = Visibility()
    private let drag = DragTracker()
    private var cancellables: [AnyCancellable] = []
    private var visible = false
    private var cardHeight: CGFloat = 90
    var enabled = false { didSet { update() } }
    /// On the desktop: below every window, on all Spaces, shown whenever there is something to show.
    var onDesktop = false {
        didSet {
            guard onDesktop != oldValue else { return }
            if onDesktop {
                panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
                panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            } else {
                panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            }
            layout(); update()
        }
    }

    private var prefix: String { (env["CG_SESSIONS_ROOT"] == nil ? "" : "test") + (onDesktop ? "deskCard" : "anchorTopRight") }
    private var kX: String { prefix + "X" }
    private var kY: String { prefix + "Y" }

    init(store: StatusStore) {
        self.store = store
        var onHeight: (CGFloat) -> Void = { _ in }
        let root = CardListView(store: store, visibility: visibility,
                                onDrag: { [weak self] p in self?.handleDrag(p) },
                                onHeight: { h in onHeight(h) })
        let host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        onHeight = { [weak self] h in
            guard let self, abs(h - self.cardHeight) > 0.5 else { return }
            self.cardHeight = h
            self.layout()
        }
        for pub in [store.$rows.map { _ in () }.eraseToAnyPublisher(),
                    store.$desktopFocused.map { _ in () }.eraseToAnyPublisher(),
                    store.$claudeFrontmost.map { _ in () }.eraseToAnyPublisher(),
                    store.$claudeRunning.map { _ in () }.eraseToAnyPublisher()] {
            cancellables.append(pub.sink { [weak self] in DispatchQueue.main.async { self?.update() } })
        }
    }

    private var anchor: NSPoint {
        let d = UserDefaults.standard
        if d.object(forKey: kX) != nil {
            let p = NSPoint(x: d.double(forKey: kX), y: d.double(forKey: kY))
            if NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(NSPoint(x: p.x - 40, y: p.y - 20)) }) {
                return p
            }
        }
        let vf = (NSScreen.screens.first ?? NSScreen.main!).visibleFrame
        if onDesktop {
            // top-left of the desktop, out of the way of corner widgets
            return NSPoint(x: vf.minX + 16 + cardWidth + windowPad * 2, y: vf.maxY - 8)
        }
        return NSPoint(x: vf.maxX - 6, y: vf.maxY - 4)
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: kX)
        UserDefaults.standard.removeObject(forKey: kY)
        layout()
    }

    func layout() {
        guard !drag.moving else { return }
        let a = anchor
        let w = cardWidth + windowPad * 2, h = cardHeight + windowPad * 2
        panel.setFrame(clampToScreen(NSRect(x: a.x - w, y: a.y - h, width: w, height: h),
                                     near: NSPoint(x: a.x - 40, y: a.y - 20)), display: true)
    }

    func update() {
        // cards are for the desktop only: never on top of an app
        let onDesk = store.desktopFocused || env["CG_FORCE_SHOW"] != nil
        let show = enabled && store.claudeRunning && !store.rows.isEmpty && onDesk
        if show {
            layout()
            if !visible { visible = true; visibility.shown = true; fade(panel, in: true) }
        } else if visible {
            visible = false
            fade(panel, in: false) { [weak self] in
                guard let self, !self.visible else { return }
                self.visibility.shown = false
                self.panel.orderOut(nil)
            }
        }
    }

    private func handleDrag(_ phase: DragPhase) {
        drag.handle(phase, panel: panel, canMove: NSEvent.modifierFlags.contains(.command), movedTo: { f in
            UserDefaults.standard.set(f.maxX, forKey: kX)
            UserDefaults.standard.set(f.maxY, forKey: kY)
        }, clicked: { row in store.open(row) })
    }
}

// MARK: - Rings layout

@MainActor
final class RingsController {
    let store: StatusStore
    let ui = UIState()
    let placement = RingsPlacement()
    let panel = makeOverlayPanel()
    let cardPanel = makeOverlayPanel()
    let visibility = Visibility()
    let target = HoverTarget()
    private let drag = DragTracker()
    private var cancellables: [AnyCancellable] = []
    private var visible = false
    private var cardVisible = false
    private var cardHeight: CGFloat = 80
    private var hideWork: DispatchWorkItem?
    var enabled = false { didSet { update() } }

    // The saved spot: x of the column's centre, y of the edge it grows from.
    private let prefix = env["CG_SESSIONS_ROOT"] == nil ? "rings" : "testRings"
    private var kX: String { prefix + "X" }
    private var kY: String { prefix + "Y" }
    private var kUp: String { prefix + "GrowsUp" }
    private var kRight: String { prefix + "CardOnRight" }
    private var kEdge: String { prefix + "AtEdge" }

    init(store: StatusStore) {
        self.store = store
        let rings = RingsView(store: store, ui: ui, visibility: visibility, placement: placement,
                              onDrag: { [weak self] p in self?.handleDrag(p) })
        let host = FirstMouseHostingView(rootView: rings)
        host.sizingOptions = []
        panel.contentView = host

        var onHeight: (CGFloat) -> Void = { _ in }
        let card = HoverCardView(store: store, ui: ui, target: target, placement: placement,
                                 onClick: { [weak self] row in
                                     self?.hideCard(now: true)
                                     self?.store.open(row)
                                 },
                                 onHeight: { h in onHeight(h) })
        let cardHost = FirstMouseHostingView(rootView: card)
        cardHost.sizingOptions = []
        cardPanel.contentView = cardHost
        onHeight = { [weak self] h in
            guard let self, abs(h - self.cardHeight) > 0.5 else { return }
            self.cardHeight = h
            self.placeCard()
        }

        loadPlacement()
        cancellables.append(store.$desktopFocused.sink { [weak self] _ in DispatchQueue.main.async { self?.update() } })
        if let id = env["CG_HOVER"] {      // test hook: pretend a ring is hovered
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.ui.hoveredRing = id }
        }
        for pub in [store.$rows.map { _ in () }.eraseToAnyPublisher(),
                    store.$claudeFrontmost.map { _ in () }.eraseToAnyPublisher(),
                    store.$claudeRunning.map { _ in () }.eraseToAnyPublisher()] {
            cancellables.append(pub.sink { [weak self] in DispatchQueue.main.async { self?.update() } })
        }
        for pub in [ui.$hoveredRing.map { _ in () }.eraseToAnyPublisher(),
                    ui.$cardHovered.map { _ in () }.eraseToAnyPublisher(),
                    store.$rows.map { _ in () }.eraseToAnyPublisher()] {
            cancellables.append(pub.sink { [weak self] in DispatchQueue.main.async { self?.updateHover() } })
        }
    }

    private func loadPlacement() {
        let d = UserDefaults.standard
        placement.growsUp = d.object(forKey: kUp) == nil ? true : d.bool(forKey: kUp)
        placement.cardOnRight = d.bool(forKey: kRight)
        placement.atEdge = d.object(forKey: kEdge) == nil ? true : d.bool(forKey: kEdge)
    }

    private var shownRows: [Row] { Array(store.rows.prefix(maxRings)) }

    private var anchor: NSPoint {
        let d = UserDefaults.standard
        if d.object(forKey: kX) != nil {
            let p = NSPoint(x: d.double(forKey: kX), y: d.double(forKey: kY))
            if NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -4, dy: -4).contains(p) }) { return p }
        }
        // default: bottom-right corner, growing up
        let vf = (NSScreen.screens.first ?? NSScreen.main!).visibleFrame
        return NSPoint(x: vf.maxX - 6 - ringSize / 2, y: vf.minY + 6 - windowPad)
    }

    func resetPosition() {
        let d = UserDefaults.standard
        for k in [kX, kY, kUp, kRight, kEdge] { d.removeObject(forKey: k) }
        loadPlacement()
        layout()
    }

    private func layout() {
        guard !drag.moving else { return }
        let n = CGFloat(max(1, shownRows.count))
        let w = ringSize + windowPad * 2
        let h = n * ringSize + (n - 1) * ringSpacing + windowPad * 2
        let a = anchor
        let f = NSRect(x: a.x - w / 2, y: placement.growsUp ? a.y : a.y - h, width: w, height: h)
        panel.setFrame(clampToScreen(f, near: a), display: true)
        if cardVisible { placeCard() }
    }

    func update() {
        let onDesk = Settings.shared.layout == .both && store.desktopFocused
        let show = enabled && store.shouldShow && !onDesk
        if show {
            layout()
            if !visible { visible = true; visibility.shown = true; fade(panel, in: true) }
        } else {
            if visible {
                visible = false
                fade(panel, in: false) { [weak self] in
                    guard let self, !self.visible else { return }
                    self.panel.orderOut(nil)     // content stays built: the next show is instant
                }
            }
            hideCard(now: true)
        }
    }

    // MARK: hover card

    private func updateHover() {
        guard visible else { hideCard(now: true); return }
        let want = ui.hoveredRing ?? (ui.cardHovered ? target.rowId : nil)
        if let want, !drag.moving, store.rows.contains(where: { $0.id == want }) {
            hideWork?.cancel(); hideWork = nil
            if target.rowId != want { target.rowId = want }
            placeCard()
            if !cardVisible { cardVisible = true; fade(cardPanel, in: true) }
        } else {
            hideCard(now: false)
        }
    }

    private func hideCard(now: Bool) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if !now && (self.ui.hoveredRing != nil || self.ui.cardHovered) { return }
            guard self.cardVisible else { return }
            self.cardVisible = false
            fade(self.cardPanel, in: false) { [weak self] in
                guard let self, !self.cardVisible else { return }
                self.cardPanel.orderOut(nil)
                self.target.rowId = nil
                self.ui.cardHovered = false
            }
        }
        hideWork = work
        if now { work.perform() } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work) }
    }

    private func placeCard() {
        guard let id = target.rowId, let i = shownRows.firstIndex(where: { $0.id == id }) else { return }
        let rf = panel.frame
        let step = ringSize + ringSpacing
        // rows[0] sits at the anchored end of the column
        let centerY = placement.growsUp
            ? rf.minY + windowPad + ringSize / 2 + CGFloat(i) * step
            : rf.maxY - windowPad - ringSize / 2 - CGFloat(i) * step
        let w = cardWidth + windowPad * 2, h = cardHeight + windowPad * 2
        // 14 pt between the ring and the card glass
        let x = placement.cardOnRight ? rf.maxX - windowPad : rf.minX + windowPad - w
        // The ring at the anchored end lines its card up with its own edge
        // (bottom when the stack grows up, top when it grows down); the rest centre.
        var y = centerY - h / 2
        // Near the top or bottom third of the screen only; in the middle it centres too.
        let vf = screenContaining(NSPoint(x: rf.midX, y: centerY)).visibleFrame
        let rel = (centerY - vf.minY) / max(vf.height, 1)
        let atEdge = placement.growsUp ? rel < 1.0 / 3 : rel > 2.0 / 3
        if i == 0 && atEdge {
            y = placement.growsUp ? centerY - ringSize / 2 - windowPad
                                  : centerY + ringSize / 2 + windowPad - h
        }
        let f = NSRect(x: x, y: y, width: w, height: h)
        cardPanel.setFrame(clampToScreen(f, near: NSPoint(x: rf.midX, y: centerY)), display: true)
    }

    private func handleDrag(_ phase: DragPhase) {
        if case .changed = phase, drag.moving, NSEvent.modifierFlags.contains(.command) { hideCard(now: true) }
        drag.handle(phase, panel: panel, canMove: NSEvent.modifierFlags.contains(.command), movedTo: { f in
            // Grow away from the nearer screen edge; open the card toward the wider side.
            let vf = screenContaining(NSPoint(x: f.midX, y: f.midY)).visibleFrame
            let up = f.midY < vf.midY
            let right = f.midX < vf.midX
            // middle third of the screen height: every card is centred on its ring
            let rel = (f.midY - vf.minY) / max(vf.height, 1)
            let edge = rel < 1.0 / 3 || rel > 2.0 / 3
            placement.growsUp = up
            placement.cardOnRight = right
            placement.atEdge = edge
            let d = UserDefaults.standard
            d.set(f.midX, forKey: kX)
            d.set(up ? f.minY : f.maxY, forKey: kY)
            d.set(up, forKey: kUp)
            d.set(right, forKey: kRight)
            d.set(edge, forKey: kEdge)
            layout()
        }, clicked: { row in
            hideCard(now: true)
            store.open(row)
        })
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var store: StatusStore!
    var card: CardController!
    var rings: RingsController!
    var morph: MorphController!
    var settingsWindow: SettingsWindowController!
    var statusItem: StatusItemController!
    var cancellables: [AnyCancellable] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            store = StatusStore()
            card = CardController(store: store)
            rings = RingsController(store: store)
            morph = MorphController(store: store)
            settingsWindow = SettingsWindowController()
            statusItem = StatusItemController(store: store)

            Actions.openSettings = { [weak self] in self?.settingsWindow.show() }
            Actions.resetPosition = { [weak self] in
                self?.card.resetPosition(); self?.rings.resetPosition(); self?.morph.resetPosition()
            }

            let s = Settings.shared
            cancellables.append(s.$layout.sink { [weak self] l in
                DispatchQueue.main.async {
                    self?.card.enabled = false            // the old floating card is no longer used
                    self?.rings.enabled = (l == .rings)
                    self?.morph.cardsOnly = (l == .card)
                    self?.morph.enabled = (l == .both || l == .card)
                }
            })
            cancellables.append(s.$menuBarIcon.sink { [weak self] on in
                DispatchQueue.main.async { self?.statusItem.setVisible(on) }
            })
            cancellables.append(s.objectWillChange.sink { [weak self] in
                DispatchQueue.main.async { self?.store.tick(); self?.rings.update(); self?.card.layout() }
            })
        }
    }

    // Opening the app again (Finder, Spotlight) shows the settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { settingsWindow.show() }
        return false
    }
}

@main
struct Main {
    static func main() {
        if CommandLine.arguments.contains("--dump") {
            MainActor.assumeIsolated { print(StatusStore().debugDump()) }
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render-settings"), i + 1 < CommandLine.arguments.count {
            MainActor.assumeIsolated {
                let r = ImageRenderer(content: SettingsView(picker: PickerState())
                    .background(Color(white: 0.16)).environment(\.colorScheme, .dark))
                r.scale = 2
                if let img = r.nsImage, let tiff = img.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                }
            }
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        if CommandLine.arguments.contains("--settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { Actions.openSettings() } }
        }
        app.run()
    }
}
