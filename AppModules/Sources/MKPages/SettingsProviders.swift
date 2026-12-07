import MKCore
import MKCoreAdapters
import SwiftUI

@MainActor
@Observable
final class SettingsProviderStore {
    let service: ProviderService
    private let core: Core
    private var request = 0
    private(set) var providers: [Provider]?
    private(set) var defaultModel: ModelRef?
    private(set) var failure: Status?

    init(core: Core) {
        self.core = core
        service = core.providers()
    }

    func refresh() async {
        request += 1
        let current = request
        do {
            let providers = try await service.listProviders()
            let defaultModel = try await service.defaultModel()
            try Task.checkCancellation()
            guard request == current else { return }
            self.providers = providers
            self.defaultModel = defaultModel
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            guard request == current else { return }
            failure = pageError(error)
        }
    }

    func observe() async {
        let changes = core.watchChanges().events()
        await refresh()
        do {
            for try await change in changes {
                if change == .providers { await refresh() }
            }
        } catch {
            failure = pageError(error)
        }
    }

    var defaultModelName: String? {
        guard let defaultModel,
              let provider = providers?.first(where: { $0.id == defaultModel.providerId }),
              let model = provider.models.first(where: { $0.id == defaultModel.modelId }) else { return nil }
        return model.name
    }
}

func settingsAPIFormat(_ format: ApiFormat) -> String {
    switch format {
    case .openAi: settingsText("provider.format.openai")
    case .anthropic: settingsText("provider.format.anthropic")
    @unknown default: settingsText("provider.format.unknown")
    }
}

func settingsIsCustom(_ provider: Provider) -> Bool {
    if case .custom = provider.kind { return true }
    return false
}

struct SettingsProvidersPage: View {
    @State private var store: SettingsProviderStore
    @State private var adding = false

    init(core: Core) { _store = State(initialValue: SettingsProviderStore(core: core)) }

    var body: some View {
        List {
            if let providers = store.providers {
                Section {
                    NavigationLink {
                        SettingsDefaultModelPage(store: store)
                    } label: {
                        LabeledContent(settingsText("default.title"), value: store.defaultModelName ?? settingsText("default.unset"))
                    }
                    .accessibilityIdentifier("settings-default-model")
                }
                providerSection("providers.builtin", providers: providers.filter { !settingsIsCustom($0) })
                providerSection("providers.custom", providers: providers.filter(settingsIsCustom))
            } else if store.failure == nil {
                ProgressView()
            }
            if let failure = store.failure { SettingsFailure(status: failure) { Task { await store.refresh() } } }
        }
        .navigationTitle(settingsText("providers.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: {
                    Label(settingsText("provider.add"), systemImage: "plus")
                }
                .accessibilityIdentifier("settings-add-provider")
            }
        }
        .sheet(isPresented: $adding) { SettingsConnectionEditor(store: store, provider: nil) }
        .task { await store.observe() }
        .refreshable { await store.refresh() }
    }

    @ViewBuilder
    private func providerSection(_ title: String, providers: [Provider]) -> some View {
        if !providers.isEmpty {
            Section(settingsText(title)) {
                ForEach(providers, id: \.id) { provider in
                    NavigationLink {
                        SettingsProviderPage(store: store, providerID: provider.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "server.rack")
                                .font(.title3.weight(.light))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: provider.name).font(.headline)
                                Text(settingsText(provider.hasApiKey ? "provider.key.saved" : "provider.key.missing"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
    }
}

private struct SettingsProviderPage: View {
    @Environment(\.dismiss) private var dismiss
    let store: SettingsProviderStore
    let providerID: String
    @State private var sheet: SettingsProviderSheet?
    @State private var confirmation: ProviderConfirmation?
    @State private var confirming = false
    @State private var working = false
    @State private var failure: Status?

    private var provider: Provider? { store.providers?.first(where: { $0.id == providerID }) }

    var body: some View {
        List {
            if let provider {
                connectionSection(provider)
                modelsSection(provider)
                if settingsIsCustom(provider) {
                    Section {
                        Button(settingsText("provider.delete"), role: .destructive) { confirm(.deleteProvider) }
                    }
                }
            } else if store.providers != nil {
                Text(verbatim: statusMessage(for: 40400))
            }
            if let failure { SettingsFailure(status: failure) }
        }
        .disabled(working)
        .navigationTitle(provider?.name ?? settingsText("providers.title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet) { step in
            if let provider {
                switch step {
                case .connection:
                    SettingsConnectionEditor(store: store, provider: provider)
                case .addModel:
                    SettingsModelEditor(store: store, providerID: provider.id, model: nil)
                case let .editModel(model):
                    SettingsModelEditor(store: store, providerID: provider.id, model: model)
                }
            }
        }
        .confirmationDialog(
            settingsText(confirmation?.title ?? "common.delete"),
            isPresented: $confirming,
            titleVisibility: .visible,
            presenting: confirmation
        ) { action in
            Button(settingsText(action.title), role: .destructive) {
                Task { await perform(action) }
            }
        }
        .task { await store.observe() }
        .refreshable { await store.refresh() }
    }

    private func connectionSection(_ provider: Provider) -> some View {
        Section(settingsText("provider.connection")) {
            LabeledContent(settingsText("provider.format"), value: settingsAPIFormat(provider.apiFormat))
            LabeledContent {
                Text(verbatim: provider.baseUrl).multilineTextAlignment(.trailing)
            } label: {
                Text(settingsText("provider.url"))
            }
            LabeledContent(
                settingsText("provider.key"),
                value: settingsText(provider.hasApiKey ? "provider.key.saved" : "provider.key.missing")
            )
            Button(settingsText("provider.connection.edit")) { sheet = .connection }
                .accessibilityIdentifier("settings-edit-connection")
            if provider.hasApiKey {
                Button(settingsText("provider.key.clear"), role: .destructive) { confirm(.clearKey) }
            }
        }
    }

    private func modelsSection(_ provider: Provider) -> some View {
        Section(settingsText("models.title")) {
            ForEach(provider.models, id: \.id) { model in
                Button { sheet = .editModel(model) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(verbatim: model.name).font(.headline)
                            if store.defaultModel == ModelRef(providerId: provider.id, modelId: model.id) {
                                Label(settingsText("default.badge"), systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(settingsText("models.context.label", Int64(model.contextWindow)))
                        Text(settingsText("models.output", Int64(model.maxOutput)))
                        if !model.fitsRag {
                            Text(verbatim: statusMessage(for: 40002))
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !model.isBuiltin {
                        Button(role: .destructive) { confirm(.removeModel(model.id)) } label: {
                            Label(settingsText("common.delete"), systemImage: "trash")
                        }
                    }
                }
            }
            Button { sheet = .addModel } label: {
                Label(settingsText("models.add"), systemImage: "plus")
            }
            .accessibilityIdentifier("settings-add-model")
        }
    }

    private func confirm(_ action: ProviderConfirmation) {
        confirmation = action
        confirming = true
    }

    private func perform(_ action: ProviderConfirmation) async {
        working = true
        failure = nil
        defer { working = false }
        do {
            switch action {
            case .clearKey:
                try await store.service.clearApiKey(id: providerID)
            case .deleteProvider:
                try await store.service.deleteCustomProvider(id: providerID)
                dismiss()
            case let .removeModel(id):
                try await store.service.removeModel(id: providerID, modelId: id)
            }
            await store.refresh()
        } catch {
            failure = pageError(error)
        }
    }

    private enum SettingsProviderSheet: Identifiable {
        case connection, addModel, editModel(ChatModel)

        var id: String {
            switch self {
            case .connection: "connection"
            case .addModel: "add"
            case let .editModel(model): model.id
            }
        }
    }

    private enum ProviderConfirmation {
        case clearKey, deleteProvider, removeModel(String)

        var title: String {
            switch self {
            case .clearKey: "provider.key.clear"
            case .deleteProvider: "provider.delete"
            case .removeModel: "models.delete"
            }
        }
    }
}

private struct SettingsDefaultModelPage: View {
    let store: SettingsProviderStore
    @State private var working = false
    @State private var failure: Status?

    var body: some View {
        List {
            if let providers = store.providers {
                let configured = providers.filter { $0.hasApiKey && !$0.models.isEmpty }
                if configured.isEmpty {
                    ContentUnavailableView(settingsText("default.empty"), systemImage: "cpu")
                }
                ForEach(configured, id: \.id) { provider in
                    Section(provider.name) {
                        ForEach(provider.models, id: \.id) { model in
                            let reference = ModelRef(providerId: provider.id, modelId: model.id)
                            Button { Task { await save(reference) } } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(verbatim: model.name)
                                        if !model.fitsRag {
                                            Text(verbatim: statusMessage(for: 40002))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if store.defaultModel == reference {
                                        Image(systemName: "checkmark")
                                            .accessibilityLabel(settingsText("default.badge"))
                                    }
                                }
                                .foregroundStyle(.primary)
                            }
                        }
                    }
                }
            }
            if let failure { SettingsFailure(status: failure) }
        }
        .disabled(working)
        .navigationTitle(settingsText("default.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refresh() }
    }

    private func save(_ reference: ModelRef) async {
        working = true
        failure = nil
        defer { working = false }
        do {
            try await store.service.setDefaultModel(model: reference)
            await store.refresh()
        } catch {
            failure = pageError(error)
        }
    }
}
