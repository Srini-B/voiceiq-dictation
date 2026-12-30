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
    static let codes = Set(packs.flatMap(\.languages)).sorted { label($0).localizedStandardCompare(label($1)) == .orderedAscending }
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
        let store = LocalModelStore(manifest: manifest, displayName: title)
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
    // Pin each chosen language to its download for recovery. Older recordings
    // have only packName and language and keep their original detection scope.
    var downloads: [String: String]?
    var switching: Bool?

    static var initial: Self {
        if let data = UserDefaults.standard.data(forKey: "tinyASRLastSelection"),
           let previous = try? JSONDecoder().decode(Self.self, from: data) { return previous }
        let installed = TinyASRPack.packs.filter { LocalModelInstaller.isInstalled($0.manifest) }
        if let first = installed.first {
            var choice = Self(packName: first.name, live: false, switching: true)
            choice.downloads = choice.selectedLanguages
            if let selected = choice.downloads, selected.count == 1, let code = selected.keys.first {
                choice.language = code
            }
            return choice
        }
        let name = "en-ru-uk.tzf.gz"
        return Self(packName: name, language: "en", live: false, downloads: ["en": name], switching: true)
    }

    var selectedLanguages: [String: String] {
        if let downloads { return downloads }
        guard let pack else { return [:] }
        if !detectsLanguage { return [language: packName] }
        var result = [String: String]()
        for item in [pack] + TinyASRPack.packs where item.name == packName ||
            (language == Self.automatic && LocalModelInstaller.isInstalled(item.manifest)) {
            for code in item.languages where result[code] == nil { result[code] = item.name }
        }
        return result
    }

    mutating func choose(_ code: String, enabled: Bool) {
        var selected = selectedLanguages
        if enabled {
            let options = TinyASRPack.packs.filter { $0.languages.contains(code) }
            guard let match = options.first(where: { selected.values.contains($0.name) }) ??
                options.first(where: { LocalModelInstaller.isInstalled($0.manifest) }) ?? options.first else { return }
            // For example, adding Spanish can cover English with the same download.
            for existing in match.languages where selected[existing] != nil {
                selected[existing] = match.name
            }
            selected[code] = match.name
        } else {
            guard selected.count > 1 else { return }
            selected.removeValue(forKey: code)
        }
        downloads = selected
        if !selected.values.contains(packName), let first = selected.values.min() { packName = first }
        language = selected.count == 1 ? (selected.keys.first ?? Self.automatic) : Self.automatic
        if switching == nil { switching = true }
    }

    static var current: Self? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        guard var saved = try? JSONDecoder().decode(Self.self, from: data) else {
            return Self(packName: "", language: "", live: false, meetings: true)
        }
        if saved.switching == nil { saved.switching = true }
        return saved
    }

    static func select(_ choice: Self?) {
        if choice == nil, let data = UserDefaults.standard.data(forKey: key) {
            UserDefaults.standard.set(data, forKey: "tinyASRLastSelection")
        }
        SettingsStore.set(choice.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }

    var pack: TinyASRPack? { TinyASRPack.packs.first { $0.name == packName } }
    // An empty code is the original, pack-only detection mode.
    var detectsLanguage: Bool { language.isEmpty || language == Self.automatic }
    var switches: Bool { detectsLanguage && switching == true }
    var ready: Bool {
        guard let pack, detectsLanguage || pack.languages.contains(language) else { return false }
        if let downloads {
            guard downloads.values.contains(packName) else { return false }
            for name in Set(downloads.values) {
                guard let item = TinyASRPack.packs.first(where: { $0.name == name }),
                      LocalModelInstaller.isInstalled(item.manifest) else { return false }
            }
            return true
        }
        return LocalModelInstaller.isInstalled(pack.manifest)
    }
}

extension SettingsStore {
    public static var usesTinyASR: Bool { TinyASRChoice.current != nil }
    public static var canDictate: Bool { TinyASRChoice.current?.ready ?? KeychainStore.hasModelKey }
}
