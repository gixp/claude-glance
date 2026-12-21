import AppKit
import SwiftUI

var cardWidth: CGFloat { CGFloat(Settings.shared.cardWidth) }
let hoverCardWidth: CGFloat = 320
let windowPad: CGFloat = 14
let cardVPad: CGFloat = 4
let maxRows = 5
let moreHeight: CGFloat = 26
// Ring and percentage sizes come from Settings (sliders).
var ringSize: CGFloat { CGFloat(Settings.shared.ringSize) }
var ringSpacing: CGFloat { max(8, ringSize * 0.3) }
var ringText: CGFloat { CGFloat(Settings.shared.ringTextSize) }
let maxRings = 8

let claudeCoral = NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1)

func stateColor(_ s: RowState) -> NSColor {
    switch s {
    case .running: return NSColor(hex: Settings.shared.colorRunning) ?? claudeCoral
    case .waiting, .question: return NSColor(hex: Settings.shared.colorWaiting) ?? .systemOrange
    case .done: return NSColor(hex: Settings.shared.colorDone) ?? .systemGreen
    }
}

// Hover state shared by the views (SwiftUI @State needs a macro plugin the
// Command Line Tools do not ship, so it lives in an observable object).
final class UIState: ObservableObject {
    @Published var hoveredRing: String?
    @Published var cardHovered = false
}

// Where the ring column sits on screen: it grows away from the edge it was
// put against, and the hover card opens on the side with more room.
final class RingsPlacement: ObservableObject {
    @Published var growsUp = true
    @Published var cardOnRight = false
    /// near the top or bottom edge: the end ring's card lines up with that edge
    @Published var atEdge = true
}

func formatDuration(_ secs: TimeInterval) -> String {
    let s = max(0, Int(secs))
    if s < 3600 { return String(format: "%d:%02d", s / 60, s % 60) }
    return t("\(s / 3600) ч \(String(format: "%02d", (s % 3600) / 60)) мин", "\(s / 3600) h \(String(format: "%02d", (s % 3600) / 60)) min")
}

// MARK: - Progress strip (Core Animation, no per-frame CPU in the app)

final class StripView: NSView {
    private let track = CALayer()
    private let fill = CALayer()
    private let sheen = CAGradientLayer()
    var fraction: Double? = nil { didSet { update() } }
    var color: NSColor = claudeCoral { didSet { update() } }
    var animating = true { didSet { update() } }

    override init(frame: NSRect) { super.init(frame: frame); setup() }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }

    private func setup() {
        wantsLayer = true
        layer?.addSublayer(track)
        track.addSublayer(fill)
        fill.addSublayer(sheen)
        fill.masksToBounds = true
        track.masksToBounds = true
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        sheen.colors = [NSColor.white.withAlphaComponent(0).cgColor,
                        NSColor.white.withAlphaComponent(0.55).cgColor,
                        NSColor.white.withAlphaComponent(0).cgColor]
    }

    override func layout() { super.layout(); update() }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); update() }

    private func update() {
        let b = bounds
        guard b.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.5)
        track.frame = b
        track.cornerRadius = b.height / 2
        track.backgroundColor = NSColor.labelColor.withAlphaComponent(0.12).cgColor
        fill.cornerRadius = b.height / 2
        fill.backgroundColor = color.cgColor
        if let f = fraction {
            fill.removeAnimation(forKey: "slide")
            fill.frame = CGRect(x: 0, y: 0, width: max(b.height, b.width * CGFloat(f)), height: b.height)
        } else {
            fill.frame = CGRect(x: 0, y: 0, width: b.width * 0.28, height: b.height)
        }
        CATransaction.commit()

        if fraction == nil && animating {
            if fill.animation(forKey: "slide") == nil {
                let a = CABasicAnimation(keyPath: "position.x")
                a.fromValue = -b.width * 0.14
                a.toValue = b.width * 1.14
                a.duration = 1.6
                a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                fill.add(a, forKey: "slide")
            }
        } else if fraction == nil {
            fill.removeAnimation(forKey: "slide")
        }

        let sw = max(40, b.width * 0.25)
        sheen.frame = CGRect(x: -sw, y: 0, width: sw, height: b.height)
        if animating && fraction != nil {
            if sheen.animation(forKey: "sheen") == nil {
                let a = CABasicAnimation(keyPath: "position.x")
                a.fromValue = -sw / 2
                a.toValue = b.width + sw / 2
                a.duration = 1.8
                a.repeatCount = .infinity
                sheen.add(a, forKey: "sheen")
            }
            sheen.isHidden = false
        } else {
            sheen.removeAnimation(forKey: "sheen")
            sheen.isHidden = true
        }
    }
}

struct ProgressStrip: NSViewRepresentable {
    var fraction: Double?
    var color: NSColor
    var animating: Bool
    func makeNSView(context: Context) -> StripView { StripView() }
    func updateNSView(_ v: StripView, context: Context) {
        v.color = color
        v.animating = animating
        v.fraction = fraction
    }
}

// MARK: - Progress ring (Core Animation)
//
// Known progress (the chat has a task list): the arc fills like a progress bar.
// Unknown progress: a short arc spins. Animation runs in the render server.

final class RingNSView: NSView {
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    var fraction: Double? = nil { didSet { update() } }
    var color: NSColor = claudeCoral { didSet { update() } }
    var spinning = false { didSet { update() } }
    var thickness: CGFloat?
    var lineWidth: CGFloat { min(thickness ?? CGFloat(Settings.shared.ringThickness), min(bounds.width, bounds.height) * 0.3) }

    override init(frame: NSRect) { super.init(frame: frame); setup() }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }

    private func setup() {
        wantsLayer = true
        for l in [track, arc] {
            l.fillColor = nil
            l.lineWidth = lineWidth
            l.lineCap = .round
            layer?.addSublayer(l)
        }
        // A dark halo keeps the ring readable on light backgrounds.
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 3
        layer?.shadowOffset = .zero
    }

    override func layout() { super.layout(); update() }
    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); update() }

    private func update() {
        let b = bounds
        guard b.width > 0 else { return }
        let r = min(b.width, b.height) / 2 - lineWidth / 2 - 0.5
        let c = CGPoint(x: b.midX, y: b.midY)
        let path = CGMutablePath()
        // start at 12 o'clock, go clockwise
        path.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        let spin = spinning && fraction == nil
        track.lineWidth = lineWidth
        arc.lineWidth = lineWidth
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.6)
        track.frame = b; track.path = path
        track.strokeColor = NSColor.white.withAlphaComponent(0.22).cgColor
        arc.frame = b; arc.path = path
        arc.strokeColor = color.cgColor
        arc.strokeEnd = spin ? 0.28 : CGFloat(max(0, min(1, fraction ?? 0)))
        arc.isHidden = !spin && (fraction ?? 0) <= 0
        CATransaction.commit()

        if spin {
            if arc.animation(forKey: "spin") == nil {
                let a = CABasicAnimation(keyPath: "transform.rotation.z")
                a.fromValue = 0
                a.toValue = -2 * Double.pi
                a.duration = 1.1
                a.repeatCount = .infinity
                arc.add(a, forKey: "spin")
            }
        } else if arc.animation(forKey: "spin") != nil {
            arc.removeAnimation(forKey: "spin")
        }
    }
}

struct RingProgress: NSViewRepresentable {
    var fraction: Double?
    var color: NSColor
    var spinning: Bool
    var thickness: CGFloat? = nil
    func makeNSView(context: Context) -> RingNSView { RingNSView() }
    func updateNSView(_ v: RingNSView, context: Context) {
        v.thickness = thickness
        v.color = color
        v.spinning = spinning
        v.fraction = fraction
    }
}

// MARK: - Pill: one chat, styled after the macOS Tahoe low-battery alert
//
// A capsule of glass: two lines of text on the left, a progress ring with the
// number inside on the right.

struct PillView: View {
    @ObservedObject var settings = Settings.shared
    let row: Row

    var k: CGFloat { CGFloat(settings.cardTextSize) / 13 }
    var ring: CGFloat { CGFloat(settings.cardRingSize) }
    // full round on the right, around the ring; a softer corner on the left
    var ringLeft: Bool { settings.ringSide == "left" }
    var shape: UnevenRoundedRectangle {
        let soft = CGFloat(settings.cardLeftRadius), round: CGFloat = 200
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
        case .running, .done:
            return (row.title, .secondary)
        }
    }

    @ViewBuilder var center: some View {
        switch row.state {
        case .running:
            if let p = row.progress {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(Int((p * 100).rounded()))")
                        .font(.system(size: ring * 0.27, weight: .semibold, design: .rounded).monospacedDigit())
                    Text("%").font(.system(size: ring * 0.17, weight: .semibold, design: .rounded))
                }
            } else if row.agents > 0 {
                Text("\(row.agents)")
                    .font(.system(size: ring * 0.32, weight: .semibold, design: .rounded).monospacedDigit())
            }
        case .waiting, .question:
            Image(systemName: "ellipsis.bubble.fill")
                .font(.system(size: ring * 0.33, weight: .semibold))
                .foregroundStyle(Color(nsColor: stateColor(.waiting)))
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: ring * 0.33, weight: .bold))
                .foregroundStyle(Color(nsColor: stateColor(.done)))
        }
    }

    var body: some View {
        let sub = subtitle
        HStack(spacing: 12 * k) {
            if ringLeft {
            ZStack {
                RingProgress(fraction: row.state == .done || row.state == .question ? 1 : row.progress,
                             color: stateColor(row.state),
                             spinning: row.state == .running,
                             thickness: CGFloat(settings.cardBarThickness))
                center
            }
            .frame(width: ring, height: ring)
            }
            VStack(alignment: .leading, spacing: 2 * k) {
                Text(row.task ?? row.title)
                    .font(.system(size: 13 * k, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(sub.0)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(sub.1)
                .font(.system(size: 12 * k))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !ringLeft {
            ZStack {
                RingProgress(fraction: row.state == .done || row.state == .question ? 1 : row.progress,
                             color: stateColor(row.state),
                             spinning: row.state == .running,
                             thickness: CGFloat(settings.cardBarThickness))
                center
            }
            .frame(width: ring, height: ring)
            }
        }
        .padding(.leading, ringLeft ? 9 * k : 20 * k)
        .padding(.trailing, ringLeft ? 20 * k : 9 * k)
        .padding(.vertical, 8 * k)
        .frame(width: cardWidth)
        .contentShape(shape)
        .glassEffect(.regular.interactive(), in: shape)
    }
}

// MARK: - Card layout: all chats in one card

struct RowView: View {
    @ObservedObject var settings = Settings.shared
    let row: Row
    let onDrag: (DragPhase) -> Void

    /// text scale from the "Card text" slider (13 pt = 1)
    var k: CGFloat { CGFloat(settings.cardTextSize) / 13 }

    var accent: Color { Color(nsColor: stateColor(row.state)) }

    var need: (String, Color)? {
        switch row.state {
        case .waiting: return (t("Нужен твой ответ в чате", "Needs your answer in the chat"), Color(nsColor: stateColor(.waiting)))
        case .question: return (t("Вопрос: ", "Question: ") + (row.question ?? t("ждёт ответа", "waiting for an answer")), Color(nsColor: stateColor(.waiting)))
        case .running, .done: return nil
        }
    }

    var percentText: String? {
        guard row.state == .running || row.state == .waiting, let p = row.progress else { return nil }
        return "\(Int((p * 100).rounded()))%"
    }

    var isActive: Bool { row.state == .running || row.state == .waiting }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(row.task ?? row.title)
                    .font(.system(size: 13 * k, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if row.folder != "No folder" {
                    Text(row.folder)
                        .font(.system(size: 10.5 * k, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
            if let n = need {
                Text(n.0)
                    .font(.system(size: 12 * k, weight: .medium))
                    .foregroundStyle(n.1)
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                Text(row.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if isActive {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(formatDuration(ctx.date.timeIntervalSince(row.startedAt ?? ctx.date)))
                            .monospacedDigit()
                            .fixedSize()
                    }
                }
            }
            .font(.system(size: 11.5 * k))
            .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ProgressStrip(fraction: row.progress, color: stateColor(row.state),
                              animating: row.state == .running)
                    .frame(height: CGFloat(settings.cardBarThickness))
                if let p = percentText {
                    Text(p)
                        .font(.system(size: 11 * k, weight: .semibold).monospacedDigit())
                        .foregroundStyle(accent)
                        .fixedSize()
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { _ in onDrag(.changed) }
                .onEnded { _ in onDrag(.ended(row)) }
        )
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

enum DragPhase { case changed, ended(Row) }

final class Visibility: ObservableObject {
    @Published var shown = false
}

@MainActor
func overlayMenu() -> some View {
    Group {
        Button(t("Настройки…", "Settings…")) { Actions.openSettings() }
        Menu(t("Вид", "View")) {
            Button(t("Карточки на столе, кольца в приложениях", "Cards on the desktop, rings in apps")) { Settings.shared.layout = .both }
            Button(t("Только кольца", "Rings only")) { Settings.shared.layout = .rings }
            Button(t("Только карточки, на столе", "Cards only, on the desktop")) { Settings.shared.layout = .card }
        }
        Button(t("Вернуть на место по умолчанию", "Reset position")) { Actions.resetPosition() }
        Divider()
        Button(t("Выйти", "Quit")) { Actions.quit() }
    }
}

struct CardListView: View {
    @ObservedObject var settings = Settings.shared
    @ObservedObject var store: StatusStore
    @ObservedObject var visibility: Visibility
    let onDrag: (DragPhase) -> Void
    let onHeight: (CGFloat) -> Void

    var body: some View {
        if visibility.shown { card } else { Color.clear }
    }

    var card: some View {
        let shown = Array(store.rows.prefix(maxRows))
        return VStack(spacing: 8) {
            ForEach(shown) { row in
                PillView(row: row)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { _ in onDrag(.changed) }
                            .onEnded { _ in onDrag(.ended(row)) }
                    )
            }
            if store.rows.count > maxRows {
                Text(t("и ещё \(store.rows.count - maxRows)", "and \(store.rows.count - maxRows) more"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.vertical, 4)
                    .glassEffect(.regular, in: Capsule())
            }
        }
        .frame(width: cardWidth)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in onHeight(h) }
        .contextMenu { overlayMenu() }
        .padding(windowPad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

// MARK: - Rings layout: a column of rings, a card on hover

struct RingView: View {
    @ObservedObject var settings = Settings.shared
    let row: Row
    @ObservedObject var ui: UIState
    let onDrag: (DragPhase) -> Void

    @ViewBuilder var center: some View {
        switch row.state {
        case .running:
            if let p = row.progress {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(Int((p * 100).rounded()))")
                        .font(.system(size: ringText, weight: .bold, design: .rounded).monospacedDigit())
                    Text("%")
                        .font(.system(size: ringText * 0.7, weight: .bold, design: .rounded))
                }
            } else if row.agents > 0 {
                // no task list: the ring spins; the number is how many subagents work
                Text("\(row.agents)")
                    .font(.system(size: ringText * 1.2, weight: .bold, design: .rounded).monospacedDigit())
            }
        case .waiting, .question:
            // Claude waits for your reply
            Image(systemName: "ellipsis.bubble.fill")
                .font(.system(size: ringText * 1.3, weight: .semibold))
                .foregroundStyle(Color(nsColor: stateColor(.waiting)))
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: ringText * 1.3, weight: .heavy))
                .foregroundStyle(Color(nsColor: stateColor(.done)))
        }
    }

    var body: some View {
        let hovered = ui.hoveredRing == row.id
        ZStack {
            RingProgress(fraction: row.state == .done || row.state == .question ? 1 : row.progress,
                         color: stateColor(row.state),
                         spinning: row.state == .running)
            center
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 2)
        }
        .frame(width: ringSize, height: ringSize)
        .scaleEffect(hovered ? 1.12 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovered)
        .contentShape(Circle())
        .onHover { h in
            if h { ui.hoveredRing = row.id } else if ui.hoveredRing == row.id { ui.hoveredRing = nil }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { _ in onDrag(.changed) }
                .onEnded { _ in onDrag(.ended(row)) }
        )
        .contextMenu { overlayMenu() }
    }
}

struct RingsView: View {
    @ObservedObject var settings = Settings.shared
    @ObservedObject var store: StatusStore
    @ObservedObject var ui: UIState
    @ObservedObject var visibility: Visibility
    @ObservedObject var placement: RingsPlacement
    let onDrag: (DragPhase) -> Void

    var body: some View {
        if visibility.shown {
            // The first chat sits at the anchored end, the rest stack away from the edge.
            let rows = Array(store.rows.prefix(maxRings))
            let ordered = placement.growsUp ? Array(rows.reversed()) : rows
            VStack(spacing: ringSpacing) {
                ForEach(ordered) { row in
                    RingView(row: row, ui: ui, onDrag: onDrag)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .padding(windowPad)
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: placement.growsUp ? .bottom : .top)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: store.rows.map(\.id))
        } else {
            Color.clear
        }
    }
}

final class HoverTarget: ObservableObject {
    @Published var rowId: String?
}

// Details of one chat, shown next to its ring.
struct HoverRowView: View {
    @ObservedObject var settings = Settings.shared
    let row: Row

    var need: String? {
        switch row.state {
        case .waiting: return t("Нужен твой ответ в чате", "Needs your answer in the chat")
        case .question: return t("Вопрос: ", "Question: ") + (row.question ?? t("ждёт ответа", "waiting for an answer"))
        case .running, .done: return nil
        }
    }

    var badge: String {
        row.folder == "No folder" ? row.title : row.title + "  ·  " + row.folder
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.task ?? row.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let need {
                Text(need)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(nsColor: stateColor(.waiting)))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // badge with the chat, and how long it has been working, on one line
            HStack(spacing: 8) {
                Text(badge)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.09)))
                if row.state == .running || row.state == .waiting {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(formatDuration(ctx.date.timeIntervalSince(row.startedAt ?? ctx.date))
                             + (row.agents > 0 ? t("  ·  субагентов: \(row.agents)", "  ·  subagents: \(row.agents)") : ""))
                            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

struct HoverCardView: View {
    @ObservedObject var store: StatusStore
    @ObservedObject var ui: UIState
    @ObservedObject var target: HoverTarget
    @ObservedObject var placement: RingsPlacement
    let onClick: (Row) -> Void
    let onHeight: (CGFloat) -> Void

    var body: some View {
        if let id = target.rowId, let row = store.rows.first(where: { $0.id == id }) {
            PillView(row: row)
                .onTapGesture { onClick(row) }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in onHeight(h) }
                .onHover { h in ui.cardHovered = h }
                .padding(windowPad)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: placement.cardOnRight ? .leading : .trailing)
        } else {
            Color.clear
        }
    }
}
