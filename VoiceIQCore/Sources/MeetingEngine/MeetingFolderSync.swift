import Foundation

/// Keeps the meeting folder list the same on the Mac and iPhone through the
/// iCloud key-value store the dictionary uses, as one value,
/// `meetingFolders.v1`. Always on, like meeting sync. Which meetings are in
/// a folder travels with each meeting through `MeetingSync`. The ids of
/// deleted imported meetings (`MeetingStore.deletedImports`) go the same way
/// as a second value, `deletedImports.v1`, so a meeting deleted on one device
/// is not imported again on another.
///
/// Every change merges this device's list with iCloud's
/// (`MeetingFoldersSnapshot.merge`) and writes the result to both sides, so
/// folders made, renamed or deleted on two devices all survive. Key-value
/// storage needs no CloudKit schema, which a new record type would.
@MainActor
public final class MeetingFolderSync {
    public static let shared = MeetingFolderSync()

    static let key = "meetingFolders.v1"
    /// The store holds 1 MB in total and the dictionary may use most of it.
    static let maxBytes = 64_000
    static let deletedImportsKey = "deletedImports.v1"
    /// 16 bytes an id: 4,000 deleted imports, within the 1 MB the store
    /// shares with the dictionary and the folder list.
    static let deletedImportsMaxBytes = 64_000

    private let store = MeetingStore()
    private(set) var started = false
    /// iCloud has delivered its values since launch.
    private var downloaded = false

    private init() {}

    public func start() {
        guard !started, !CloudSync.isDisabledForTests else { return }
        started = true
        let cloud = NSUbiquitousKeyValueStore.default
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud, queue: .main
        ) { note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            if keys?.contains(MeetingFolderSync.key) ?? true {
                Task { @MainActor in MeetingFolderSync.shared.reconcile(because: "iCloud change") }
            }
            // A download from iCloud, whatever it changed: from now on a
            // missing deletedImports.v1 is really missing, and ids deleted
            // before 0.8.1 can go up.
            let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            let downloaded = reason == NSUbiquitousKeyValueStoreServerChange || reason == NSUbiquitousKeyValueStoreInitialSyncChange
            if downloaded || keys?.contains(MeetingFolderSync.deletedImportsKey) ?? true {
                Task { @MainActor in
                    if downloaded { MeetingFolderSync.shared.downloaded = true }
                    MeetingFolderSync.shared.reconcileDeletedImports()
                }
            }
        }
        NotificationCenter.default.addObserver(forName: .gtMeetingFoldersDidChange, object: nil, queue: .main) { note in
            guard note.object as? String != "sync" else { return }
            Task { @MainActor in MeetingFolderSync.shared.reconcile(because: "local edit") }
        }
        NotificationCenter.default.addObserver(forName: .gtDeletedImportsDidChange, object: nil, queue: .main) { note in
            guard note.object as? String != "sync" else { return }
            Task { @MainActor in MeetingFolderSync.shared.reconcileDeletedImports(localEdit: true) }
        }
        cloud.synchronize()
        reconcile(because: "start")
        reconcileDeletedImports()
    }

    /// Call when the app comes to the front: iOS delivers no change
    /// notifications to a suspended app.
    public func refresh() {
        guard started else { return }
        NSUbiquitousKeyValueStore.default.synchronize()
        reconcile(because: "refresh")
        reconcileDeletedImports()
    }

    private func reconcile(because reason: String) {
        let local: MeetingFoldersSnapshot
        do {
            local = try store.readFoldersSnapshot()
        } catch {
            Log.meeting.error("meeting folder sync: folders.json cannot be read, left as it is: \(error)")
            return
        }
        let cloud = NSUbiquitousKeyValueStore.default
        let stored = cloud.data(forKey: Self.key)
        let remote = stored.flatMap { try? JSONDecoder().decode(MeetingFoldersSnapshot.self, from: $0) }
        // Written by a later build in a shape this one cannot read: left for it.
        guard stored == nil || remote != nil else {
            Log.meeting.error("meeting folder sync: the folders in iCloud cannot be read, left as they are")
            return
        }
        let merged = MeetingFoldersSnapshot.merge(local, remote ?? MeetingFoldersSnapshot())
        if merged != local {
            do {
                try store.saveFolders(merged, fromSync: true)
            } catch {
                Log.meeting.error("meeting folder sync: could not save: \(error)")
                return
            }
        }
        guard merged != remote else { return }
        guard let data = try? JSONEncoder().encode(merged), data.count <= Self.maxBytes else {
            Log.meeting.error("meeting folder sync: too large for iCloud key-value storage, kept on this device")
            return
        }
        cloud.set(data, forKey: Self.key)
        Log.meeting.info("meeting folder sync (\(reason, privacy: .public)): \(merged.folders.count) folders, \(merged.tombstones.count) deletions")
    }

    /// Both sides get every id either has: a deleted import is never undeleted.
    private func reconcileDeletedImports(localEdit: Bool = false) {
        let local = store.deletedImports
        let cloud = NSUbiquitousKeyValueStore.default
        let stored = cloud.data(forKey: Self.deletedImportsKey)
        let remote = stored.flatMap(Self.decodeIDs)
        guard stored == nil || remote != nil else {
            Log.meeting.error("deleted imports sync: the ids in iCloud cannot be read, left as they are")
            return
        }
        let merged = local.union(remote ?? [])
        if merged != local { store.saveDeletedImports(merged, fromSync: true) }
        guard merged != remote else { return }
        // Until the first download finishes, iCloud shows no value even when
        // it holds one; only a deletion made just now may go up before then
        // (as in WritingRulesSync), and the rest once iCloud has delivered. Each device keeps its own copy, so ids
        // overwritten that way go up again from the device that has them.
        guard remote != nil || localEdit || downloaded else { return }
        let data = Self.encodeIDs(merged)
        guard data.count <= Self.deletedImportsMaxBytes else {
            Log.meeting.error("deleted imports sync: too many for iCloud key-value storage, kept on this device")
            return
        }
        cloud.set(data, forKey: Self.deletedImportsKey)
        Log.meeting.info("deleted imports sync: \(merged.count) ids")
    }

    /// Each id as its 16 bytes, sorted, so the same set is the same value.
    static func encodeIDs(_ ids: Set<String>) -> Data {
        var data = Data()
        for id in ids.compactMap(UUID.init(uuidString:)).sorted(by: { $0.uuidString < $1.uuidString }) {
            withUnsafeBytes(of: id.uuid) { data.append(contentsOf: $0) }
        }
        return data
    }

    static func decodeIDs(_ data: Data) -> Set<String>? {
        guard data.count % 16 == 0 else { return nil }
        return Set(stride(from: 0, to: data.count, by: 16).map { start in
            data[data.startIndex + start ..< data.startIndex + start + 16].withUnsafeBytes {
                UUID(uuid: $0.loadUnaligned(as: uuid_t.self)).uuidString
            }
        })
    }
}
