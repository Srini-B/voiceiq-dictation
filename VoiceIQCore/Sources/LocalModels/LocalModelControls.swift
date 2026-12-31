import SwiftUI
/// One model's row: its name, size, and download,
/// cancel or delete action.
@MainActor
struct LocalModelRow: View {
    @ObservedObject var store: LocalModelStore
    /// Shown even before download; off, a row stays only while there is
    /// something on disk or in transit to cancel or delete, or a failed
    /// download to retry.
    let offered: Bool
    @State private var confirmingDelete = false

    #if os(iOS)
    private static let minTarget: CGFloat = 44
    #else
    private static let minTarget: CGFloat = 24
    #endif

    private var name: String { store.displayName }

    var body: some View {
        if isVisible {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(name)
                    Spacer(minLength: 8)
                    trailing
                }
                if case .downloading(let progress) = store.state {
                    ProgressView(value: progress)
                        .accessibilityLabel("Downloading \(name)")
                }
                if case .failed(let message) = store.state {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(VQ.Colors.muted)
                        .lineLimit(2)
                }
            }
        }
    }

    private var isVisible: Bool { Self.isVisible(store.state, offered: offered) }

    static func isVisible(_ state: LocalModelState, offered: Bool) -> Bool {
        switch state {
        case .unsupported: return false
        case .notDownloaded: return offered
        case .downloading, .ready, .deleting, .failed: return true
        }
    }

    @ViewBuilder private var trailing: some View {
        switch store.state {
        case .unsupported:
            EmptyView()
        case .notDownloaded:
            Button("Download (\(size))") { store.download() }
                .buttonStyle(.borderless)
                .tint(VQ.Colors.accent)
                .frame(minHeight: Self.minTarget)
                .contentShape(Rectangle())
                .accessibilityLabel("Download \(name), \(size)")
        case .downloading(let progress):
            HStack(spacing: 6) {
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .foregroundStyle(VQ.Colors.muted)
                    .monospacedDigit()
                    .accessibilityHidden(true)
                iconButton("xmark.circle.fill", label: "Cancel downloading \(name)") {
                    store.cancelDownload()
                }
            }
        case .ready:
            Text(size)
                .foregroundStyle(VQ.Colors.muted)
                .monospacedDigit()
                .accessibilityLabel("\(size) on disk")
            iconButton("trash", label: "Delete \(name)") { confirmingDelete = true }
                .confirmationDialog("Delete \(name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                    Button("Delete", role: .destructive) {
                        Task { await store.deleteModel() }
                    }
                }
        case .deleting:
            ProgressView()
                .controlSize(.small)
                .frame(minWidth: Self.minTarget, minHeight: Self.minTarget)
                .accessibilityLabel("Deleting \(name)")
        case .failed:
            Button(store.deletionFailed ? "Retry deletion" : "Retry") {
                if store.deletionFailed {
                    Task { await store.deleteModel() }
                } else {
                    store.download()
                }
            }
            .buttonStyle(.borderless)
            .tint(VQ.Colors.accent)
            .frame(minHeight: Self.minTarget)
            .contentShape(Rectangle())
            .accessibilityLabel(store.deletionFailed ? "Retry deleting \(name)" : "Retry downloading \(name)")
        }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(VQ.Colors.muted)
                .frame(minWidth: Self.minTarget, minHeight: Self.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var size: String {
        ByteCountFormatter.string(fromByteCount: store.downloadBytes, countStyle: .file)
    }
}
