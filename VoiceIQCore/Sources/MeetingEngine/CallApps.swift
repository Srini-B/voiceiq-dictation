#if os(macOS)
import Foundation

/// What `CallDetector` treats as a call.
enum CallApps {
    /// Apps whose microphone use can be a call. No other app counts:
    /// recorders, dictation, and remote desktop clients capture and play too.
    static let known: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams2": "Microsoft Teams", "com.microsoft.teams": "Microsoft Teams",
        "com.apple.FaceTime": "FaceTime", "com.apple.mobilephone": "Phone",
        "net.whatsapp.WhatsApp": "WhatsApp", "desktop.WhatsApp": "WhatsApp",
        "com.tinyspeck.slackmacgap": "Slack",
        "com.hnc.Discord": "Discord", "com.hnc.DiscordPTB": "Discord", "com.hnc.DiscordCanary": "Discord",
        "com.cisco.webexmeetingsapp": "Webex", "Cisco-Systems.Spark": "Webex", "com.webex.meetingmanager": "Webex",
        "com.skype.skype": "Skype", "com.apple.MobileSMS": "Messages",
        "ru.keepcoder.Telegram": "Telegram", "org.telegram.desktop": "Telegram",
        "org.whispersystems.signal-desktop": "Signal", "com.viber.osx": "Viber", "jp.naver.line.mac": "LINE",
        "com.tencent.xinWeChat": "WeChat", "com.facebook.archon": "Messenger",
        "com.amazon.Amazon-Chime": "Amazon Chime", "com.logmein.GoToMeeting": "GoTo Meeting", "com.logmein.goto": "GoTo",
        "com.ringcentral.glip": "RingCentral", "com.tencent.meeting": "Tencent Meeting", "com.alibaba.DingTalkMac": "DingTalk",
        "co.teamport.around": "Around", "app.tuple.app": "Tuple", "im.riot.app": "Element",
        "com.larksuite.larkApp": "Lark", "com.larksuite.macos.lark": "Lark", "com.electron.lark": "Feishu",
        "com.pop.pop.app": "Pop", "com.electron.zohomeeting": "Zoho Meeting", "org.jitsi.jitsi-meet": "Jitsi Meet",
        "com.gather.Gather": "Gather", "com.electron.8x8---virtual-office": "8x8 Work", "com.electron.dialpad": "Dialpad",
        "com.vonage.vbc": "Vonage Business", "com.wearezeta.zclient.mac": "Wire",
        "threema-consumer-web": "Threema", "threema-work-web": "Threema Work", "com.kakao.KakaoTalkMac": "KakaoTalk",
        "com.vng.zalo": "Zalo", "Mattermost.Desktop": "Mattermost", "com.securax.zoiper5": "Zoiper",
        "com.CounterPath_Corporation.Bria": "Bria",
        // From Hex bac83123e (MIT, anomalyco/hex).
        "com.tencent.tencentmeeting": "VooV Meeting", "com.tencent.WeWorkMac": "WeCom", "io.aircall.workspace": "Aircall",
        "ca.illusive.openphone": "Quo", "com.nextcloud.talk.mac": "Nextcloud Talk", "inc.wonder.roam": "Roam",
    ]

    /// Known apps that also record voice notes: their mic use is a call only
    /// while they also play sound.
    static let voiceNoteApps: Set<String> = [
        "com.tinyspeck.slackmacgap",
        "net.whatsapp.WhatsApp", "desktop.WhatsApp", "com.apple.MobileSMS", "ru.keepcoder.Telegram",
        "org.telegram.desktop", "org.whispersystems.signal-desktop", "com.viber.osx", "jp.naver.line.mac",
        "com.tencent.xinWeChat", "com.facebook.archon",
        "com.larksuite.larkApp", "com.larksuite.macos.lark", "com.electron.lark", "com.wearezeta.zclient.mac",
        "threema-consumer-web", "threema-work-web", "com.kakao.KakaoTalkMac", "com.vng.zalo", "Mattermost.Desktop",
        "com.tencent.WeWorkMac", "com.nextcloud.talk.mac", "inc.wonder.roam",
    ]

    static func isCallOnMic(_ id: String, playing: Bool?) -> Bool {
        // Before macOS 14.2 there is no per-app audio state.
        known[id] != nil && (playing != false || !voiceNoteApps.contains(id))
    }

    /// System daemons that carry FaceTime audio and iPhone calls relayed to
    /// the Mac (Continuity). The call itself has no app process using the mic.
    static let callDaemons: Set<String> = ["avconferenced", "callservicesd"]
    static let callDaemonSource = CallSource.app(bundleID: "com.apple.FaceTime", name: "FaceTime or phone")
    /// Apps whose call audio the daemons above play, not the app itself.
    static let daemonCallApps: Set<String> = ["com.apple.FaceTime", "com.apple.mobilephone"]

    static let browsers: Set<String> = [
        "com.google.Chrome", "com.apple.Safari", "org.mozilla.firefox", "com.microsoft.edgemac",
        "company.thebrowser.Browser", "com.brave.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
        "company.thebrowser.dia", "ai.perplexity.comet", "com.kagi.kagimacOS", "com.apple.SafariTechnologyPreview",
        "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary",
        "at.studio.AsideBrowser", "net.imput.helium",
    ]

    /// Pages whose microphone use is a call on its own, matched against the
    /// page URL and window titles.
    static let meetingPages = [
        "meet.google.com/", "teams.microsoft.com", "teams.live.com", "zoom.us/j", "zoom.us/wc", "app.zoom.us/wc",
        "whereby.com/", "meet.jit.si/", "app.slack.com/huddle", "discord.com/channels", "webex.com",
        "web.whatsapp.com", "web.telegram.org", "messenger.com", "app.gather.town", "around.co",
        "v.ringcentral.com", "app.goto.com", "meet.goto.com", "app.chime.aws", "meeting.zoho", "riverside.fm",
        "streamyard.com", "talky.io", "vdo.ninja", "teams.cloud.microsoft", "pop.com/j/", "vc.larksuite.com",
        "vc.feishu.cn", "meetings.dialpad.com", "app.dialpad.com", "8x8.vc/", "meetings.vonage.com", "app.vonage.com",
        // Call hosts from Hex bac83123e (MIT, anomalyco/hex), only those
        // that host nothing but calls or a call path (Neon on #259).
        "app.cal.com/video/", "talk.brave.com", "meet.livekit.io/", "video.simplepractice.com", "call.element.io",
        "facetime.apple.com/join",
        // Meet titles a scheduled call with an en or em dash: "Meet – Design sync" (Hex detection.rs).
        "Meet - ", "Meet – ", "Meet — ", "| Microsoft Teams", "Zoom Meeting", "Huddle",
    ]
    /// Meet's title entries, which count only at the start of a title:
    /// "Google Meet – Help" and "Making Ends Meet – Wikipedia" are no call (Neon on #259).
    static let meetTitles: Set<String> = ["Meet - ", "Meet – ", "Meet — "]

    /// Whether `string`, a page address or window title, shows the `meetingPages` entry `page`.
    static func shows(_ string: String, page: String) -> Bool {
        meetTitles.contains(page) ? string.hasPrefix(page) : string.localizedCaseInsensitiveContains(page)
    }
    /// Call sites that are mostly chats: a page of theirs is the call only
    /// when the call was detected on a chat site, or not at all, and no other
    /// call page is open (Fable on #146).
    static let chatPages = ["web.whatsapp.com", "web.telegram.org", "messenger.com", "discord.com/channels"]

    /// The call detected is on a chat site: its host is the site's
    /// ("web.whatsapp.com") or a subdomain of it ("www.messenger.com"), not a
    /// host that only contains it ("notmessenger.com").
    static func isChat(host: String) -> Bool {
        let host = host.lowercased()
        return chatPages.contains { page in
            let site = String(page.prefix { $0 != "/" })
            return host == site || host.hasSuffix("." + site)
        }
    }
    /// Addresses of a joined call room, where sound alone is a call: an owner
    /// who joined muted holds no mic. Not a site's home or post-call page
    /// ("meet.google.com/" with no code, "meet.jit.si/static/…"), not Zoom's
    /// /j/ launcher for the app, and not chat sites (WhatsApp, Telegram,
    /// Messenger, Teams, Discord) that play voice messages and videos (Codex
    /// and Neon on #138).
    /// Anchored at the scheme and host, so a room link inside another page's
    /// address (a search for it) is not a room (Codex on #138).
    private nonisolated(unsafe) static let roomAddresses: [Regex<Substring>] = [
        #/(?i)^https?://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}/#,
        #/(?i)^https?://(?:[a-z0-9-]+\.)*zoom\.us/wc/(?:join/)?\d/#,
        #/(?i)^https?://app\.slack\.com/huddle/#,
        #/(?i)^https?://(?:www\.)?(?:whereby\.com|meet\.jit\.si|talky\.io|8x8\.vc)/[A-Za-z0-9_-]+(?:[?#]|$)/#,
        #/(?i)^https?://(?:www\.)?vdo\.ninja/[^#]*[?&](?:room|view|push)=/#,
    ]
    /// Titles of a joined room, read only when the browser gives no address:
    /// any video can be titled "Zoom Meeting".
    private nonisolated(unsafe) static let roomTitles: [Regex<Substring>] = [
        #/(?i)^Meet [-–—] [a-z]{3}-[a-z]{4}-[a-z]{3}(?![a-z0-9-])/#, #/^Zoom Meeting/#,
    ]

    static func isCallRoom(addresses: [String]) -> Bool {
        addresses.contains { address in roomAddresses.contains { address.contains($0) } }
    }

    static func isCallRoom(titles: [String]) -> Bool {
        titles.contains { title in roomTitles.contains { title.contains($0) } }
    }
    /// What the offer calls a meeting found only by its window title.
    static let meetingTitles = [
        "Meet - ": "Google Meet", "Meet – ": "Google Meet", "Meet — ": "Google Meet", "| Microsoft Teams": "Microsoft Teams", "Zoom Meeting": "Zoom", "Huddle": "Slack huddle",
    ]

    /// What the offer calls a meeting page: the host of the address that
    /// matched, else the name of a matched title, else the pattern itself.
    static func meetingName(match: String, in strings: [String]) -> String {
        // Titles come before addresses, and a title that names the site has no host.
        let address = strings.lazy.filter { shows($0, page: match) }.compactMap { URL(string: $0)?.host() }.first
        return address?.replacingOccurrences(of: "www.", with: "") ?? meetingTitles[match]
            ?? match.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Pages that capture the mic and play sound without being a call: voice
    /// assistants and remote desktops.
    static let notCallPages = ["chatgpt.com", "claude.ai", "gemini.google.com", "remotedesktop.google.com"]
}
#endif
