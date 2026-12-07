#if os(macOS)
import ApplicationServices
import Foundation

/// The text a call app shows in its windows, read through the Accessibility
/// API: name tags on video tiles, the participants list, the user's own
/// "(me)" row. Exact spellings, and it works when the window is covered,
/// where a snapshot only sees what is on top.
struct CallWindow {
    var frame: CGRect
    var title: String
}

enum CallWindowText {
    /// Each read is a synchronous call into the call app, so the walk is
    /// bounded: a call app stalls while it answers.
    static let elementBudget = 2_500
    static let maxDepth = 40
    static let timeBudget: TimeInterval = 0.8

    /// Labels of controls and menus are UI, not people.
    private static let skippedRoles: Set<String> = [
        "AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXMenuBar", "AXMenu",
        "AXMenuItem", "AXToolbar", "AXTextField", "AXTextArea", "AXScrollBar", "AXSlider", "AXLink",
    ]
    /// MEASURED 2026-10-23, Zoom 7.2.2: a video tile is an `AXTabGroup`
    /// described "Cyron Test, Computer audio unmuted"; the participants list
    /// holds `AXStaticText` "Cyron Test (me)" for the user's own row.
    private static let textRoles: Set<String> = ["AXStaticText", "AXImage", "AXGroup", "AXCell", "AXRow", "AXHeading", "AXTabGroup"]

    /// `browser`: only the window whose tab is the meeting is read. Every
    /// window was read before; on 2026-11-23 a GitHub tab's names reached a
    /// Meet call's notes.
    /// `chats`: a chat site's page may be the call (`ScreenNameSampler.chats`).
    static func lines(pid: pid_t, browser: Bool = false, chats: Bool = true) -> [String] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard var windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        if browser {
            let meetings = windows.map { ($0, Shown($0)) }.filter { $0.1.isMeeting }
            // A joined room wins over the browser's other call-site pages, and
            // those over chat sites (Codex and Fable on #146).
            let rooms = meetings.filter { $0.1.isJoinedRoom }, calls = meetings.filter { !$0.1.isChat }
            windows = (!rooms.isEmpty ? rooms : !calls.isEmpty || !chats ? calls : meetings).map { $0.0 }
        }
        let deadline = Date().addingTimeInterval(timeBudget)
        var budget = elementBudget
        var out: [String] = [], seen = Set<String>()
        var stack = windows.map { ($0, 0) }
        while let (element, depth) = stack.popLast(), budget > 0, Date() < deadline {
            budget -= 1
            let role = value(element, kAXRoleAttribute) as? String ?? ""
            for line in lines(of: element, role: role) where seen.insert(line).inserted { out.append(line) }
            guard !skippedRoles.contains(role), depth < maxDepth, let children = value(element, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            stack += children.reversed().map { ($0, depth + 1) }
        }
        return out
    }

    /// One element's lines: a text element's value, title and description;
    /// of the controls, only the participants button, which carries the
    /// call's head count ("People", badge "3").
    private static func lines(of element: AXUIElement, role: String) -> [String] {
        if skippedRoles.contains(role) {
            guard role == "AXButton", let line = buttonText(element), ScreenSpeakerNames.participantCount(in: [line]) != nil else { return [] }
            return [line]
        }
        guard textRoles.contains(role) else { return [] }
        return [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].compactMap { key in
            guard let line = (value(element, key) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !line.isEmpty, line.count <= 80 else { return nil }
            return line
        }
    }

    /// Frames, in global screen points, of the app's windows whose front tab
    /// is a call: `joined`, a joined call room (`CallApps.isCallRoom`);
    /// `pages`, any call site's page, which includes a Teams chat (Codex on
    /// #146); a chat site's (WhatsApp, Discord) only when the call is on a
    /// chat site or unknown, and no other call page is open: Accessibility
    /// lists only the Space in view, so a call full screen in its own Space
    /// leaves the chat beside the user (Fable on #146). A browser's window title is the page's own, so its
    /// address (AXDocument) says which. Frames, not titles, pick the
    /// ScreenCaptureKit window: MEASURED 2026-11-28, Chrome on vdo.ninja,
    /// Accessibility titles the window "Owner – Audio playing - Google
    /// Chrome" and ScreenCaptureKit "Owner".
    /// Each comes with its AX title, which breaks a tie between two windows
    /// with one frame (both zoomed on one display): ScreenCaptureKit's title
    /// is the start of it.
    static func callWindowFrames(pid: pid_t, chats allowChats: Bool = true) -> (joined: [CallWindow], pages: [CallWindow]) {
        guard AXIsProcessTrusted() else { return ([], []) }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var joined: [CallWindow] = [], calls: [CallWindow] = [], chats: [CallWindow] = []
        for window in value(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
            let shown = Shown(window)
            guard shown.isMeeting, let frame = frame(window) else { continue }
            let found = CallWindow(frame: frame, title: shown.title ?? "")
            if shown.isChat { chats.append(found) } else { calls.append(found) }
            if shown.isJoinedRoom { joined.append(found) }
        }
        return (joined, calls.isEmpty && allowChats ? chats : calls)
    }

    /// A Meet tile held for `looks`: the element showing the name, and every element in the tile.
    struct MeetTile {
        var tag: AXUIElement
        var elements: [AXUIElement]
    }

    /// Each element a tile read waits on at most this long; a busy Chrome
    /// otherwise holds a read for the default 6 s.
    static let tileTimeout: Float = 0.1
    /// One `looks` read stops after this long; the tiles left are not read.
    static let looksBudget: TimeInterval = 0.25

    /// A joined Google Meet room read in one walk: its text, as `lines`
    /// reads it, and its tiles by name, for `looks` to read again. The
    /// user's own tile ("Priya (You)") is left out of the tiles. One walk,
    /// not `lines` and then the tiles: each walks up to 0.8 s of Chrome
    /// (Neon on #239).
    struct MeetPage {
        var lines: [String]
        var tiles: [String: MeetTile]
    }

    /// Nil when no window shows a joined Meet room. Needs the page's tree
    /// open (`ScreenNameSampler`).
    static func meetPage(pid: pid_t) -> MeetPage? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let room = (value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).first(where: isMeetRoom) else { return nil }
        let deadline = Date().addingTimeInterval(timeBudget)
        var elements: [AXUIElement] = [], nodes: [SpeakingTiles.Node] = []
        var lines: [String] = [], seen = Set<String>(), page: Int?
        // A control's insides are walked for the tiles but give no lines, as in `lines`.
        var stack: [(AXUIElement, Int?, Int, Bool)] = [(room, nil, 0, false)]
        while let (element, parent, depth, control) = stack.popLast(), nodes.count < elementBudget, Date() < deadline {
            let role = value(element, kAXRoleAttribute) as? String ?? ""
            let own = control ? [] : Self.lines(of: element, role: role)
            for line in own where seen.insert(line).inserted { lines.append(line) }
            elements.append(element)
            nodes.append(SpeakingTiles.Node(parent: parent, text: textRoles.contains(role) ? own.first ?? "" : ""))
            let index = nodes.count - 1
            if page == nil, role == "AXWebArea" { page = index }
            guard depth < maxDepth, let children = value(element, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            let inside = control || skippedRoles.contains(role)
            stack += children.reversed().map { ($0, index, depth + 1, inside) }
        }
        // Tiles only inside the page, with the user's own tile as a boundary (Neon on 0.11.0),
        // including a self-view labelled only "You" (Neon, 0.11.0 and 0.12.0 reviews).
        guard let page else { return MeetPage(lines: lines, tiles: [:]) }
        let tiles = SpeakingTiles.tiles(nodes, root: page, isName: { text in
            guard !ScreenSpeakerNames.isUIText(text), ScreenSpeakerNames.owner(in: [text]).isEmpty else { return false }
            return !ScreenSpeakerNames.candidates(in: [text]).isEmpty || !ScreenSpeakerNames.singleNames(in: [text]).isEmpty
        }, isOwner: { !ScreenSpeakerNames.owner(in: [$0]).isEmpty || ["you", "me"].contains($0.lowercased()) })
        return MeetPage(lines: lines, tiles: tiles.mapValues { tile in
            let held = tile.members.map { elements[$0] }
            for element in held { AXUIElementSetMessagingTimeout(element, tileTimeout) }
            return MeetTile(tag: elements[tile.tag], elements: held)
        })
    }

    /// Each tile's look now: its elements' classes, in order. Nil when a tag
    /// no longer shows its name: Meet moved the tiles, and the held elements
    /// now belong to someone else. A tile not read whole by the deadline is
    /// left out, so a cut-short look never reads as a change (Codex on #239).
    static func looks(_ tiles: [String: MeetTile]) -> [String: String]? {
        let deadline = Date().addingTimeInterval(looksBudget)
        var out: [String: String] = [:]
        for (name, tile) in tiles {
            guard Date() < deadline else { break }
            guard text(tile.tag) == name else { return nil }
            var look: [String] = []
            for element in tile.elements {
                guard Date() < deadline else { return out }
                look.append(classes(element))
            }
            out[name] = look.joined(separator: "|")
        }
        return out
    }

    /// A tile tag's text now, as `meetPage` read it.
    private static func text(_ element: AXUIElement) -> String {
        let role = value(element, kAXRoleAttribute) as? String ?? ""
        return textRoles.contains(role) ? lines(of: element, role: role).first ?? "" : ""
    }

    private static func classes(_ element: AXUIElement) -> String {
        (value(element, "AXDOMClassList") as? [String])?.joined(separator: " ") ?? ""
    }

    /// A Meet room by its address: meet.google.com and a whole meeting code,
    /// at the start of the address, not in a query or a redirect.
    nonisolated(unsafe) private static let meetRoom = #/(?i)^https?://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}(?![a-z0-9-])/#

    static func isMeetRoom(address: String) -> Bool {
        address.contains(meetRoom)
    }

    private static func isMeetRoom(_ window: AXUIElement) -> Bool {
        address(window).map(isMeetRoom(address:)) ?? false
    }

    /// A window's page address. An installed web app's window has no
    /// AXDocument; its page's web area has the URL once the page's tree is
    /// open (MEASURED 2026-12-07 on Chrome 158). Only a window with no
    /// AXTitle of its own is searched for one: a native call app's window has
    /// a title and no web area, and the search would visit up to 300
    /// elements of it for nothing (CodeRabbit on #307).
    static func address(_ window: AXUIElement) -> String? {
        if let document = value(window, kAXDocumentAttribute) as? String, !document.isEmpty { return document }
        guard ((value(window, kAXTitleAttribute) as? String) ?? "").isEmpty else { return nil }
        return BrowserPages.webAreaURL(window)?.absoluteString
    }

    /// A window's title. An installed web app's window (Chromium's app shim)
    /// has no AXTitle. Its top group's title is the page's; failing that, the
    /// title bar's text
    /// ("Meet - abc-defg-hij 🔊", MEASURED 2026-12-07 on Chrome 158, five
    /// groups down), the first text outside the page.
    static func title(_ window: AXUIElement) -> String? {
        if let title = value(window, kAXTitleAttribute) as? String, !title.isEmpty { return title }
        // Chrome's top group has the page's title ("Meet - abc-defg-hij – Audio
        // playing") where the title bar shows the app's name ("Google Meet").
        for child in value(window, kAXChildrenAttribute) as? [AXUIElement] ?? []
        where value(child, kAXRoleAttribute) as? String == "AXGroup" {
            if let title = value(child, kAXTitleAttribute) as? String, !title.isEmpty { return title }
        }
        var queue = [(window, 0)], visited = 0
        while !queue.isEmpty, visited < 300 {
            let (element, depth) = queue.removeFirst(); visited += 1
            let role = value(element, kAXRoleAttribute) as? String
            if role == "AXStaticText", let text = value(element, kAXValueAttribute) as? String, !text.isEmpty { return text }
            guard role != "AXWebArea", depth < 8, let children = value(element, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            queue += children.prefix(24).map { ($0, depth + 1) }
        }
        return nil
    }

    private static func frame(_ window: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero, size = CGSize.zero
        guard let position = value(window, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let extent = value(window, kAXSizeAttribute), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// A button's label with the text inside it, such as "People 3".
    private static func buttonText(_ element: AXUIElement) -> String? {
        var parts: [String] = []
        for key in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let text = value(element, key) as? String, !text.isEmpty, !parts.contains(text) { parts.append(text) }
        }
        for child in (value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(4) {
            if let text = value(child, kAXValueAttribute) as? String ?? value(child, kAXTitleAttribute) as? String, !text.isEmpty,
               !parts.contains(text) {
                parts.append(text)
            }
        }
        let line = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty || line.count > 80 ? nil : line
    }

    /// A window's title and address, each read once (CodeRabbit on #307).
    private struct Shown {
        var title: String?
        var address: String?
        init(_ window: AXUIElement) { title = CallWindowText.title(window); address = CallWindowText.address(window) }

        /// The front tab is a joined call room, by its address, or by its
        /// title only when it has none (`CallApps.isCallRoom`).
        var isJoinedRoom: Bool {
            if let address { return CallApps.isCallRoom(addresses: [address]) }
            return title.map { CallApps.isCallRoom(titles: [$0]) } ?? false
        }

        /// The front tab is a call page, by its title or address.
        var isMeeting: Bool {
            let strings = [title, address].compactMap { $0 }
            return CallApps.meetingPages.contains { page in strings.contains { CallApps.shows($0, page: page) } }
        }

        var isChat: Bool {
            let strings = [title, address].compactMap { $0 }
            return CallApps.chatPages.contains { page in strings.contains { $0.localizedCaseInsensitiveContains(page) } }
        }
    }

    private static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &result) == .success ? result : nil
    }
}
#endif
