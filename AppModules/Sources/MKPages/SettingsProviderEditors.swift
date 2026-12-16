import MKCore
#if MK_REAL_CORE
import MKRealCoreAdapters
#else
import MKCoreAdapters
#endif
import SwiftUI
import UIKit

private func inputRow<Content: View>(_ key: String, @ViewBuilder content: (String) -> Content) -> some View {
    let title = settingsText(key)
    return VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.subheadline.weight(.medium)).accessibilityHidden(true)
        content(title)
    }
    .padding(.vertical, 3)
}

// Only UIKit's secure control holds the typed text. SwiftUI observes whether the field is empty.
@MainActor
private final class KeyInput {
    weak var field: UITextField?

    var value: String? {
        guard let text = field?.text, !text.isEmpty else { return nil }
        return text
    }

    func replace(with value: String) {
        field?.text = value
        field?.sendActions(for: .editingChanged)
    }
}

private struct KeyInputField: UIViewRepresentable {
    let input: KeyInput
    let title: String
    let prompt: String
    let needsModel: Bool
    let changed: (Bool) -> Void
    let submit: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        input.field = field
        field.isSecureTextEntry = true
        field.keyboardType = .asciiCapable
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.accessibilityIdentifier = "settings-provider-key"
        field.accessibilityLabel = title
        field.addAction(UIAction { _ in changed(input.value != nil) }, for: .editingChanged)
        field.addAction(UIAction { _ in submit() }, for: .editingDidEndOnExit)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        field.placeholder = prompt
        field.returnKeyType = needsModel ? .next : .done
        field.isEnabled = context.environment.isEnabled
    }

    static func dismantleUIView(_ field: UITextField, coordinator: ()) {
        field.text = nil
    }
}

struct SettingsConnectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.beginOnlineRequest) private var beginRequest
    let store: ProviderStore
    private let creating: Bool
    private let provider: Provider?
    @State private var name: String
    @State private var baseURL: String
    @State private var format: ApiFormat
    @State private var keyInput = KeyInput()
    @State private var hasInput = false
    @State private var modelName: String
    @State private var saving = false
    @State private var probe: Task<Void, Never>?
    private var testing: Bool { probe != nil }
    @State private var saveFailure: Status?
    @State private var testFailure: Status?
    @State private var testResult: ConnectionTestResult?
    @FocusState private var focusedField: ConnectionField?

    init(store: ProviderStore, provider: Provider?) {
        self.store = store
        creating = provider == nil
        self.provider = provider
        _name = State(initialValue: provider?.name ?? "")
        _baseURL = State(initialValue: provider?.baseUrl ?? "")
        _format = State(initialValue: provider?.apiFormat ?? .openAi)
        let testModel = provider.flatMap { provider in
            provider.models.first { store.defaultModel == ModelRef(providerId: provider.id, modelId: $0.id) }
                ?? provider.models.first
        }
        _modelName = State(initialValue: testModel?.name ?? "")
    }

    private var validURL: Bool { ProviderStore.validBaseURL(baseURL) }

    private var destinationChanged: Bool {
        guard let provider else { return false }
        return format != provider.apiFormat || baseURL != provider.baseUrl
    }

    private var hasKey: Bool { !destinationChanged && provider?.hasApiKey == true }

    private var enteredName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var enteredModel: String {
        modelName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canTest: Bool {
        validURL && !enteredModel.isEmpty && (hasKey || hasInput)
    }

    private var canSave: Bool {
        validURL && !enteredName.isEmpty && (creating || destinationChanged || enteredName != provider?.name || hasInput)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let provider, !settingsIsCustom(provider) {
                    Section {
                        ProviderSummary(kind: provider.kind, title: provider.name, detail: baseURL)
                    }
                } else {
                    customProviderFields
                }
                Section {
                    keyField
                    modelField
                } footer: {
                    if destinationChanged {
                        Text(settingsText("provider.destination-warning"))
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("settings-destination-warning")
                    } else {
                        Text(settingsText("provider.key.storage"))
                    }
                }
                Section {
                    Button { startTest() } label: {
                        HStack {
                            if testing { ProgressView() }
                            else { Image(systemName: "network") }
                            Text(settingsText(testing ? "test.running" : "test.action"))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(!canTest)
                    .accessibilityIdentifier("settings-test-connection")
                    if let testResult { display(testResult) }
                    if let testFailure {
                        SettingsFailure(status: testFailure)
                    }
                } footer: {
                    if !canTest { Text(settingsText("test.requirements")) }
                }
                if let saveFailure {
                    if store.cleanupFailure == saveFailure { Text(settingsText("provider.cleanup-failed")) }
                    SettingsFailure(status: saveFailure)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .disabled(saving || testing)
            .navigationTitle(settingsText(creating ? "provider.add" : "provider.connection.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(settingsText("common.cancel")) {
                        probe?.cancel()
                        dismiss()
                    }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(settingsText("common.save")) { Task { await save() } }
                        .accessibilityIdentifier("settings-provider-save")
                        .disabled(!canSave || saving || testing)
                }
            }
            .onChange(of: baseURL) { changeDestination() }
            .onChange(of: format) { changeDestination() }
            .onChange(of: enteredModel) { invalidateTest() }
        }
        .interactiveDismissDisabled(saving)
        .onDisappear {
            probe?.cancel()
            keyInput.replace(with: "")
        }
    }

    private var customProviderFields: some View {
        Section {
            inputRow("provider.name") { title in
                TextField(title, text: $name, prompt: Text(settingsText("provider.name.hint")))
                    .focused($focusedField, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .url }
                    .accessibilityIdentifier("settings-provider-name")
            }
            inputRow("provider.format") { title in
                WorkspacePicker(title: title, selection: $format, choices: [
                    (settingsAPIFormat(.openAi), .openAi),
                    (settingsAPIFormat(.anthropic), .anthropic)
                ])
            }
            inputRow("provider.url") { title in
                let example = format == .openAi ? "provider.url.openai" : "provider.url.anthropic"
                TextField(title, text: $baseURL, prompt: Text(settingsText(example)))
                    .keyboardType(.URL)
                    .focused($focusedField, equals: .url)
                    .submitLabel(.next)
                    .onSubmit { keyInput.field?.becomeFirstResponder() }
                    .accessibilityIdentifier("settings-provider-url")
            }
        } footer: {
            let invalid = !baseURL.isEmpty && !validURL
            let hint = format == .openAi ? "provider.url.hint.openai" : "provider.url.hint.anthropic"
            Text(settingsText(invalid ? "provider.url.invalid" : hint))
                .foregroundStyle(invalid ? Color.red : .secondary)
                .accessibilityIdentifier("settings-url-hint")
        }
    }

    private var keyField: some View {
        HStack {
            inputRow(creating ? "provider.key.optional" : "provider.key") { title in
                let hint = hasKey ? "provider.key.replace" : "provider.key.hint"
                KeyInputField(
                    input: keyInput, title: title, prompt: settingsText(hint),
                    needsModel: enteredModel.isEmpty,
                    changed: {
                        hasInput = $0
                        invalidateTest()
                    },
                    submit: {
                        keyInput.field?.resignFirstResponder()
                        if enteredModel.isEmpty { focusedField = .model }
                    }
                )
                .frame(minHeight: 24)
            }
            PasteButton(payloadType: String.self) { values in keyInput.replace(with: values[0]) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .frame(minWidth: 44, minHeight: 44)
        }
    }

    private var modelField: some View {
        HStack {
            inputRow(creating ? "models.first" : "test.model") { title in
                let hint = creating ? "models.first.hint" : "models.name.hint"
                TextField(title, text: $modelName, prompt: Text(settingsText(hint)))
                    .focused($focusedField, equals: .model)
                    .submitLabel(.done)
                    .onSubmit { focusedField = nil }
                    .accessibilityIdentifier("settings-connection-model")
            }
            if let provider, !provider.models.isEmpty {
                Menu {
                    ForEach(provider.models, id: \.id) { model in
                        Button {
                            dismissKeyboard()
                            modelName = model.name
                        } label: {
                            if model.name == enteredModel {
                                Label(model.name, systemImage: "checkmark")
                            } else {
                                Text(verbatim: model.name)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(settingsText("test.choose"))
                .accessibilityIdentifier("settings-test-models")
            }
        }
    }

    private func changeDestination() {
        if hasInput { keyInput.replace(with: "") }
        invalidateTest()
    }

    private func invalidateTest() {
        testResult = nil
        testFailure = nil
    }

    @ViewBuilder
    private func display(_ result: ConnectionTestResult) -> some View {
        if result.status.code == 20000 {
            if let latency = result.latencyMs {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                    Text(settingsText("test.success"))
                    Spacer()
                    Text(settingsText("test.latency", Int64(latency)))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings-connection-latency")
                }
            } else {
                preconditionFailure("Successful connection test must contain latency")
            }
        } else {
            SettingsFailure(status: result.status) { startTest() }
        }
    }

    private func dismissKeyboard() {
        focusedField = nil
        keyInput.field?.resignFirstResponder()
    }

    private func startTest() {
        dismissKeyboard()
        invalidateTest()
        let end = beginRequest()
        probe = Task {
            defer {
                probe = nil
                end()
            }
            do {
                let result = try await store.testConnection(
                    providerID: provider?.id,
                    target: ChatTarget(baseUrl: baseURL, apiFormat: format, modelName: enteredModel),
                    key: keyInput.value
                )
                try Task.checkCancellation()
                testResult = result
            } catch is CancellationError {
                return
            } catch {
                testFailure = pageError(error)
            }
        }
    }

    private func save() async {
        dismissKeyboard()
        saving = true
        saveFailure = nil
        defer { saving = false }
        do {
            _ = try await store.saveConnection(
                id: provider?.id, name: enteredName, baseUrl: baseURL, apiFormat: format,
                firstModel: creating && !enteredModel.isEmpty ? enteredModel : nil, key: keyInput.value
            )
            keyInput.replace(with: "")
            dismiss()
        } catch {
            saveFailure = pageError(error)
        }
    }

    private enum ConnectionField: Hashable {
        case name, url, model
    }
}

struct SettingsModelEditor: View {
    @Environment(\.dismiss) private var dismiss
    let store: ProviderStore
    let providerID: String
    let model: ChatModel?
    @State private var name: String
    @State private var context: String
    @State private var maxOutput: String
    @State private var failure: Status?
    @FocusState private var focusedField: ModelField?

    private enum ModelField { case name, context, output }

    init(store: ProviderStore, providerID: String, model: ChatModel?) {
        self.store = store
        self.providerID = providerID
        self.model = model
        _name = State(initialValue: model?.name ?? "")
        _context = State(initialValue: model.map { String($0.contextWindow) } ?? "")
        _maxOutput = State(initialValue: model.map { String($0.maxOutput) } ?? "")
    }

    private var enteredName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var input: (context: Int32?, output: Int32?)? {
        let context = context.trimmingCharacters(in: .whitespacesAndNewlines)
        let output = maxOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        let contextWindow = Int32(context)
        let maxOutput = Int32(output)
        guard context.isEmpty || contextWindow?.signum() == 1,
              output.isEmpty || maxOutput?.signum() == 1 else { return nil }
        return (contextWindow, maxOutput)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model?.isBuiltin == true {
                        LabeledContent(settingsText("models.name"), value: name)
                    } else {
                        inputRow("models.name") { title in
                            TextField(title, text: $name, prompt: Text(settingsText("models.name.hint")))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focusedField, equals: .name)
                                .submitLabel(.next)
                                .onSubmit { focusedField = .context }
                                .accessibilityIdentifier("settings-model-name")
                        }
                    }
                }
                Section {
                    inputRow("models.context") { title in
                        TextField(title, text: $context, prompt: Text(settingsText(model?.isBuiltin == true ? "models.context.preset" : "models.context.default")))
                            .keyboardType(.numberPad)
                            .focused($focusedField, equals: .context)
                            .accessibilityIdentifier("settings-model-context")
                    }
                    if let model, model.isBuiltin {
                        LabeledContent(settingsText("models.output.title"), value: String(model.maxOutput))
                    } else {
                        inputRow("models.output.title") { title in
                            TextField(title, text: $maxOutput, prompt: Text(settingsText("models.output.default")))
                                .keyboardType(.numberPad)
                                .focused($focusedField, equals: .output)
                                .accessibilityIdentifier("settings-model-output")
                        }
                    }
                    if model?.fitsRag == false {
                        Text(verbatim: statusMessage(for: 40002)).foregroundStyle(.secondary)
                    }
                } header: {
                    Text(settingsText("models.limits.title"))
                } footer: {
                    if input == nil { Text(settingsText("models.limits.invalid")).foregroundStyle(.red) }
                }
                if let failure { SettingsFailure(status: failure) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(settingsText(model == nil ? "models.add" : "models.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(settingsText("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    let input = input
                    Button(settingsText("common.save")) {
                        if let input { save(input) }
                    }
                    .accessibilityIdentifier("settings-model-save")
                    .disabled(enteredName.isEmpty || input == nil)
                }
            }
            .safeAreaInset(edge: .bottom, alignment: .trailing) {
                if focusedField == .context || focusedField == .output {
                    Button { focusedField = nil } label: {
                        Label(pageText("action.done"), systemImage: "keyboard.chevron.compact.down")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .padding(.horizontal)
                }
            }
        }
    }

    private func save(_ input: (context: Int32?, output: Int32?)) {
        focusedField = nil
        failure = nil
        do {
            try store.saveModel(
                providerID: providerID, modelID: model?.id, name: enteredName,
                contextWindow: input.context, maxOutput: input.output
            )
            dismiss()
        } catch {
            failure = pageError(error)
        }
    }
}
