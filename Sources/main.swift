// Claude Glance: shows what the Claude desktop app's Code chats are
// doing, as progress rings in a screen corner or as one Liquid Glass card.
//
// Data source (read only):
//   ~/Library/Application Support/Claude/claude-code-sessions/<acct>/<org>/local_*.json
//     title, folder, turnOpenAt (a turn is running)
//   ~/.claude/projects/<cwd>/<cliSessionId>.jsonl
//     the task list (update_plan), current tool, questions waiting for an answer

import AppKit
import SwiftUI
import Combine

let claudeBundleID = "com.anthropic.claudefordesktop"
let home = FileManager.default.homeDirectoryForCurrentUser.path
let env = ProcessInfo.processInfo.environment
let sessionsRoot = env["CG_SESSIONS_ROOT"] ?? home + "/Library/Application Support/Claude/claude-code-sessions"
let projectsRoot = env["CG_PROJECTS_ROOT"] ?? home + "/.claude/projects"

// Interface language: the setting, else the system's (CG_LANG=ru|en overrides).
// Read once at launch; changing it in Settings relaunches the app.
let uiRussian: Bool = {
    if let l = env["CG_LANG"] { return l.hasPrefix("ru") }
    switch UserDefaults.standard.string(forKey: "language") {
    case "ru": return true
    case "en": return false
    default: return (Locale.preferredLanguages.first ?? "en").hasPrefix("ru")
    }
}()
func t(_ ru: String, _ en: String) -> String { uiRussian ? ru : en }

// MARK: - Model

enum RowState: Int, Comparable {
    case waiting = 0, question = 1, running = 2, done = 3
    static func < (a: RowState, b: RowState) -> Bool { a.rawValue < b.rawValue }
}

struct PlanStep: Equatable { var content: String; var status: String }

struct Row: Identifiable, Equatable {
    let id: String              // desktop session id: local_…
    var title: String
    var folder: String
    var state: RowState
    var startedAt: Date?
    var endedAt: Date?
    var task: String?           // current plan step or current tool
    var question: String?       // the question Claude ended on
    var progress: Double?       // 0…1, nil when the chat has no task list
    var stepsDone = 0
    var stepsTotal = 0
    var agents = 0              // subagents still working
}

struct RawSession {
    var sessionId: String
    var cliSessionId: String?
    var title: String
    var cwd: String?
    var originCwd: String?
    var turnOpenAt: Double?
    var lastTurnEdgeAt: Double?
    var lastFocusedAt: Double?
    var isArchived: Bool
    var mtime: Date
}

// What the transcript says about the current turn. Built incrementally: only
// bytes appended since the last read are parsed.
struct TurnState {
    var offset: UInt64 = 0
    var plan: [PlanStep] = []
    var pendingAsks = Set<String>()
    var activity: String?
    var lastText: String?

    var currentStep: String? { plan.first { $0.status == "in_progress" }?.content }
    var stepsDone: Int { plan.filter { $0.status == "completed" }.count }
}

// MARK: - Reading the desktop app's state

final class SessionReader {
    private var cache: [String: RawSession] = [:]
    private var transcriptPathCache: [String: String] = [:]
    private var turns: [String: TurnState] = [:]          // transcript path -> state
    private var partial: [String: Data] = [:]

    func scan() -> [RawSession] {
        let fm = FileManager.default
        var out: [RawSession] = []
        var seen = Set<String>()
        guard let accounts = try? fm.contentsOfDirectory(atPath: sessionsRoot) else { return [] }
        for acct in accounts {
            let acctPath = sessionsRoot + "/" + acct
            guard let orgs = try? fm.contentsOfDirectory(atPath: acctPath) else { continue }
            for org in orgs {
                let orgPath = acctPath + "/" + org
                guard let files = try? fm.contentsOfDirectory(atPath: orgPath) else { continue }
                for f in files where f.hasPrefix("local_") && f.hasSuffix(".json") {
                    let p = orgPath + "/" + f
                    guard let attrs = try? fm.attributesOfItem(atPath: p),
                          let mtime = attrs[.modificationDate] as? Date else { continue }
                    seen.insert(p)
                    if let c = cache[p], c.mtime == mtime { out.append(c); continue }
                    if let s = parse(path: p, mtime: mtime) { cache[p] = s; out.append(s) }
                }
            }
        }
        for k in cache.keys where !seen.contains(k) { cache.removeValue(forKey: k) }
        return out
    }

    private func parse(path: String, mtime: Date) -> RawSession? {
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sid = obj["sessionId"] as? String else { return nil }
        func num(_ k: String) -> Double? { (obj[k] as? NSNumber)?.doubleValue }
        return RawSession(
            sessionId: sid,
            cliSessionId: obj["cliSessionId"] as? String,
            title: (obj["title"] as? String) ?? t("Без названия", "Untitled"),
            cwd: obj["cwd"] as? String,
            originCwd: obj["originCwd"] as? String,
            turnOpenAt: num("turnOpenAt"),
            lastTurnEdgeAt: num("lastTurnEdgeAt"),
            lastFocusedAt: num("lastFocusedAt"),
            isArchived: (obj["isArchived"] as? Bool) ?? false,
            mtime: mtime)
    }

    // Claude Code names a project folder after the cwd with every
    // non-alphanumeric UTF-16 unit replaced by "-".
    private func encode(_ path: String) -> String {
        var s = ""
        for u in path.utf16 {
            if (u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) {
                s.unicodeScalars.append(UnicodeScalar(u)!)
            } else { s += "-" }
        }
        return s
    }

    private func transcriptPath(for s: RawSession) -> String? {
        guard let cli = s.cliSessionId else { return nil }
        let fm = FileManager.default
        if let p = transcriptPathCache[cli], fm.fileExists(atPath: p) { return p }
        for dir in [s.cwd, s.originCwd].compactMap({ $0 }) {
            let p = projectsRoot + "/" + encode(dir) + "/" + cli + ".jsonl"
            if fm.fileExists(atPath: p) { transcriptPathCache[cli] = p; return p }
        }
        if let dirs = try? fm.contentsOfDirectory(atPath: projectsRoot) {
            for d in dirs {
                let p = projectsRoot + "/" + d + "/" + cli + ".jsonl"
                if fm.fileExists(atPath: p) { transcriptPathCache[cli] = p; return p }
            }
        }
        return nil
    }

    func turn(for s: RawSession) -> TurnState {
        guard let path = transcriptPath(for: s),
              let fh = FileHandle(forReadingAtPath: path) else { return TurnState() }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        var st = turns[path] ?? TurnState()
        if size < st.offset { st = TurnState(); partial[path] = nil }   // file was rewritten
        if size == st.offset { return st }
        let firstRead = st.offset == 0
        let maxFirst: UInt64 = 4_000_000
        let start = firstRead && size > maxFirst ? size - maxFirst : st.offset
        try? fh.seek(toOffset: start)
        guard var data = try? fh.readToEnd() else { return st }
        st.offset = start + UInt64(data.count)
        if firstRead && start > 0, let nl = data.firstIndex(of: UInt8(ascii: "\n")) {
            data = data.subdata(in: data.index(after: nl)..<data.endIndex)
        }
        if let p = partial[path] { data = p + data; partial[path] = nil }
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        if let last = lines.last, !last.isEmpty { partial[path] = Data(last) }
        if !lines.isEmpty { lines.removeLast() }
        for raw in lines where !raw.isEmpty { apply(Data(raw), to: &st) }
        turns[path] = st
        return st
    }

    private var finishedAgents = Set<String>()

    // Subagents of a chat that have not finished yet. Each one has
    // <project>/<cli>/subagents/agent-*.meta.json, which gets "finished": true
    // when it ends. A log untouched for 30 min counts as dead, not running.
    func runningAgents(for s: RawSession) -> [String] {
        guard let cli = s.cliSessionId, let tp = transcriptPath(for: s) else { return [] }
        let dir = (tp as NSString).deletingLastPathComponent + "/" + cli + "/subagents"
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        var out: [String] = []
        for f in files where f.hasSuffix(".meta.json") {
            let p = dir + "/" + f
            if finishedAgents.contains(p) { continue }
            guard let data = fm.contents(atPath: p),
                  let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if d["finished"] as? Bool == true { finishedAgents.insert(p); continue }
            let log = String(p.dropLast(".meta.json".count)) + ".jsonl"
            let m1 = (try? fm.attributesOfItem(atPath: log))?[.modificationDate] as? Date
            let m2 = (try? fm.attributesOfItem(atPath: p))?[.modificationDate] as? Date
            guard let last = [m1, m2].compactMap({ $0 }).max(),
                  Date().timeIntervalSince(last) < 30 * 60 else { continue }
            out.append(d["description"] as? String ?? t("субагент", "subagent"))
        }
        return out
    }

    private static let askTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    private func apply(_ raw: Data, to st: inout TurnState) {
        guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let type = obj["type"] as? String else { return }
        if obj["isSidechain"] as? Bool == true { return }
        let msg = obj["message"] as? [String: Any]
        if type == "user" {
            let origin = (obj["origin"] as? [String: Any])?["kind"] as? String
            if origin == "human" {
                // A new request from the person starts a new turn.
                st.plan = []; st.pendingAsks = []; st.activity = nil; st.lastText = nil
                return
            }
            for c in msg?["content"] as? [[String: Any]] ?? [] where c["type"] as? String == "tool_result" {
                if let id = c["tool_use_id"] as? String { st.pendingAsks.remove(id) }
            }
        } else if type == "assistant" {
            for c in msg?["content"] as? [[String: Any]] ?? [] {
                switch c["type"] as? String {
                case "text":
                    if let t = c["text"] as? String,
                       !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { st.lastText = t }
                case "tool_use":
                    let name = c["name"] as? String ?? ""
                    let id = c["id"] as? String ?? ""
                    let input = c["input"] as? [String: Any] ?? [:]
                    if name.hasSuffix("update_plan") {
                        applyPlan(input, to: &st)
                    } else {
                        st.activity = describe(tool: name, input: input)
                    }
                    if Self.askTools.contains(name) { st.pendingAsks.insert(id) }
                default: break
                }
            }
        }
    }

    // Mirrors the desktop task list: items replaces the list; advance closes
    // the step in progress and opens the next; done / start take 1-based indexes.
    private func applyPlan(_ input: [String: Any], to st: inout TurnState) {
        if let items = input["items"] as? [[String: Any]] {
            st.plan = items.map {
                PlanStep(content: $0["content"] as? String ?? "", status: $0["status"] as? String ?? "pending")
            }
        }
        if input["advance"] as? Bool == true,
           let i = st.plan.firstIndex(where: { $0.status == "in_progress" }) {
            st.plan[i].status = "completed"
            if let j = st.plan[(i + 1)...].firstIndex(where: { $0.status == "pending" }) {
                st.plan[j].status = "in_progress"
            }
        }
        if let done = input["done"] as? [NSNumber] {
            for n in done { let i = n.intValue - 1; if st.plan.indices.contains(i) { st.plan[i].status = "completed" } }
        }
        if let start = (input["start"] as? NSNumber)?.intValue {
            let i = start - 1
            if st.plan.indices.contains(i) {
                for k in st.plan.indices where st.plan[k].status == "in_progress" { st.plan[k].status = "completed" }
                st.plan[i].status = "in_progress"
            }
        }
    }

    private func describe(tool: String, input: [String: Any]) -> String {
        var name = tool
        if name.hasPrefix("mcp__") { name = name.components(separatedBy: "__").last ?? name }
        let names = ["Bash": t("Терминал", "Terminal"), "Read": t("Читает файл", "Reading"), "Edit": t("Правит файл", "Editing"), "Write": t("Пишет файл", "Writing"),
                     "Agent": t("Субагент", "Subagent"), "Task": t("Субагент", "Subagent"), "WebSearch": t("Ищет в сети", "Searching the web"), "WebFetch": t("Читает страницу", "Reading a page"),
                     "Grep": t("Ищет по коду", "Searching code"), "Glob": t("Ищет файлы", "Finding files"), "AskUserQuestion": t("Задаёт вопрос", "Asking a question"),
                     "Workflow": "Workflow", "Skill": "Skill", "ToolSearch": t("Подключает инструменты", "Loading tools")]
        name = names[name] ?? name
        var detail: String?
        if let d = input["description"] as? String { detail = d }
        else if let f = input["file_path"] as? String { detail = (f as NSString).lastPathComponent }
        else if let q = input["query"] as? String { detail = q }
        else if let u = input["url"] as? String { detail = u }
        else if let c = input["command"] as? String { detail = c }
        else if let p = input["pattern"] as? String { detail = p }
        guard var d = detail?.replacingOccurrences(of: "\n", with: " "), !d.isEmpty else { return name }
        if d.count > 80 { d = String(d.prefix(80)) + "…" }
        return name + ": " + d
    }
}

// MARK: - State machine

@MainActor
final class StatusStore: ObservableObject {
    @Published private(set) var rows: [Row] = []
    @Published private(set) var claudeRunning = false
    @Published private(set) var claudeFrontmost = false
    /// Finder in front with no Finder window open: the person is looking at the desktop.
    @Published private(set) var desktopFocused = false

    private let reader = SessionReader()
    private var running: [String: Date] = [:]
    private var finished: [String: Row] = [:]
    private var dismissed = Set<String>()
    private var timer: Timer?
    private var deskTimer: Timer?

    var shouldShow: Bool {
        claudeRunning && (!claudeFrontmost || Settings.shared.showOverClaude || env["CG_FORCE_SHOW"] != nil) && !rows.isEmpty
    }

    init() {
        refreshAppState()
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didActivateApplicationNotification,
                  NSWorkspace.didLaunchApplicationNotification,
                  NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // Front app and desktop first (cheap), so the overlays switch at once;
                    // the heavier session scan follows on the next run-loop turn.
                    self?.refreshAppState()
                    DispatchQueue.main.async { self?.tick() }
                }
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Closing the last Finder window or opening one changes "on the desktop"
        // without an app switch, so look five times a second (cheap unless Finder is in front).
        deskTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAppState() }
        }
        tick()
    }

    func refreshAppState() {
        let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: claudeBundleID).isEmpty
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == claudeBundleID
        if isRunning != claudeRunning { claudeRunning = isRunning }
        if front != claudeFrontmost { claudeFrontmost = front }
        let desk = Self.desktopIsFocused()
        if desk != desktopFocused { desktopFocused = desk }
    }

    static func desktopIsFocused() -> Bool {
        guard let finder = NSWorkspace.shared.frontmostApplication,
              finder.bundleIdentifier == "com.apple.finder" else { return false }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == finder.processIdentifier
            && (w[kCGWindowLayer as String] as? Int) == 0 {
            if let b = w[kCGWindowBounds as String] as? [String: Any],
               ((b["Width"] as? Double) ?? 0) > 120, ((b["Height"] as? Double) ?? 0) > 120 { return false }
        }
        return true
    }

    func tick() {
        refreshAppState()
        guard claudeRunning else {
            running.removeAll(); finished.removeAll()
            if !rows.isEmpty { rows = [] }
            return
        }
        let now = Date()
        let sessions = reader.scan()
        let byId = Dictionary(sessions.map { ($0.sessionId, $0) }, uniquingKeysWith: { a, _ in a })
        let current = sessions.filter { !$0.isArchived }.max { ($0.lastFocusedAt ?? 0) < ($1.lastFocusedAt ?? 0) }

        var out: [Row] = []
        for s in sessions where !s.isArchived {
            let isOpen = s.turnOpenAt != nil && now.timeIntervalSince(s.mtime) < 12 * 3600
            // Subagents can keep working after the main turn has ended.
            let recent = isOpen || running[s.sessionId] != nil
                || now.timeIntervalSince1970 - (s.lastTurnEdgeAt ?? 0) / 1000 < 3 * 3600
            let agents = recent ? reader.runningAgents(for: s) : []
            if isOpen || !agents.isEmpty {
                let started = running[s.sessionId]
                    ?? s.turnOpenAt.map { Date(timeIntervalSince1970: $0 / 1000) }
                    ?? s.lastTurnEdgeAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? now
                running[s.sessionId] = started
                finished.removeValue(forKey: s.sessionId)
                dismissed.remove(s.sessionId)
                let t = reader.turn(for: s)
                var task = t.currentStep ?? t.activity
                if !isOpen {
                    task = agents.count == 1 ? agents[0] : agents[0] + " (+\(agents.count - 1))"
                }
                var row = Row(id: s.sessionId, title: s.title, folder: folderName(s),
                              state: isOpen && !t.pendingAsks.isEmpty ? .waiting : .running,
                              startedAt: started, task: task)
                row.agents = agents.count
                if !t.plan.isEmpty {
                    let inProgress = t.plan.contains { $0.status == "in_progress" } ? 0.5 : 0
                    row.progress = min(0.97, (Double(t.stepsDone) + inProgress) / Double(t.plan.count))
                    row.stepsDone = t.stepsDone
                    row.stepsTotal = t.plan.count
                }
                out.append(row)
            } else if let started = running.removeValue(forKey: s.sessionId) {
                let t = reader.turn(for: s)
                let q = trailingQuestion(t.lastText)
                finished[s.sessionId] = Row(id: s.sessionId, title: s.title, folder: folderName(s),
                                            state: q == nil ? .done : .question,
                                            startedAt: started, endedAt: max(now, started),
                                            task: summaryLine(t.lastText) ?? t.plan.last?.content,
                                            question: q, progress: 1,
                                            stepsDone: t.plan.count, stepsTotal: t.plan.count)
            }
        }
        for id in running.keys where byId[id] == nil { running.removeValue(forKey: id) }

        // A finished row is "seen" once its chat is opened in Claude.
        for (id, row) in finished {
            guard let s = byId[id], !s.isArchived else { finished.removeValue(forKey: id); continue }
            let focusedAfter = (s.lastFocusedAt ?? 0) / 1000 > (row.endedAt?.timeIntervalSince1970 ?? 0)
            let isCurrentInFront = claudeFrontmost && current?.sessionId == id
            let ttl = Settings.shared.finishedTTLMinutes
            let tooOld = now.timeIntervalSince(row.endedAt ?? now) > (ttl > 0 ? Double(ttl) * 60 : 12 * 3600)
            if focusedAfter || isCurrentInFront || tooOld || dismissed.contains(id) {
                finished.removeValue(forKey: id)
            } else {
                var r = row; r.title = s.title
                if r.state == .question || Settings.shared.showFinished { out.append(r) }
            }
        }

        out.sort { a, b in
            if a.state != b.state { return a.state < b.state }
            return (a.startedAt ?? now) < (b.startedAt ?? now)
        }
        if out != rows { rows = out }
    }

    func dismiss(_ id: String) { dismissed.insert(id); finished.removeValue(forKey: id); tick() }
    func dismissAllFinished() { for id in finished.keys { dismissed.insert(id) }; finished.removeAll(); tick() }

    func open(_ row: Row) {
        if row.state == .done || row.state == .question { dismiss(row.id) }
        ClaudeLink.openChat(row.id)
    }

    private func folderName(_ s: RawSession) -> String {
        let p = s.originCwd ?? s.cwd ?? ""
        if p.isEmpty || p.contains("/scratch-workspaces/") { return "No folder" }
        return (p as NSString).lastPathComponent
    }

    private func cleanLine(_ s: Substring) -> String {
        var t = String(s).trimmingCharacters(in: .whitespaces)
        for p in ["#", "-", "*", ">"] { while t.hasPrefix(p) { t.removeFirst(); t = t.trimmingCharacters(in: .whitespaces) } }
        return t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
    }

    private func summaryLine(_ text: String?) -> String? {
        guard let text else { return nil }
        for l in text.split(separator: "\n") {
            let c = cleanLine(l)
            if !c.isEmpty { return c.count > 120 ? String(c.prefix(120)) + "…" : c }
        }
        return nil
    }

    // The question Claude ended its answer on, if it did.
    private func trailingQuestion(_ text: String?) -> String? {
        guard let text else { return nil }
        let lines = text.split(separator: "\n").map(cleanLine).filter { !$0.isEmpty }
        guard var last = lines.last else { return nil }
        while let ch = last.last, "*_`)»\"'".contains(ch) { last.removeLast() }
        guard last.hasSuffix("?") else { return nil }
        if let r = last.dropLast().range(of: ". ", options: .backwards) { last = String(last[r.upperBound...]) }
        return last
    }

    func debugDump() -> String {
        tick()
        var lines = ["claudeRunning=\(claudeRunning) frontmost=\(claudeFrontmost) rows=\(rows.count)"]
        for r in rows {
            let p = r.progress.map { String(format: "%.0f%%", $0 * 100) } ?? "-"
            lines.append("  [\(r.state)] \(r.title) — \(r.folder) — task: \(r.task ?? "-") — \(p) \(r.stepsDone)/\(r.stepsTotal)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Opening a chat

@MainActor
enum ClaudeLink {
    static func openChat(_ id: String) {
        guard let url = URL(string: "claude://code/continue?session=\(id)") else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open(url, configuration: cfg, completionHandler: nil)
    }
}
