import AppKit
import ApplicationServices
import SQLite3
import OSLog

/// Operates only on the question form mounted by the desktop app. The ordinary
/// composer is outside that form, even though both expose a ProseMirror editor.
enum CodexDesktopQuestionInput {
    static let log = Logger(subsystem: "com.quotaview", category: "codex-question")

    struct Target: Equatable {
        let thread: UUID
        let turnHash: String
        let callID: String
        let question: String
        let options: [String]
    }

    struct Option: Equatable {
        let label: String
        let button: AXUIElement
    }

    struct Card: Equatable {
        let target: Target
        let window: AXUIElement
        let form: AXUIElement
        let editor: AXUIElement
        let send: AXUIElement
        let options: [Option]

        func draftState(for answer: String) throws -> DraftState {
            guard options.map(\.label) == target.options,
                  let editorNode = Node(editor), let text = editorDraft(editorNode) else { throw PreparationError.cardUnavailable }
            var checked = [String](), fullyReadable = true
            for option in options {
                let state = checkedFlag(attribute(option.button, "AXValue")) ?? checkedFlag(attribute(option.button, "AXSelected"))
                if state == true { checked.append(option.label) }
                if state == nil { fullyReadable = false }
            }
            return try DraftState(answer: answer, text: text, choices: target.options, checked: checked,
                                  fullyReadable: fullyReadable, sendEnabled: attribute(send, "AXEnabled") as? Bool)
        }
    }

    static func checkedFlag(_ value: CFTypeRef?) -> Bool? {
        if let number = value as? NSNumber {
            if number == 0 { return false }
            if number == 1 { return true }
        }
        switch (value as? String)?.lowercased() {
        case "1", "true", "on": return true
        case "0", "false", "off": return false
        default: return nil
        }
    }

    enum DraftState: Equatable {
        case empty, matchingText, matchingOption, unreadable

        init(answer: String, text: String, choices: [String], checked: [String],
             fullyReadable: Bool = true, sendEnabled: Bool? = nil) throws {
            guard choices.filter({ $0 == answer }).count <= 1, checked.count <= 1,
                  checked.allSatisfy(choices.contains) else { throw PreparationError.draftUnavailable }
            guard (text.isEmpty || text == answer), (checked.isEmpty || checked == [answer])
            else { throw PreparationError.differentDraft }
            if !checked.isEmpty { self = .matchingOption }
            else if text == answer { self = .matchingText }
            else if fullyReadable || sendEnabled == false { self = .empty }
            else { self = .unreadable }
        }
    }

    enum PreparationError: Error {
        case cardUnavailable, differentDraft, draftUnavailable, sendUnavailable

        var message: IslandDetailText {
            switch self {
            case .cardUnavailable: .init("未找到匹配的原题，草稿已保留。", "Could not match the original question. Your draft is saved.")
            case .draftUnavailable: .init("已找到原题，未能核实选中的答案。", "Found the original question, but could not verify the answer.")
            case .sendUnavailable: .init("原题的发送按钮暂不可用，答案已保留。", "The original Send button is unavailable. Your answer is saved.")
            case .differentDraft: .init("原题已有不同草稿，请在 Codex 核对。", "The original question has a different draft. Check it in Codex.")
            }
        }
    }

    static func conversationURL(for thread: UUID) -> URL {
        URL(string: "codex://threads/" + thread.uuidString.lowercased())!
    }

    private struct Node {
        let role: String
        let label: String
        let text: String
        let classes: Set<String>
        let children: [AXUIElement]
        let url: URL?

        init?(_ element: AXUIElement) {
            let keys = ["AXRole", "AXTitle", "AXDescription", "AXValue", "AXDOMClassList", "AXChildren", "AXURL"] as CFArray
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, keys, [], &values) == .success,
                  let row = values as? [Any], row.count == 7, let role = row[0] as? String else { return nil }
            self.role = role
            let title = row[1] as? String ?? ""
            label = title.isEmpty ? row[2] as? String ?? "" : title
            text = row[3] as? String ?? ""
            classes = Set(row[4] as? [String] ?? [])
            children = row[5] as? [AXUIElement] ?? []
            url = row[6] as? URL
        }
    }

    static func thread(named title: String, home: URL) -> UUID? {
        guard !title.isEmpty else { return nil }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(home.appendingPathComponent("state_5.sqlite").path, &db,
                              SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return nil }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT id FROM threads WHERE coalesce(nullif(trim(name), ''), title) = ? LIMIT 2"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        return title.withCString { name in
            guard sqlite3_bind_text(stmt, 1, name, -1, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW,
                  let bytes = sqlite3_column_text(stmt, 0), let id = UUID(uuidString: String(cString: bytes)),
                  sqlite3_step(stmt) == SQLITE_DONE else { return nil }
            return id
        }
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }

    static func matchesPrompt(_ source: String, fragments: [String]) -> Bool {
        guard !source.isEmpty, !fragments.isEmpty else { return false }
        if fragments == [source] { return true }
        func words(_ text: String) -> [Substring] { text.split(whereSeparator: { $0.isWhitespace }) }
        let rendered = words(fragments.joined(separator: " "))
        guard !rendered.isEmpty else { return false }
        if words(source) == rendered { return true }
        guard let attributed = try? AttributedString(markdown: source) else { return false }
        let markdown = attributed.runs.map { String(attributed[$0.range].characters) }.joined(separator: " ")
        return words(markdown) == rendered
    }

    private static func readForm(_ form: AXUIElement, window: AXUIElement, targets: [Target], deadline: TimeInterval) -> Card? {
        var nodes = [form], titles = [String](), options = [Option]()
        var editors = [AXUIElement](), buttons = [AXUIElement](), hasSkip = false, count = 0
        while let element = nodes.popLast() {
            count += 1
            guard count <= 1024, ProcessInfo.processInfo.systemUptime < deadline, let node = Node(element) else { return nil }
            switch node.role {
            case "AXStaticText": titles.append(node.text.isEmpty ? node.label : node.text)
            case "AXRadioButton":
                options.append(Option(label: node.label, button: element))
            case "AXTextArea":
                guard node.classes.contains("ProseMirror") else { return nil }
                editors.append(element)
            case "AXButton":
                if ["Send", "Submit", "发送", "提交", "傳送", "送出", "發送"].contains(node.label) { buttons.append(element) }
                if ["Skip", "跳过", "略過", "跳過"].contains(node.label) { hasSkip = true }
            case "AXWebArea", "AXCheckBox", "AXSecureTextField": return nil
            default: nodes.append(contentsOf: node.children.reversed())
            }
        }
        guard let header = titles.first, ["Question", "问题", "問題"].contains(header) else { return nil }
        let fragments = Array(titles.dropFirst())
        let labels = options.map(\.label)
        let matches = targets.filter { $0.options == labels && matchesPrompt($0.question, fragments: fragments) }
        guard matches.count == 1, let target = matches.first,
              hasSkip,
              editors.count == 1, buttons.count == 1 else { return nil }
        return Card(target: target, window: window, form: form, editor: editors[0], send: buttons[0], options: options)
    }

    static func scan(_ targets: [Target], home: URL) -> [Card] {
        guard !targets.isEmpty, AXIsProcessTrusted() else { return [] }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
        guard apps.count == 1, let app = apps.first else { return [] }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.2)
        guard app.isActive, let focused = attribute(root, "AXFocusedWindow"),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return [] }
        let window = focused as! AXUIElement
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        var cards = [Card]()
        guard let title = attribute(window, "AXTitle") as? String, let thread = thread(named: title, home: home) else { return [] }
        let candidates = targets.filter { $0.thread == thread }
        guard !candidates.isEmpty else { return [] }
        // A hit test initializes Chromium's lazy accessibility tree without moving the pointer or focusing the window.
        if let pos = attribute(window, "AXPosition"), CFGetTypeID(pos) == AXValueGetTypeID() {
            var point = CGPoint.zero, hit: AXUIElement?
            if AXValueGetValue(pos as! AXValue, .cgPoint, &point) {
                _ = AXUIElementCopyElementAtPosition(root, Float(point.x + 32), Float(point.y + 80), &hit)
            }
        }
        var pending = [(window, false, false)]
        while let (element, inWeb, inFooter) = pending.popLast() {
            guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline else { return [] }
            guard let node = Node(element) else { continue }
            var web = inWeb
            if node.role == "AXWebArea" {
                guard !inWeb, node.url?.scheme == "app", node.url?.host == "-", node.label == title else { continue }
                web = true
            }
            let footer = inFooter || (web && node.classes.contains(where: { $0.hasPrefix("footer-") }))
            if footer && node.classes.isSuperset(of: ["flex-col", "overflow-hidden", "text-default", "focus:outline-none"]) {
                if let card = readForm(element, window: window, targets: candidates, deadline: deadline) { cards.append(card) }
                continue
            }
            if node.classes.contains(where: { $0.hasPrefix("transcriptContent-") }) || ["AXStaticText", "AXTextArea", "AXLink", "AXButton", "AXRadioButton", "AXImage"].contains(node.role) { continue }
            pending.append(contentsOf: node.children.reversed().map { ($0, web, footer) })
        }
        guard app.isActive, let current = attribute(root, "AXFocusedWindow"), CFEqual(current, window) else { return [] }
        return cards.filter { card in cards.filter { $0.target == card.target }.count == 1 }
    }

    private static func bounds(of element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, "AXPosition"), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(element, "AXSize"), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              origin.x.isFinite, origin.y.isFinite, extent.width.isFinite, extent.height.isFinite,
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    private static func windowNumber(for frame: CGRect, pid: pid_t) -> Int? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let matches = (windows as? [[String: Any]] ?? []).compactMap { info -> Int? in
            guard info[kCGWindowOwnerPID as String] as? Int == Int(pid),
                  info[kCGWindowLayer as String] as? Int == 0,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dict),
                  abs(rect.minX - frame.minX) <= 1, abs(rect.minY - frame.minY) <= 1,
                  abs(rect.width - frame.width) <= 1, abs(rect.height - frame.height) <= 1 else { return nil }
            return info[kCGWindowNumber as String] as? Int
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func hits(_ button: AXUIElement, at point: CGPoint) -> Bool {
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element) == .success else { return false }
        for _ in 0..<8 {
            guard let node = element else { return false }
            if CFEqual(node, button) { return true }
            guard let parent = attribute(node, "AXParent"), CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            element = (parent as! AXUIElement)
        }
        return false
    }

    /// Chromium may complete a positional AX query asynchronously. The first reply
    /// can be the web container while a later query at the same point finds its button.
    @MainActor static func waitForSendButton(hitTest: () throws -> Bool) async throws {
        var previousHit = false
        for attempt in 0..<6 {
            try Task.checkCancellation()
            let hit = try hitTest()
            if previousHit && hit { return }
            previousHit = hit
            if attempt < 5 { try await Task.sleep(nanoseconds: 80_000_000) }
        }
        log.notice("Send withheld: original button hit-test did not settle")
        throw PreparationError.sendUnavailable
    }

    @MainActor static func sendClickEvents(at point: CGPoint, window: CGRect, number: Int) -> (CGEvent, CGEvent)? {
        guard number > 0, window.contains(point), let primary = NSScreen.screens.first else { return nil }
        // Window-targeted NSEvents for another process encode offsets from its top left.
        // Replacing CGEvent.location with a screen point loses the receiver's local position.
        let encoded = CGPoint(x: point.x - window.minX, y: primary.frame.height - (point.y - window.minY))
        let time = ProcessInfo.processInfo.systemUptime
        func event(_ type: NSEvent.EventType) -> CGEvent? {
            guard let event = NSEvent.mouseEvent(with: type, location: encoded, modifierFlags: [],
                timestamp: time, windowNumber: number, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0)?.cgEvent?.copy() else { return nil }
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(number))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(number))
            return event
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return nil }
        return (down, up)
    }

    @MainActor private static func foregroundPID(for card: Card) -> pid_t? {
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == "com.openai.codex",
              let focused = attribute(AXUIElementCreateApplication(front.processIdentifier), "AXFocusedWindow"),
              CFEqual(focused, card.window) else { return nil }
        return front.processIdentifier
    }

    @MainActor static func sendVisibleAnswer(_ expected: Card, answer: String, home: URL, stillPending: () -> Bool) async throws {
        guard stillPending(), !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              answer.utf8.count <= 64_000 else { throw PreparationError.cardUnavailable }
        let found = await Task.detached(priority: .userInitiated) { scan([expected.target], home: home) }.value
        guard stillPending(), let card = found.first, card == expected else { throw PreparationError.cardUnavailable }
        let state = try card.draftState(for: answer)
        guard state != .unreadable else { throw PreparationError.draftUnavailable }
        guard foregroundPID(for: card) != nil, stillPending() else { throw PreparationError.cardUnavailable }
        if state == .empty {
            guard AXUIElementSetAttributeValue(card.editor, kAXValueAttribute as CFString, answer as CFString) == .success
            else { throw PreparationError.draftUnavailable }
        }
        for attempt in 0..<6 {
            guard stillPending(), foregroundPID(for: card) != nil else { throw PreparationError.cardUnavailable }
            let draft = try card.draftState(for: answer)
            if (draft == .matchingText || draft == .matchingOption), attribute(card.send, "AXEnabled") as? Bool == true {
                let refreshed = await Task.detached(priority: .userInitiated) { scan([card.target], home: home) }.value
                guard stillPending(), refreshed == [card], let pid = foregroundPID(for: card) else { throw PreparationError.cardUnavailable }
                guard CGPreflightPostEventAccess(), let frame = bounds(of: card.window), let button = bounds(of: card.send),
                      let number = windowNumber(for: frame, pid: pid) else {
                    log.notice("Send withheld: foreground window geometry or event access unavailable")
                    throw PreparationError.sendUnavailable
                }
                let point = CGPoint(x: button.midX, y: button.midY)
                try await waitForSendButton {
                    guard stillPending(), foregroundPID(for: card) == pid else { throw PreparationError.cardUnavailable }
                    guard bounds(of: card.window) == frame, bounds(of: card.send) == button,
                          attribute(card.send, "AXEnabled") as? Bool == true else { throw PreparationError.sendUnavailable }
                    return hits(card.send, at: point)
                }
                guard let title = attribute(card.window, "AXTitle") as? String, thread(named: title, home: home) == card.target.thread,
                      let (down, up) = sendClickEvents(at: point, window: frame, number: number) else { throw PreparationError.cardUnavailable }
                let finalDraft = try card.draftState(for: answer)
                guard finalDraft == .matchingText || finalDraft == .matchingOption else { throw PreparationError.draftUnavailable }
                guard stillPending(), foregroundPID(for: card) == pid else { throw PreparationError.cardUnavailable }
                down.postToPid(pid)
                up.postToPid(pid)
                log.notice("Clicked Send on the verified foreground Codex question; awaiting receipt")
                return
            }
            if attempt < 5 { try await Task.sleep(nanoseconds: 80_000_000) }
        }
        log.notice("Send withheld: original draft and enabled button did not become ready together")
        throw PreparationError.sendUnavailable
    }

    private static func editorDraft(_ node: Node) -> String? {
        guard node.role == "AXTextArea" else { return nil }
        // Chromium exposes the placeholder decoration as a line in an empty ProseMirror.
        if node.text == node.label + "\n" || node.text == "\n" { return "" }
        return node.text.hasSuffix("\n") ? String(node.text.dropLast()) : node.text
    }
}
