import MKCore
#if MK_REAL_CORE
import MKRealCoreAdapters
#else
import MKCoreAdapters
#endif
import SwiftUI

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

private struct ProviderMark: View {
    let kind: ProviderKind
    let size: CGFloat

    private var artwork: (image: Image, ink: Color, background: Color) {
        switch kind {
        case .builtin("provider-openai"):
            (Image(.providerOpenai), .white, .black)
        case .builtin("provider-anthropic"):
            (Image(.providerAnthropic), .primary, .orange.opacity(0.16))
        case .builtin("provider-deepseek"):
            (Image(.providerDeepseek), .blue, .blue.opacity(0.11))
        default:
            (Image(systemName: "server.rack"), .secondary, .secondary.opacity(0.1))
        }
    }

    var body: some View {
        let mark = artwork
        mark.image.resizable().scaledToFit()
            .foregroundStyle(mark.ink)
            .padding(size * 0.18)
            .frame(width: size, height: size)
            .background(mark.background, in: .rect(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

struct ProviderSummary: View {
    let kind: ProviderKind
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            ProviderMark(kind: kind, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.headline)
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.primary.opacity(0.65))
            }
        }
        .padding(.vertical, 4)
    }
}

struct SettingsProvidersPage: View {
    @Environment(ProviderStore.self) private var store
    @State private var adding = false

    var body: some View {
        List {
            let providers = store.providers
            if let status = store.cleanupFailure {
                Section {
                    Label(settingsText("provider.cleanup-failed"), systemImage: "exclamationmark.triangle")
                    SettingsFailure(status: status)
                    Button(pageText("action.done")) { store.dismissCleanupFailure() }
                }
            }
            Section {
                NavigationLink {
                    SettingsDefaultModelPage(store: store)
                } label: {
                    LabeledContent {
                        Text(verbatim: store.defaultModel.flatMap { store.model($0)?.name } ?? settingsText("default.unset"))
                    } label: {
                        Label(settingsText("default.title"), systemImage: "star")
                    }
                }
                .accessibilityIdentifier("settings-default-model")
            }
            let builtins = providers.filter { !settingsIsCustom($0) }
            if !builtins.isEmpty {
                Section(settingsText("providers.builtin")) { rows(builtins) }
            }
            Section(settingsText("providers.custom")) {
                rows(providers.filter(settingsIsCustom))
                Button { adding = true } label: {
                    Label(settingsText("provider.add"), systemImage: "plus.circle")
                }
                .accessibilityIdentifier("settings-add-provider")
            }
        }
        .navigationTitle(settingsText("providers.title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $adding) { SettingsConnectionEditor(store: store, provider: nil) }
    }

    private func rows(_ providers: [Provider]) -> some View {
        ForEach(providers, id: \.id) { provider in
            NavigationLink {
                SettingsProviderPage(store: store, providerID: provider.id)
            } label: {
                let key = settingsText(provider.hasApiKey ? "provider.key.saved" : "provider.key.missing")
                ProviderSummary(kind: provider.kind, title: provider.name,
                                detail: settingsText("provider.summary", Int64(provider.models.count), key))
            }
        }
    }
}

private struct SettingsProviderPage: View {
    @Environment(\.dismiss) private var dismiss
    let store: ProviderStore
    let providerID: String
    @State private var sheet: SettingsProviderSheet?
    @State private var confirmation: ProviderConfirmation?
    @State private var confirming = false
    @State private var working = false
    @State private var failure: Status?

    private var provider: Provider? { store.providers.first(where: { $0.id == providerID }) }

    var body: some View {
        List {
            if let provider {
                connectionSection(provider)
                modelsSection(provider)
                Section {
                    if provider.hasApiKey {
                        Button(settingsText("provider.key.clear"), role: .destructive) { confirm(.clearKey) }
                    }
                    if settingsIsCustom(provider) {
                        Button(settingsText("provider.delete"), role: .destructive) { confirm(.deleteProvider) }
                    }
                }
            } else if failure == nil {
                Text(verbatim: statusMessage(for: 40400))
            }
            if let failure { SettingsFailure(status: failure) }
        }
        .disabled(working)
        .navigationTitle(provider?.name ?? settingsText("providers.title"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $sheet, onDismiss: {
            if provider == nil { dismiss() }
        }) { step in
            switch step {
            case let .connection(original):
                SettingsConnectionEditor(store: store, provider: original)
            case .addModel:
                SettingsModelEditor(store: store, providerID: providerID, model: nil)
            case let .editModel(model):
                SettingsModelEditor(store: store, providerID: providerID, model: model)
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
    }

    private func connectionSection(_ provider: Provider) -> some View {
        Section {
            let key = settingsText(provider.hasApiKey ? "provider.key.saved" : "provider.key.missing")
            ProviderSummary(kind: provider.kind, title: key, detail: provider.baseUrl ?? settingsText("provider.url.required"))
            LabeledContent(settingsText("provider.format"), value: settingsAPIFormat(provider.apiFormat))
            Button { sheet = .connection(provider) } label: {
                if provider.hasApiKey || settingsIsCustom(provider) {
                    Label(settingsText("provider.connection.test"), systemImage: "slider.horizontal.3")
                } else {
                    Label(settingsText("provider.key.setup"), systemImage: "key")
                }
            }
            .accessibilityIdentifier("settings-edit-connection")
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
                                Text(settingsText("default.badge"))
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: .capsule)
                            }
                        }
                        Text(settingsText("models.limits", Int64(model.contextWindow), Int64(model.maxOutput)))
                            .foregroundStyle(.primary.opacity(0.65))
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
                try await store.clearKey(id: providerID)
            case .deleteProvider:
                try await store.deleteProvider(id: providerID)
                dismiss()
            case let .removeModel(id):
                try store.removeModel(providerID: providerID, modelID: id)
            }
        } catch {
            failure = pageError(error)
        }
    }

    private enum SettingsProviderSheet: Identifiable {
        case connection(Provider), addModel, editModel(ChatModel)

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
    let store: ProviderStore
    @State private var failure: Status?

    var body: some View {
        List {
            let configured = store.configured
            if configured.isEmpty {
                ContentUnavailableView(settingsText("default.empty"), systemImage: "cpu")
            }
            ForEach(configured, id: \.id) { provider in
                Section {
                    ForEach(provider.models, id: \.id) { model in
                        let reference = ModelRef(providerId: provider.id, modelId: model.id)
                        Button { save(reference) } label: {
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
                } header: {
                    HStack {
                        ProviderMark(kind: provider.kind, size: 24)
                        Text(verbatim: provider.name)
                    }
                }
            }
            if let failure { SettingsFailure(status: failure) }
        }
        .navigationTitle(settingsText("default.title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save(_ reference: ModelRef) {
        failure = nil
        do {
            try store.setDefaultModel(reference)
        } catch {
            failure = pageError(error)
        }
    }
}
