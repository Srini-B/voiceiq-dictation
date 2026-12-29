#if os(macOS)
import AppKit
import SwiftUI

/// Start and end prompts share a window. Never become the dictation target.
@MainActor
public final class MeetingOfferPanel: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
    private(set) var occurrence: String?

    public func hideOffer(id: String) {
        guard occurrence == id else { return }
        orderOut(nil)
        occurrence = nil
        contentView = nil
    }

    public func show(id: String, title: String, message: Text, primary: String, secondary: String,
                     onPrimary: @escaping () -> Void, onSecondary: @escaping () -> Void) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            if let occurrence { hideOffer(id: occurrence) }
            return
        }
        let updating = occurrence == id
        occurrence = id
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        sharingType = .none
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        let view = NSHostingView(rootView: VStack(alignment: .leading, spacing: VQ.Spacing.s) {
            HStack(alignment: .top, spacing: VQ.Spacing.xs) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon).resizable().frame(width: 32, height: 32).accessibilityLabel("VoiceiQ")
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(.headline).foregroundStyle(VQ.Colors.ink)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true).help(title)
                    message.foregroundStyle(VQ.Colors.ink2).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button(secondary, action: onSecondary)
                Spacer()
                Button(primary, action: onPrimary)
                    .buttonStyle(.borderedProminent).tint(VQ.Colors.accent)
            }.controlSize(.large)
        }
        .padding(14).frame(width: 340)
        .background(RoundedRectangle(cornerRadius: VQ.Radius.card).fill(VQ.Colors.surface))
        .overlay(RoundedRectangle(cornerRadius: VQ.Radius.card).strokeBorder(VQ.Colors.hairline)))
        let size = view.fittingSize
        let corner = updating ? NSPoint(x: frame.maxX, y: frame.maxY)
            : NSPoint(x: screen.visibleFrame.maxX - 16, y: screen.visibleFrame.maxY - 16)
        setFrame(NSRect(x: corner.x - size.width, y: corner.y - size.height,
                        width: size.width, height: size.height), display: false)
        contentView = view
        if updating {
            display()
            invalidateShadow()
        } else {
            orderFrontRegardless()
        }
    }
}
#endif
