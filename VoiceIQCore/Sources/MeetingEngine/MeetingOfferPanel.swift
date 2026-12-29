#if os(macOS)
import AppKit
import SwiftUI

/// A companion to a temporary banner. Never become the dictation target,
/// including when a button is clicked while another app has focus.
@MainActor
final class MeetingOfferPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private(set) var occurrence: String?

    func hideOffer() {
        guard occurrence != nil else { return }
        orderOut(nil)
        occurrence = nil
        contentView = nil
    }

    func show(_ alert: MeetingAlert, choose: @escaping (MeetingAlert.Action?) -> Void) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { hideOffer(); return }
        guard occurrence != alert.id else { return }
        occurrence = alert.id
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        sharingType = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        let join = alert.meeting.join?.app
        let action = MeetingAlert.Action(linked: join != nil)
        let view = NSHostingView(rootView: VStack(alignment: .leading, spacing: VQ.Spacing.s) {
            HStack(spacing: VQ.Spacing.xs) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon).resizable().frame(width: 28, height: 28)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("VoiceiQ").font(.caption).foregroundStyle(VQ.Colors.muted)
                    Text(join.map { "\($0) meeting" } ?? "Calendar meeting").font(.headline)
                }
                Spacer()
                Text(alert.meeting.start, style: .time).foregroundStyle(VQ.Colors.ink2)
            }.foregroundStyle(VQ.Colors.ink)
            HStack {
                Button("Dismiss") { choose(nil) }
                Spacer()
                Button(action.title) { choose(action) }
                    .buttonStyle(.borderedProminent).tint(VQ.Colors.accent)
            }.controlSize(.large)
        }
        .padding(14).frame(width: 310)
        .background(RoundedRectangle(cornerRadius: VQ.Radius.card).fill(VQ.Colors.surface))
        .overlay(RoundedRectangle(cornerRadius: VQ.Radius.card).strokeBorder(VQ.Colors.hairline)))
        let size = view.fittingSize
        let frame = screen.visibleFrame
        setFrame(NSRect(x: frame.maxX - size.width - 16, y: frame.maxY - size.height - 16,
                        width: size.width, height: size.height), display: false)
        contentView = view
        orderFrontRegardless()
    }
}
#endif
