import MKCore
import SwiftUI

struct SettingsConnectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    let store: SettingsProviderStore
    private let creating: Bool
    @State private var provider: Provider?
    @State private var name: String
    @State private var baseURL: String
    @State private var format: ApiFormat
    @State private var key = ""
    @State private var modelName = ""
    @State private var savedKey = false
    @State private var saving = false
    @State private var testing = false
    @State private var saveFailure: Status?
    @State private var testFailure: Status?
    @State private var testResult: ConnectionTestResult?
    @FocusState private var focusedField: ConnectionField?

    init(store: SettingsProviderStore, provider: Provider?) {
        self.store = store
        creating = provider == nil
        _provider = State(initialValue: provider)
        _name = State(initialValue: provider?.name ?? "")
        _baseURL = State(initialValue: provider?.baseUrl ?? "")
        _format = State(initialValue: provider?.apiFormat ?? .openAi)
    }

    private var editableConnection: Bool {
        if let provider { return settingsIsCustom(provider) }
        return true
    }

    private var hasKey: Bool {
        savedKey || provider?.hasApiKey == true
    }

    private var enteredName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var enteredURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var enteredModel: String {
        modelName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(settingsText("provider.connection")) {
                    if editableConnection {
                        TextField(settingsText("provider.name"), text: $name)
                            .focused($focusedField, equals: .name)
                            .accessibilityIdentifier("settings-provider-name")
                        Picker(settingsText("provider.format"), selection: $format) {
                            Text(settingsAPIFormat(.openAi)).tag(ApiFormat.openAi)
                            Text(settingsAPIFormat(.anthropic)).tag(ApiFormat.anthropic)
                        }
                        TextField(settingsText("provider.url"), text: $baseURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .focused($focusedField, equals: .url)
                            .accessibilityIdentifier("settings-provider-url")
                    } else {
                        LabeledContent(settingsText("provider.name"), value: name)
                        LabeledContent(settingsText("provider.format"), value: settingsAPIFormat(format))
                        LabeledContent(settingsText("provider.url"), value: baseURL)
                    }
                    SecureField(settingsText(hasKey ? "provider.key.replace" : "provider.key"), text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .key)
                        .accessibilityIdentifier("settings-provider-key")
                }
                Section(settingsText("test.title")) {
                    TextField(settingsText(creating ? "models.name" : "test.model"), text: $modelName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .model)
                        .accessibilityIdentifier("settings-connection-model")
                    Button(settingsText("test.action")) { Task { await runTest() } }
                        .disabled(enteredModel.isEmpty || enteredURL.isEmpty)
                        .accessibilityIdentifier("settings-test-connection")
                    if testing { ProgressView() }
                    if let testResult { display(testResult) }
                    if let testFailure {
                        SettingsFailure(status: testFailure)
                    }
                }
                if let saveFailure { SettingsFailure(status: saveFailure) }
            }
            .disabled(saving || testing)
            .navigationTitle(settingsText(creating ? "provider.add" : "provider.connection.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(settingsText("common.cancel")) { dismiss() }.disabled(saving || testing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(settingsText("common.save")) { Task { await save() } }
                        .accessibilityIdentifier("settings-provider-save")
                        .disabled(enteredName.isEmpty || enteredURL.isEmpty || saving || testing)
                }
            }
            .onChange(of: enteredURL) { invalidateTest() }
            .onChange(of: format) { invalidateTest() }
            .onChange(of: key) { invalidateTest() }
            .onChange(of: enteredModel) { invalidateTest() }
        }
        .interactiveDismissDisabled(saving || testing)
    }

    private func invalidateTest() {
        testResult = nil
        testFailure = nil
    }

    @ViewBuilder
    private func display(_ result: ConnectionTestResult) -> some View {
        if result.status.code == 20000 {
            if let latency = result.latencyMs {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: statusMessage(for: result.status.code))
                    Text(settingsText("test.latency", Int64(latency)))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-connection-latency")
                }
            } else {
                preconditionFailure("Successful connection test must contain latency")
            }
        } else {
            SettingsFailure(status: result.status) { Task { await runTest() } }
        }
    }

    private func validateURL() throws {
        guard let components = URLComponents(string: enteredURL),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host, !host.isEmpty else {
            throw CoreError.Failure(status: Status(code: 40000, retryable: false))
        }
    }

    private func runTest() async {
        focusedField = nil
        testing = true
        invalidateTest()
        defer { testing = false }
        do {
            try validateURL()
            testResult = try await store.service.testConnection(test: ConnectionTest(
                apiFormat: format,
                baseUrl: enteredURL,
                apiKey: key.isEmpty ? nil : key,
                providerId: provider?.id,
                modelName: enteredModel
            ))
        } catch {
            testFailure = pageError(error)
        }
    }

    private func save() async {
        focusedField = nil
        saving = true
        saveFailure = nil
        defer { saving = false }
        do {
            try validateURL()
            let input = CustomProviderInput(name: enteredName, apiFormat: format, baseUrl: enteredURL)
            let updated: Provider
            if let provider {
                let changed = input.name != provider.name || input.apiFormat != provider.apiFormat || input.baseUrl != provider.baseUrl
                if settingsIsCustom(provider) && changed {
                    updated = try await store.service.updateCustomProvider(id: provider.id, input: input)
                    self.provider = updated
                } else {
                    updated = provider
                }
            } else {
                updated = try await store.service.createCustomProvider(input: input)
                provider = updated
            }
            if !key.isEmpty {
                try await store.service.setApiKey(id: updated.id, key: key)
                key = ""
                savedKey = true
            }
            if creating && !enteredModel.isEmpty {
                _ = try await store.service.addModel(
                    id: updated.id,
                    input: ChatModelInput(name: enteredModel, contextWindow: nil, maxOutput: nil)
                )
            }
            await store.refresh()
            dismiss()
        } catch {
            saveFailure = pageError(error)
            await store.refresh()
        }
    }

    private enum ConnectionField: Hashable {
        case name, url, key, model
    }
}

struct SettingsModelEditor: View {
    @Environment(\.dismiss) private var dismiss
    let store: SettingsProviderStore
    let providerID: String
    let model: ChatModel?
    @State private var name: String
    @State private var context: String
    @State private var maxOutput: String
    @State private var saving = false
    @State private var failure: Status?

    init(store: SettingsProviderStore, providerID: String, model: ChatModel?) {
        self.store = store
        self.providerID = providerID
        self.model = model
        _name = State(initialValue: model?.name ?? "")
        _context = State(initialValue: model.map { String($0.contextWindow) } ?? "")
        _maxOutput = State(initialValue: model.map { String($0.maxOutput) } ?? "")
    }

    private var enteredName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var enteredContext: String { context.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var enteredOutput: String { maxOutput.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model?.isBuiltin == true {
                        LabeledContent(settingsText("models.name"), value: name)
                    } else {
                        TextField(settingsText("models.name"), text: $name)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    TextField(settingsText("models.context"), text: $context)
                        .keyboardType(.numberPad)
                    if let model, model.isBuiltin {
                        LabeledContent(settingsText("models.output.title"), value: String(model.maxOutput))
                    } else {
                        TextField(settingsText("models.output.title"), text: $maxOutput).keyboardType(.numberPad)
                    }
                    if model?.fitsRag == false {
                        Text(verbatim: statusMessage(for: 40002)).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text(settingsText("models.context.hint"))
                }
                if let failure { SettingsFailure(status: failure) }
            }
            .disabled(saving)
            .navigationTitle(settingsText(model == nil ? "models.add" : "models.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(settingsText("common.cancel")) { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(settingsText("common.save")) { Task { await save() } }
                        .disabled(enteredName.isEmpty || saving)
                }
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func save() async {
        let contextWindow = Int32(enteredContext)
        let maxOutput = Int32(enteredOutput)
        let invalidContext = !enteredContext.isEmpty && contextWindow?.signum() != 1
        let invalidOutput = !enteredOutput.isEmpty && maxOutput?.signum() != 1
        if invalidContext || invalidOutput {
            failure = Status(code: 40000, retryable: false)
            return
        }
        saving = true
        failure = nil
        defer { saving = false }
        do {
            let input = ChatModelInput(name: enteredName, contextWindow: contextWindow, maxOutput: maxOutput)
            if let model {
                _ = try await store.service.updateModel(id: providerID, modelId: model.id, input: input)
            } else {
                _ = try await store.service.addModel(id: providerID, input: input)
            }
            await store.refresh()
            dismiss()
        } catch {
            failure = pageError(error)
        }
    }
}
