// "Rings + desktop" layout: one element per chat that changes shape.
// On the desktop it is a card (title, line under it, ring); in any app it
// folds into just its ring. Hovering a folded ring unfolds that one card.
// The column sits in one of the four screen corners and grows away from it.
// By default the ring is on the side away from the screen edge (cards on the
// left edge: ring on the right), and a folding card slides its ring to the edge.

import AppKit
import SwiftUI
import Combine

enum Corner: String, CaseIterable {
    case bottomLeft, bottomRight, topLeft, topRight
    var left: Bool { self == .bottomLeft || self == .topLeft }
    var bottom: Bool { self == .bottomLeft || self == .bottomRight }
    var alignment: Alignment {
        switch self {
        case .bottomLeft: return .bottomLeading
        case .bottomRight: return .bottomTrailing
        case .topLeft: return .topLeading
        case .topRight: return .topTrailing
        }
    }
}

final class MorphState: ObservableObject {
    @Published var expanded = false        // the desktop is in focus
    @Published var corner: Corner = .bottomLeft
}

struct MorphItemView: View {
    @ObservedObject var settings = Settings.shared
    let row: Row
    let open: Bool
    let ringLeft: Bool

    var k: CGFloat { CGFloat(settings.cardTextSize) / 13 }
    var ring: CGFloat { CGFloat(settings.cardRingSize) }
    var num: CGFloat { CGFloat(settings.cardPercentSize) }       // the number inside the ring
    var pad: CGFloat { 8 * k }
    var foldedPad: CGFloat { CGFloat(settings.compactPadding) }   // glass around the ring while folded
    // full round on the ring side, a softer corner on the text side; folded it is a circle
    var shape: UnevenRoundedRectangle {
        let soft: CGFloat = open ? CGFloat(settings.cardLeftRadius) : 200, round: CGFloat = 200
        return ringLeft
            ? UnevenRoundedRectangle(topLeadingRadius: round, bottomLeadingRadius: round,
                                     bottomTrailingRadius: soft, topTrailingRadius: soft, style: .continuous)
            : UnevenRoundedRectangle(topLeadingRadius: soft, bottomLeadingRadius: soft,
                                     bottomTrailingRadius: round, topTrailingRadius: round, style: .continuous)
    }

    var subtitle: (String, Color) {
        switch row.state {
        case .waiting: return (t("Нужен твой ответ в чате", "Needs your answer in the chat"), Color(nsColor: stateColor(.waiting)))
        case .question: return (t("Вопрос: ", "Question: ") + (row.question ?? t("ждёт ответа", "waiting for an answer")),
                                Color(nsColor: stateColor(.waiting)))
        case .running, .done: return (row.title, .secondary)
        }
    }

    @ViewBuilder var center: some View {
        switch row.state {
        case .running:
            if let p = row.progress {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(Int((p * 100).rounded()))")
                        .font(.system(size: num, weight: .semibold, design: .rounded).monospacedDigit())
                    Text("%").font(.system(size: num * 0.63, weight: .semibold, design: .rounded))
                }
            } else if row.agents > 0 {
                Text("\(row.agents)")
                    .font(.system(size: num * 1.18, weight: .semibold, design: .rounded).monospacedDigit())
            }
        case .waiting, .question:
            Image(systemName: "ellipsis.bubble.fill")
                .font(.system(size: num * 1.2, weight: .semibold))
                .foregroundStyle(Color(nsColor: stateColor(.waiting)))
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: num * 1.2, weight: .bold))
                .foregroundStyle(Color(nsColor: stateColor(.done)))
        }
    }

    var ringView: some View {
        ZStack {
            RingProgress(fraction: row.state == .done || row.state == .question ? 1 : row.progress,
                         color: stateColor(row.state),
                         spinning: row.state == .running,
                         thickness: CGFloat(settings.cardBarThickness))
            center
                .foregroundStyle(.white)
        }
        .frame(width: ring, height: ring)
    }

    // width of the text column: the card minus the ring and the paddings
    var textWidth: CGFloat { max(40, cardWidth - ring - 2 * pad - 12 * k - 20 * k + pad) }

    var text: some View {
        let sub = subtitle
        return VStack(alignment: .leading, spacing: 2 * k) {
            Text(row.task ?? row.title)
                .font(.system(size: 13 * k, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
            Text(sub.0)
                .font(.system(size: 12 * k))
                .foregroundStyle(sub.1)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(width: textWidth, alignment: .leading)
    }

    // One glass shape that never disappears: unfolded it is the card, folded it
    // shrinks into a circle around the ring. The text keeps its width and slides
    // under the clipping edge while it fades, so nothing pops out of existence.
    var body: some View {
        ZStack(alignment: ringLeft ? .leading : .trailing) {
            text
                .padding(ringLeft ? .leading : .trailing, ring + pad + 12 * k)
                .padding(ringLeft ? .trailing : .leading, 20 * k)
                .opacity(open ? 1 : 0)
                .animation(open ? .easeOut(duration: 0.28).delay(0.12) : .easeIn(duration: 0.16), value: open)
            // folded, the glass circle hugs the ring (no padding); unfolded it comes back
            ringView
                .padding(open ? pad : foldedPad)
        }
        .frame(width: open ? cardWidth : ring + 2 * foldedPad, height: open ? ring + 2 * pad : ring + 2 * foldedPad,
               alignment: ringLeft ? .leading : .trailing)
        .clipShape(shape)
        // Glass alone leaves the window's pixels transparent, so the pointer would
        // fall through to the app below and the hover would flicker. A practically
        // invisible fill makes the whole card catch the pointer.
        .background(shape.fill(Color.black.opacity(0.012)))
        .glassEffect(.regular.interactive(), in: shape)
        .contentShape(shape)
    }
}

struct MorphView: View {
    @ObservedObject var settings = Settings.shared
    @ObservedObject var store: StatusStore
    @ObservedObject var ui: UIState
    @ObservedObject var state: MorphState
    @ObservedObject var visibility: Visibility
    let onDrag: (DragPhase) -> Void

    var body: some View {
        if visibility.shown {
            let rows = Array(store.rows.prefix(maxRings))
            // the most important chat sits at the corner, the rest stack away from it
            let ordered = state.corner.bottom ? Array(rows.reversed()) : rows
            VStack(alignment: state.corner.left ? .leading : .trailing, spacing: 8) {
                ForEach(ordered) { row in
                    MorphItemView(row: row, open: state.expanded || ui.hoveredRing == row.id,
                                  ringLeft: settings.ringSide == "auto" ? !state.corner.left : settings.ringSide == "left")
                        .onHover { h in
                            guard !state.expanded else { return }
                            if h { ui.hoveredRing = row.id } else if ui.hoveredRing == row.id { ui.hoveredRing = nil }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .onChanged { _ in onDrag(.changed) }
                                .onEnded { _ in onDrag(.ended(row)) }
                        )
                }
            }
            .padding(windowPad)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: state.corner.alignment)
            .animation(.spring(response: 0.55, dampingFraction: 0.86), value: state.expanded)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: ui.hoveredRing)
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.rows.map(\.id))
            .contextMenu { overlayMenu() }
        } else {
            Color.clear
        }
    }
}

@MainActor
final class MorphController {
    let store: StatusStore
    let ui = UIState()
    let state = MorphState()
    let visibility = Visibility()
    let panel = makeOverlayPanel()
    private let drag = DragTracker()
    private var cancellables: [AnyCancellable] = []
    private var visible = false
    var enabled = false { didSet { update() } }
    /// "Cards only": always unfolded, and shown only while the desktop is in focus
    var cardsOnly = false { didSet { update() } }

    private let kCorner = env["CG_SESSIONS_ROOT"] == nil ? "morphCorner" : "testMorphCorner"
    private let margin: CGFloat = 12

    init(store: StatusStore) {
        self.store = store
        state.corner = Corner(rawValue: env["CG_CORNER"] ?? UserDefaults.standard.string(forKey: kCorner) ?? "") ?? .bottomRight
        let host = FirstMouseHostingView(rootView: MorphView(store: store, ui: ui, state: state, visibility: visibility,
                                                             onDrag: { [weak self] p in self?.handleDrag(p) }))
        host.sizingOptions = []
        panel.contentView = host

        if let id = env["CG_HOVER"] {      // test hook: pretend a folded ring is hovered
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.ui.hoveredRing = id }
        }
        // $rows fires before the new list is stored and drawn: resize right here,
        // synchronously, so the stack never shows in a window of the old height
        rowCount = store.rows.count
        cancellables.append(store.$rows.sink { [weak self] rows in
            guard let self else { return }
            self.rowCount = rows.count
            if self.visible { self.layout() }
            DispatchQueue.main.async { self.update() }
        })
        for pub in [store.$claudeFrontmost.map { _ in () }.eraseToAnyPublisher(),
                    store.$claudeRunning.map { _ in () }.eraseToAnyPublisher(),
                    store.$desktopFocused.map { _ in () }.eraseToAnyPublisher(),
                    Settings.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher()] {
            cancellables.append(pub.sink { [weak self] in DispatchQueue.main.async { self?.update() } })
        }
    }

    private var k: CGFloat { CGFloat(Settings.shared.cardTextSize) / 13 }
    private var itemHeight: CGFloat {
        CGFloat(Settings.shared.cardRingSize) + max(16 * k, 2 * CGFloat(Settings.shared.compactPadding))
    }

    private var rowCount = 0
    // Always tall enough for the most chats it can show: a card still fading out
    // or a list that just grew never gets cut by the window edge. The empty part is
    // transparent, so clicks there reach what is below.
    private func size(wide: Bool) -> NSSize {
        let n = CGFloat(maxRings)
        let h = n * itemHeight + (n - 1) * 8 + windowPad * 2
        let w = (wide ? cardWidth : itemHeight) + windowPad * 2
        return NSSize(width: w, height: h)
    }

    private func frame(wide: Bool) -> NSRect {
        let s = size(wide: wide)
        let vf = (NSScreen.screens.first ?? NSScreen.main!).visibleFrame
        let c = state.corner
        let x = c.left ? vf.minX + margin - windowPad : vf.maxX - margin + windowPad - s.width
        let y = c.bottom ? vf.minY + margin - windowPad : vf.maxY - margin + windowPad - s.height
        return NSRect(x: x, y: y, width: s.width, height: s.height)
    }

    func resetPosition() {
        UserDefaults.standard.removeObject(forKey: kCorner)
        state.corner = .bottomRight
        layout()
    }

    // The window always has the unfolded width. It is transparent where there is
    // no card, so clicks there reach what is below; and because it never changes
    // width, a card unfolding on hover does not make the column jump sideways.
    private func layout() {
        guard !drag.moving else { return }
        let f = frame(wide: true)
        // setting the same frame again resets the hover tracking and makes an
        // unfolded card fold and unfold in a loop, so only move when it changed
        if panel.frame != f { panel.setFrame(f, display: true) }
    }

    // test hooks: CG_EXPANDED=1|0 fixes the state, CG_TOGGLE=1 flips it every 2 s
    private var forced: Bool? = env["CG_EXPANDED"].map { $0 == "1" }
    private var toggleTimer: Timer?

    func update() {
        if env["CG_TOGGLE"] != nil && toggleTimer == nil {
            forced = true
            toggleTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.forced?.toggle(); self?.update() }
            }
        }
        let desk = forced ?? store.desktopFocused
        let open = cardsOnly || (desk && Settings.shared.expandOnDesktop)
        if state.expanded != open {
            state.expanded = open
            if open { ui.hoveredRing = nil }
        }
        let overClaude = !store.claudeFrontmost || Settings.shared.showOverClaude || env["CG_FORCE_SHOW"] != nil
        let place = cardsOnly ? (desk || env["CG_FORCE_SHOW"] != nil) : overClaude
        let show = enabled && store.claudeRunning && rowCount > 0 && place
        if show {
            layout()
            if !visible { visible = true; visibility.shown = true; fade(panel, in: true) }
        } else if visible {
            visible = false
            fade(panel, in: false) { [weak self] in
                guard let self, !self.visible else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    // Command-drag anywhere; on release the column snaps to the nearest corner.
    private func handleDrag(_ phase: DragPhase) {
        drag.handle(phase, panel: panel, canMove: NSEvent.modifierFlags.contains(.command), movedTo: { f in
            let vf = screenContaining(NSPoint(x: f.midX, y: f.midY)).visibleFrame
            let left = f.midX < vf.midX, bottom = f.midY < vf.midY
            let c: Corner = bottom ? (left ? .bottomLeft : .bottomRight) : (left ? .topLeft : .topRight)
            UserDefaults.standard.set(c.rawValue, forKey: kCorner)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { state.corner = c }
            panel.setFrame(frame(wide: true), display: true, animate: true)
        }, clicked: { row in
            ui.hoveredRing = nil
            store.open(row)
        })
    }
}
