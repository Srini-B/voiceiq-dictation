import Foundation

struct TinyASRPack: Decodable, Sendable {
    let name: String
    let languages: [String]
    let size: Int64
    let sha256: String

    private static let catalog: [Self] = {
        guard let url = Bundle.module.url(forResource: "TinyASR", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }()
    static let packs = catalog.filter { !$0.languages.isEmpty }
    static let revision = "c2e03f26442ab2e4b9e14c3919a85eede2f86d84"

    var manifest: LocalModelManifest {
        let files = ([self] + Self.catalog.filter { $0.languages.isEmpty }).map { item in
            LocalModelManifest.File(path: item.name, size: item.size, sha256: item.sha256,
                downloadURL: URL(string: "https://raw.githubusercontent.com/dkaraush/tinyasr/\(Self.revision)/models/\(item.name)"))
        }
        return LocalModelManifest(repository: "dkaraush/tinyasr", revision: Self.revision,
                                  directoryName: "TinyASR-" + name, files: files)
    }

    static func label(_ code: String) -> String {
        let parts = code.split { $0 == "-" || $0 == "_" }
        let language = Locale.current.localizedString(forLanguageCode: String(parts[0])) ?? code
        return parts.count == 1 ? language : "\(language) (\(parts.dropFirst().joined(separator: "-")))"
    }

    var title: String {
        var seen = Set<String>()
        return languages.compactMap { code in
            let base = String(code.prefix(2))
            return seen.insert(base).inserted ? Self.label(code == "yue" ? code : base) : nil
        }.joined(separator: ", ")
    }

    @MainActor private static var stores: [String: LocalModelStore] = [:]
    @MainActor var store: LocalModelStore {
        if let store = Self.stores[name] { return store }
        let store = LocalModelStore(manifest: manifest, displayName: "TinyASR")
        Self.stores[name] = store
        return store
    }
}

/// Local to this device. Missing files never change the selected route.
struct TinyASRChoice: Codable, Equatable, Sendable {
    static let key = "tinyASRDictation"
    static let automatic = "auto"
    var packName: String
    var language = Self.automatic
    var live: Bool
    var meetings = false

    static var current: Self? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self(packName: "", language: "", live: false, meetings: true)
    }

    static func select(_ choice: Self?) {
        SettingsStore.set(choice.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }

    var pack: TinyASRPack? { TinyASRPack.packs.first { $0.name == packName } }
    // An empty code is the original, pack-only detection mode.
    var detectsLanguage: Bool { language.isEmpty || language == Self.automatic }
    var ready: Bool {
        guard let pack, detectsLanguage || pack.languages.contains(language) else { return false }
        return LocalModelInstaller.isInstalled(pack.manifest)
    }
}

extension SettingsStore {
    public static var usesTinyASR: Bool { TinyASRChoice.current != nil }
    public static var canDictate: Bool { TinyASRChoice.current?.ready ?? KeychainStore.hasModelKey }
}
