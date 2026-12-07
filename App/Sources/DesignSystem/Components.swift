import SwiftUI
import VoiceIQCore

/// The one main action on a page (Copy, Share): an ink capsule.
/// docs/design/redesign-2026-11.md › Components.
struct InkPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(GTFont.flex(12.5, weight: 600))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(VQ.Colors.canvas)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule().fill(VQ.Colors.ink))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
            .contentShape(Capsule())
    }
}

/// A muted caption with a hairline under it, over a plain section.
struct SectionCaption: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.xs) {
            Text(text)
                .font(GTFont.flex(VQ.TypeScale.caption.size, weight: VQ.TypeScale.caption.weight))
                .foregroundStyle(VQ.Colors.muted)
            Rectangle().fill(VQ.Colors.hairline).frame(height: 1)
        }
    }
}

/// A selectable list row's highlight, passed to `.listRowBackground`: brand
/// blue while the list has focus in the key window, the soft fill otherwise,
/// so an unfocused selection is not the system grey. The opaque backing hides
/// the system highlight at the rounded corners; it matches the data panes'
/// canvas.
struct ListSelectionBackground: View {
    let selected: Bool
    let focused: Bool
    @Environment(\.controlActiveState) private var windowState

    /// The light accent in both modes: macOS draws the selected row's text
    /// white, and white on the dark-mode accent read at 2.3:1.
    private static let emphasized = VQ.Colors.dynamic(light: 0x2252BC, dark: 0x2252BC)

    var body: some View {
        if selected {
            ZStack {
                VQ.Colors.canvas
                RoundedRectangle(cornerRadius: VQ.Radius.control, style: .continuous)
                    .fill(focused && windowState == .key ? Self.emphasized : VQ.Colors.fill)
            }
        } else {
            Color.clear
        }
    }
}

/// An icon action in a page header: a 30 point canvas circle with a hairline ring.
struct CircleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 13, weight: .regular))
            .foregroundStyle(VQ.Colors.ink2)
            .frame(width: 30, height: 30)
            .background(Circle().fill(VQ.Colors.canvas))
            .overlay(Circle().strokeBorder(VQ.Colors.hairline, lineWidth: 1))
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
            .contentShape(Circle())
    }
}

/// Tells VoiceOver "Copied" at high priority, so the focus change of a
/// closing menu doesn't cut it off.
@MainActor func announceCopied() {
    var text = AttributedString("Copied")
    text.accessibilitySpeechAnnouncementPriority = .high
    AccessibilityNotification.Announcement(text).post()
}

/// A list row's ⋯ button, holding every action on the row. It is always
/// visible, so no action is hidden behind right-click or hover; the row's
/// context menu shows the same items (`.rowActions`).
struct RowMoreMenu<Items: View>: View {
    /// Briefly a checkmark after an item ran, as iOS's Copy turns into one.
    var done = false
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: {
            Image(systemName: done ? "checkmark" : "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                // Secondary, not muted: it reads on the blue selection too (4.2:1).
                .foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace))
                .animation(.default, value: done)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        // A plain button menu, so the whole 22 point label is the target; a
        // borderless menu shrinks it to the glyph.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
    }
}

private struct SearchCapsule: ViewModifier {
    let focused: Bool
    @Environment(\.controlActiveState) private var windowState

    func body(content: Content) -> some View {
        // Like the system ring, only in the key window.
        let ring = focused && windowState == .key
        content
            .padding(.horizontal, VoiceIQUI.Spacing.s)
            .frame(height: 32)
            .background(Capsule().fill(VQ.Colors.fill))
            .overlay(
                Capsule().strokeBorder(VQ.Colors.accent, lineWidth: 2)
                    .opacity(ring ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: ring)
                    .allowsHitTesting(false)
            )
    }
}

extension View {
    /// The data panes' search field shape. A plain TextField in a custom
    /// capsule gets no system focus ring, so focus draws a 2 pt accent ring
    /// (the `accent` token, not the darker dark AccentColor asset).
    func searchCapsule(focused: Bool) -> some View {
        modifier(SearchCapsule(focused: focused))
    }

    /// A ⋯ button at the row's trailing edge and the same items on right-click.
    /// `done` shows a checkmark in the ⋯ button's place.
    func rowActions<Items: View>(done: Bool = false, @ViewBuilder _ items: @escaping () -> Items) -> some View {
        HStack(spacing: VoiceIQUI.Spacing.xs) {
            self.frame(maxWidth: .infinity, alignment: .leading)
            RowMoreMenu(done: done, items: items)
        }
        .contentShape(Rectangle())
        .contextMenu(menuItems: items)
    }
}

/// A two-to-four way switch: a fill capsule track with the chosen option on
/// a canvas capsule. Replaces the system segmented picker.
struct SegmentSwitch<Value: Hashable>: View {
    /// What VoiceOver calls the switch, as a picker's title.
    let label: String
    @Binding var selection: Value
    let options: [(label: String, value: Value)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                segment(options[index].label, value: options[index].value)
            }
        }
        .padding(2)
        .background(Capsule().fill(VQ.Colors.fill))
        .fixedSize()
        // One control for VoiceOver, named like the picker it replaces.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func segment(_ label: String, value: Value) -> some View {
        let selected = value == selection
        return Button { selection = value } label: {
            Text(label)
                .font(GTFont.flex(VQ.TypeScale.meta.size, weight: 500))
                .foregroundStyle(selected ? VQ.Colors.ink : VQ.Colors.ink2)
                .padding(.horizontal, VoiceIQUI.Spacing.s)
                .frame(height: 24)
                .background {
                    if selected {
                        Capsule().fill(VQ.Colors.canvas)
                            .overlay(Capsule().strokeBorder(VQ.Colors.hairline, lineWidth: 1))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A page's title in the display style with a muted one-line subtitle, at the
/// top of a pane.
struct PageHeader: View {
    let title: String
    let subtitle: String

    @Environment(\.colorScheme) private var scheme
    private var grad: CGFloat { scheme == .dark ? 25 : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.xxs) {
            Text(title)
                .font(VoiceIQUI.TypeScale.display(grad: grad))
                .foregroundStyle(VQ.Colors.ink)
            Text(subtitle)
                .font(VoiceIQUI.TypeScale.body(grad: grad))
                .foregroundStyle(VQ.Colors.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, VQ.Spacing.page)
        .padding(.top, VoiceIQUI.Spacing.l)
        .padding(.bottom, VoiceIQUI.Spacing.s)
    }
}
