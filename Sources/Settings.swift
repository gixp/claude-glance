import AppKit
import SwiftUI

// User settings, stored in UserDefaults (domain local.claude-glance).
final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    enum Layout: String, CaseIterable { case rings, card }

    @Published var layout: Layout { didSet { d.set(layout.rawValue, forKey: "layout") } }
    @Published var showOverClaude: Bool { didSet { d.set(showOverClaude, forKey: "showOverClaude") } }
    @Published var showFinished: Bool { didSet { d.set(showFinished, forKey: "showFinished") } }
    /// 0 = until the chat is opened in Claude
    @Published var finishedTTLMinutes: Int { didSet { d.set(finishedTTLMinutes, forKey: "finishedTTLMinutes") } }
    @Published var menuBarIcon: Bool { didSet { d.set(menuBarIcon, forKey: "menuBarIcon") } }
    @Published var launchAtLogin: Bool { didSet { LoginItem.set(launchAtLogin) } }
    @Published var ringSize: Double { didSet { d.set(ringSize, forKey: "ringSize") } }
    @Published var ringTextSize: Double { didSet { d.set(ringTextSize, forKey: "ringTextSize") } }
    func resetRingSizes() { ringSize = 40; ringTextSize = 10 }
    /// "system", "ru" or "en"
    @Published var language: String {
        didSet {
            guard language != oldValue else { return }
            d.set(language, forKey: "language")
            d.synchronize()
            Relaunch.now()
        }
    }

    private init() {
        let d = UserDefaults.standard
        func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }
        layout = Layout(rawValue: env["CG_LAYOUT"] ?? d.string(forKey: "layout") ?? "") ?? .rings
        showOverClaude = bool("showOverClaude", false)
        showFinished = bool("showFinished", true)
        finishedTTLMinutes = d.object(forKey: "finishedTTLMinutes") == nil ? 0 : d.integer(forKey: "finishedTTLMinutes")
        menuBarIcon = bool("menuBarIcon", true)
        launchAtLogin = LoginItem.isOn
        ringSize = d.object(forKey: "ringSize") == nil ? 40 : d.double(forKey: "ringSize")
        ringTextSize = d.object(forKey: "ringTextSize") == nil ? 10 : d.double(forKey: "ringTextSize")
        language = d.string(forKey: "language") ?? "system"
    }
}

// Start at login through the LaunchAgent in ~/Library/LaunchAgents.
// Turning it off removes the file; the running copy keeps running until quit.
enum LoginItem {
    static let label = "local.claude-glance"
    static var path: String { NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist" }
    static var isOn: Bool { FileManager.default.fileExists(atPath: path) }

    static func set(_ on: Bool) {
        if on {
            guard !isOn else { return }
            let exe = Bundle.main.executablePath ?? NSHomeDirectory() + "/Applications/ClaudeGlance.app/Contents/MacOS/ClaudeGlance"
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [exe],
                "RunAtLoad": true,
                "KeepAlive": ["SuccessfulExit": false],
                "ProcessType": "Interactive",
            ]
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: URL(fileURLWithPath: path))
            }
        } else {
            try? FileManager.default.removeItem(atPath: path)
        }
    }
}

// Starts a fresh copy of the app and quits this one (used for a language change).
enum Relaunch {
    static func now() {
        let path = Bundle.main.bundlePath
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 0.6; open \"$0\" --args --settings", path]
        try? p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { exit(0) }
    }
}

// Actions other parts of the app call; set up by the app delegate.
@MainActor
enum Actions {
    static var openSettings: () -> Void = {}
    static var resetPosition: () -> Void = {}
    static var quit: () -> Void = { NSApp.terminate(nil) }
}

// MARK: - Settings window

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.05)))
        }
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    var hint: String? = nil
    @ViewBuilder var control: Control
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let hint {
                    Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control
        }
    }
}

struct SizeSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 13))
                Spacer()
                Text("\(Int(value.rounded())) pt").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var s = Settings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Text("Claude Glance")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(.top, 4)

            SettingsSection(title: t("ВИД", "VIEW")) {
                Picker("", selection: $s.layout) {
                    Text(t("Кольца в углу", "Rings in a corner")).tag(Settings.Layout.rings)
                    Text(t("Одна карточка", "One card")).tag(Settings.Layout.card)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                SettingRow(title: t("Позиция", "Position"), hint: t("Кольца: правый нижний угол. Карточка: правый верхний.\nДвигать: зажми ⌘ и тащи.", "Rings: bottom-right corner. Card: top-right.\nTo move: hold ⌘ and drag.")) {
                    Button(t("Вернуть по умолчанию", "Reset")) { Actions.resetPosition() }
                }
                SizeSlider(title: t("Размер колец", "Ring size"), value: $s.ringSize, range: 28...96)
                SizeSlider(title: t("Размер процента", "Percentage size"), value: $s.ringTextSize, range: 7...26)
                HStack {
                    Spacer()
                    Button(t("Сбросить размеры", "Reset sizes")) { s.resetRingSizes() }
                }
                SettingRow(title: t("Значок в строке меню", "Menu bar icon")) {
                    Toggle("", isOn: $s.menuBarIcon).toggleStyle(.switch).labelsHidden()
                }
            }

            SettingsSection(title: t("КОГДА ПОКАЗЫВАТЬ", "WHEN TO SHOW")) {
                SettingRow(title: t("Поверх самого Claude", "On top of Claude itself"), hint: t("Обычно прячется, когда Claude на переднем плане", "Normally hidden while Claude is in front")) {
                    Toggle("", isOn: $s.showOverClaude).toggleStyle(.switch).labelsHidden()
                }
                SettingRow(title: t("Показывать готовые чаты", "Show finished chats")) {
                    Toggle("", isOn: $s.showFinished).toggleStyle(.switch).labelsHidden()
                }
                SettingRow(title: t("Убирать готовые", "Remove finished")) {
                    Picker("", selection: $s.finishedTTLMinutes) {
                        Text(t("Когда открою чат", "When I open the chat")).tag(0)
                        Text(t("Через 5 мин", "After 5 min")).tag(5)
                        Text(t("Через 15 мин", "After 15 min")).tag(15)
                        Text(t("Через час", "After 1 hour")).tag(60)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            SettingsSection(title: t("СИСТЕМА", "SYSTEM")) {
                SettingRow(title: t("Язык", "Language")) {
                    Picker("", selection: $s.language) {
                        Text(t("Как в системе", "System")).tag("system")
                        Text("Русский").tag("ru")
                        Text("English").tag("en")
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingRow(title: t("Запускать при входе в систему", "Open at login")) {
                    Toggle("", isOn: $s.launchAtLogin).toggleStyle(.switch).labelsHidden()
                }
            }

            HStack {
                Text(t("Данные берутся из файлов десктопного Claude, только чтение.", "Reads the Claude desktop app's files. Read only."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(t("Выйти", "Quit")) { Actions.quit() }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 2)
        .padding(.bottom, 20)
        .frame(width: 460)
    }
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var hostingController: NSHostingController<SettingsView>?

    func show() {
        if window == nil {
            let controller = NSHostingController(rootView: SettingsView())
            let size = controller.sizeThatFits(in: NSSize(width: 460, height: 2000))
            let host = controller.view
            host.frame = NSRect(origin: .zero, size: size)
            host.autoresizingMask = [.width, .height]
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.cornerRadius = 26
            glass.contentView = host
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.toolbar = NSToolbar(identifier: "settings")
            w.toolbarStyle = .unified
            w.isMovableByWindowBackground = true
            w.isOpaque = false
            w.backgroundColor = .clear
            w.contentView = glass
            w.setContentSize(size)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.level = .floating
            w.center()
            hostingController = controller
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

}

// MARK: - Menu bar icon

@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private var item: NSStatusItem?
    private let store: StatusStore

    init(store: StatusStore) {
        self.store = store
        super.init()
    }

    func setVisible(_ on: Bool) {
        if on, item == nil {
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            it.button?.image = NSImage(systemSymbolName: "circle.dashed", accessibilityDescription: "Claude Glance")
            let menu = NSMenu()
            menu.delegate = self
            it.menu = menu
            item = it
        } else if !on, let it = item {
            NSStatusBar.system.removeStatusItem(it)
            item = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if store.rows.isEmpty {
            let empty = NSMenuItem(title: t("Сейчас ничего не выполняется", "Nothing is running"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        for row in store.rows {
            let pct: String
            switch row.state {
            case .done: pct = t("готово", "done")
            case .question: pct = t("вопрос", "question")
            case .waiting: pct = t("ждёт тебя", "waiting for you")
            case .running: pct = row.progress.map { "\(Int(($0 * 100).rounded()))%" } ?? t("работает", "working")
            }
            let mi = NSMenuItem(title: "\(row.title) · \(pct)", action: #selector(openRow(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = row.id
            if let t = row.task { mi.toolTip = t }
            menu.addItem(mi)
        }
        menu.addItem(.separator())
        let view = NSMenuItem(title: t("Вид", "View"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (l, title) in [(Settings.Layout.rings, t("Кольца в углу", "Rings in a corner")), (.card, t("Одна карточка", "One card"))] {
            let mi = NSMenuItem(title: title, action: #selector(setLayout(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = l.rawValue
            mi.state = Settings.shared.layout == l ? .on : .off
            sub.addItem(mi)
        }
        view.submenu = sub
        menu.addItem(view)
        let settings = NSMenuItem(title: t("Настройки…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: t("Выйти", "Quit"), action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func openRow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let row = store.rows.first(where: { $0.id == id }) else { return }
        store.open(row)
    }
    @objc private func setLayout(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let l = Settings.Layout(rawValue: raw) {
            Settings.shared.layout = l
        }
    }
    @objc private func openSettings() { Actions.openSettings() }
    @objc private func quit() { Actions.quit() }
}
