import CryptoKit
import Foundation
import MKCore

func providerError(_ code: UInt32) -> CoreError {
    .Failure(status: Status(code: code, retryable: code == 50001 || code == 50302))
}

public enum ProviderScope {
    case real
    case fake(dataDirectory: URL, scenario: String)
    case uiTest(scenario: String)

    private var namespace: String {
        switch self {
        case .real: "real"
        case .fake: "fake"
        case .uiTest: "ui-tests"
        }
    }

    public var service: String { "com.mineknowledge.ios.providers." + namespace }

    func directory(in root: URL) -> URL {
        root.appending(path: "Providers-" + namespace, directoryHint: .isDirectory)
    }

    var exportURL: URL? {
        guard case let .fake(dataDirectory, _) = self else { return nil }
        return dataDirectory.appending(path: "provider-export-v1.json")
    }

    var seeded: Bool {
        switch self {
        case .real: false
        case let .fake(_, scenario), let .uiTest(scenario): ["default", "errors", "large"].contains(scenario)
        }
    }

    func catalog() throws -> [ProviderRecord] {
        let resource: String
        switch self {
        case .real: resource = "providers"
        case .fake, .uiTest: resource = "providers-fake"
        }
        guard let url = Bundle.module.url(forResource: resource, withExtension: "json") else {
            preconditionFailure("The provider catalog must be bundled with MKCoreAdapters")
        }
        struct Catalog: Decodable {
            let version: Int
            let providers: [ProviderRecord]
        }
        let catalog = try ProviderConfiguration.decode(Catalog.self, from: Data(contentsOf: url))
        guard catalog.version == 1, !catalog.providers.isEmpty else { throw providerError(50003) }
        return catalog.providers
    }
}

enum StoredFormat: String, Codable {
    case openAi = "OpenAi"
    case anthropic = "Anthropic"

    init(_ format: ApiFormat) {
        switch format {
        case .openAi: self = .openAi
        case .anthropic: self = .anthropic
        @unknown default: preconditionFailure("Unsupported provider protocol")
        }
    }

    var api: ApiFormat {
        switch self {
        case .openAi: .openAi
        case .anthropic: .anthropic
        }
    }
}

struct StoredReference: Codable, Equatable {
    let providerId: String
    let modelId: String

    init(_ reference: ModelRef) {
        providerId = reference.providerId
        modelId = reference.modelId
    }

    var model: ModelRef { ModelRef(providerId: providerId, modelId: modelId) }
}

struct ModelRecord: Codable, Equatable {
    let id: String
    let name: String
    var contextWindow: Int32
    let maxOutput: Int32
}

struct ProviderRecord: Codable, Equatable {
    var id: String
    var name: String
    var baseUrl: String?
    var apiFormat: StoredFormat
    var models: [ModelRecord]
}

struct CredentialLink: Codable, Equatable {
    enum Source: Codable, Equatable {
        case keychain(UUID)
        case sample
    }

    let baseUrl: String
    let apiFormat: StoredFormat
    let source: Source

    func matches(_ address: String?, _ format: ApiFormat) -> Bool {
        baseUrl == address && apiFormat.api == format
    }
}

struct ProviderConfiguration: Codable {
    struct CatalogIdentity: Codable, Equatable {
        let id: String
        let destination: Data
    }

    var version = 1
    var identities: [String: CatalogIdentity] = [:]
    var imported = false
    var custom: [ProviderRecord] = []
    var added: [String: [ModelRecord]] = [:]
    var contexts: [String: [String: Int32]] = [:]
    var selection: StoredReference?
    var links: [String: CredentialLink] = [:]

    static func initial(scope: ProviderScope, catalog: [ProviderRecord]) throws -> Self {
        var state = Self()
        if let url = scope.exportURL, let data = try read(url) {
            try state.consume(data, catalog: catalog)
        } else if scope.seeded {
            for id in ["provider-openai", "provider-anthropic"] {
                guard let provider = catalog.first(where: { $0.id == id }), let url = provider.baseUrl else {
                    throw providerError(50003)
                }
                state.links[id] = CredentialLink(baseUrl: url, apiFormat: provider.apiFormat, source: .sample)
            }
            state.selection = StoredReference(ModelRef(providerId: "provider-openai", modelId: "gpt-4o"))
        }
        return state
    }

    // Keep only a destination fingerprint, so a catalog update cannot silently redirect old chats.
    mutating func bindCatalog(_ catalog: [ProviderRecord]) throws -> [CredentialLink] {
        var current: [String: CatalogIdentity] = [:]
        var detached: [CredentialLink] = []
        for record in catalog {
            guard let url = record.baseUrl else { throw providerError(50003) }
            let fingerprint = Data(SHA256.hash(data: Data((record.apiFormat.rawValue + "\n" + url).utf8)))
            let id: String
            if let old = identities[record.id] {
                if old.destination == fingerprint {
                    id = old.id
                } else {
                    id = UUID().uuidString
                    added[id] = added.removeValue(forKey: old.id)
                    contexts[id] = contexts.removeValue(forKey: old.id)
                }
            } else {
                id = record.id
            }
            current[record.id] = CatalogIdentity(id: id, destination: fingerprint)
        }
        let retained = Set(current.values.map(\.id))
        for (catalogID, old) in identities where !retained.contains(old.id) {
            if current[catalogID] == nil {
                // Reserve removed IDs without a destination. No SHA-256 digest can match on reintroduction.
                current[catalogID] = CatalogIdentity(id: old.id, destination: Data())
            }
            if let link = links[old.id] { detached.append(link) }
            unlink(old.id)
            added[old.id] = nil
            contexts[old.id] = nil
        }
        identities = current
        return detached
    }

    static func read(_ url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: data)
        } catch is DecodingError {
            throw providerError(50003)
        }
    }

    func write(to file: URL) throws {
        do {
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            try encoder.encode(self).write(to: file, options: .atomic)
        } catch {
            throw providerError(50001)
        }
    }

    func cleanUpExport(in scope: ProviderScope) throws {
        guard imported, let url = scope.exportURL else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch CocoaError.fileNoSuchFile {
            return
        }
    }

    mutating func updateManualModels(for id: String, _ change: (inout [ModelRecord]) -> Void) {
        if let index = custom.firstIndex(where: { $0.id == id }) {
            change(&custom[index].models)
        } else {
            change(&added[id, default: []])
        }
    }

    mutating func unlink(_ id: String) {
        links[id] = nil
        if selection?.providerId == id { selection = nil }
    }
}

// The export is the only Core file the provider store consumes.
private extension ProviderConfiguration {
    struct Export: Decodable {
        let version: Int
        let providers: [ExportedProvider]
        let defaultModel: StoredReference?

        enum CodingKeys: CodingKey { case version, providers, defaultModel }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            version = try fields.decode(Int.self, forKey: .version)
            providers = try fields.decode([ExportedProvider].self, forKey: .providers)
            defaultModel = try fields.decode(StoredReference?.self, forKey: .defaultModel)
        }
    }

    struct ExportedProvider: Decodable {
        struct Builtin: Decodable { let vendor: String }
        struct Flag: Decodable { let isBuiltin: Bool }
        enum CodingKeys: CodingKey { case kind, models, baseUrl }
        enum Kind: String, CodingKey { case builtin = "Builtin" }

        let record: ProviderRecord
        let vendor: String?
        let flags: [Flag]

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            guard fields.contains(.baseUrl) else { throw providerError(50003) }
            record = try ProviderRecord(from: decoder)
            flags = try fields.decode([Flag].self, forKey: .models)
            do {
                let kind = try fields.decode(String.self, forKey: .kind)
                guard kind == "Custom" else { throw providerError(50003) }
                vendor = nil
            } catch DecodingError.typeMismatch {
                let kind = try fields.nestedContainer(keyedBy: Kind.self, forKey: .kind)
                vendor = try kind.decode(Builtin.self, forKey: .builtin).vendor
            }
        }
    }

    mutating func consume(_ data: Data, catalog: [ProviderRecord]) throws {
        let exported = try Self.decode(Export.self, from: data)
        let vendors = ["openai", "anthropic", "deepseek"]
        guard exported.version == 1, catalog.count == vendors.count,
              exported.providers.count >= catalog.count else { throw providerError(50003) }
        for (index, entry) in exported.providers.enumerated() {
            let record = entry.record
            if index >= catalog.count {
                guard entry.vendor == nil, !entry.flags.contains(where: \.isBuiltin) else { throw providerError(50003) }
                custom.append(record)
                continue
            }
            let original = catalog[index]
            guard let vendor = entry.vendor, vendor == vendors[index],
                  record.id == original.id, record.name == original.name,
                  record.apiFormat == original.apiFormat, record.baseUrl == original.baseUrl,
                  record.models.count >= original.models.count else { throw providerError(50003) }
            for (position, model) in record.models.enumerated() {
                if position < original.models.count {
                    let preset = original.models[position]
                    guard entry.flags[position].isBuiltin, model.id == preset.id, model.name == preset.name,
                          model.maxOutput == preset.maxOutput else { throw providerError(50003) }
                    if model.contextWindow != preset.contextWindow {
                        contexts[record.id, default: [:]][model.id] = model.contextWindow
                    }
                } else {
                    guard !entry.flags[position].isBuiltin else { throw providerError(50003) }
                    added[record.id, default: []].append(model)
                }
            }
        }
        selection = exported.defaultModel
        imported = true
    }
}
