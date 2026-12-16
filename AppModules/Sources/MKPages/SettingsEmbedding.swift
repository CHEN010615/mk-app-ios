import MKCore
#if MK_REAL_CORE
import MKRealCoreAdapters
#else
import MKCoreAdapters
#endif
import SwiftUI

struct SettingsEmbeddingPage: View {
    let core: Core
    @State private var models: [EmbeddingModelInfo]?
    @State private var jobs: [JobInfo] = []
    @State private var failure: Status?
    @State private var actionFailure: Status?
    @State private var working = false
    @State private var confirmingSwitch = false
    @State private var switchRequest: ModelSwitchRequest?
    @State private var loadRequest = 0

    var body: some View {
        List {
            if let models {
                Section(settingsText("embedding.catalog")) {
                    ForEach(models, id: \.id) { model in
                        modelRow(model)
                    }
                }
                if !jobs.isEmpty {
                    Section(settingsText("embedding.tasks")) {
                        ForEach(jobs, id: \.id) { job in
                            SettingsModelJobRow(service: core.jobs(), job: job) {
                                await load()
                            }
                        }
                    }
                }
            } else if failure == nil {
                ProgressView()
            }
            if let failure { SettingsFailure(status: failure) { Task { await load() } } }
            if let actionFailure { SettingsFailure(status: actionFailure) }
        }
        .navigationTitle(settingsText("embedding.title"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            settingsText("embedding.switch.title"),
            isPresented: $confirmingSwitch,
            presenting: switchRequest
        ) { request in
            Button(settingsText("common.cancel"), role: .cancel) {}
            Button(settingsText("common.continue")) { Task { await startSwitch(id: request.model.id) } }
                .accessibilityIdentifier("settings-switch-confirm")
        } message: { request in
            Text(settingsText(
                "embedding.switch.estimate",
                request.model.name,
                settingsBytes(request.estimate.downloadBytes),
                settingsBytes(request.estimate.extraStorageBytes),
                Int64(request.estimate.docsToEmbed)
            ))
        }
        .task { await observe() }
        .refreshable { await load() }
    }

    private func modelRow(_ model: EmbeddingModelInfo) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: model.name).font(.headline)
                Spacer()
                if model.isCurrent {
                    Label(settingsText("embedding.current"), systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(settingsText("embedding.dimensions", Int64(model.dimensions)))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            downloadStatus(model.download)
            if model.isCurrent {
                if model.download.status.code == 10000 || model.download.status.retryable {
                    Button(model.download.status.retryable
                        ? settingsText("common.retry")
                        : settingsText("embedding.download", settingsBytes(model.downloadSize))) {
                        Task { await downloadCurrent() }
                    }
                    .accessibilityIdentifier("settings-download-current")
                    .disabled(working || currentDownloadIsQueued(model.id))
                }
            } else {
                Button(settingsText("embedding.switch.action")) { Task { await prepareSwitch(to: model) } }
                    .accessibilityIdentifier("settings-switch-model-" + model.id)
                    .disabled(working || switchInProgress)
            }
        }
        .padding(.vertical, 3)
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    private func downloadStatus(_ download: DownloadState) -> some View {
        switch download.status.code {
        case 10000:
            Text(settingsText("embedding.not-downloaded")).font(.subheadline).foregroundStyle(.secondary)
        case 10200:
            if let done = download.doneBytes, let total = download.totalBytes {
                SettingsProgress(done: done, total: total, unit: .bytes)
            } else {
                preconditionFailure("Running model download must have byte progress")
            }
        case 20000:
            Text(settingsText("embedding.downloaded")).font(.subheadline).foregroundStyle(.secondary)
        default:
            Text(verbatim: statusMessage(for: download.status.code))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var switchInProgress: Bool {
        jobs.contains { job in
            if case .switchModel = job.kind { return settingsIsPending(job.state.status) }
            return false
        }
    }

    private func currentDownloadIsQueued(_ id: String) -> Bool {
        jobs.contains { job in
            if case let .downloadModel(modelID) = job.kind {
                return modelID == id && settingsIsPending(job.state.status)
            }
            return false
        }
    }

    private func observe() async {
        let changes = core.watchChanges().events()
        await load()
        do {
            for try await change in changes {
                if change == .embeddingModels || change == .jobs { await load() }
            }
        } catch {
            failure = pageError(error)
        }
    }

    private func load() async {
        loadRequest += 1
        let current = loadRequest
        do {
            let newModels = try await core.embeddingModels().listModels()
            let newJobs = try await core.jobs().listJobs()
            try Task.checkCancellation()
            guard current == loadRequest else { return }
            models = newModels
            jobs = newJobs.filter { job in
                switch job.kind {
                case .downloadModel, .switchModel: true
                default: false
                }
            }
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            guard current == loadRequest else { return }
            failure = pageError(error)
        }
    }

    private func downloadCurrent() async {
        working = true
        actionFailure = nil
        defer { working = false }
        do {
            _ = try await core.embeddingModels().downloadCurrent()
            await load()
        } catch {
            actionFailure = pageError(error)
        }
    }

    private func prepareSwitch(to model: EmbeddingModelInfo) async {
        working = true
        actionFailure = nil
        defer { working = false }
        do {
            let estimate = try await core.embeddingModels().estimateSwitch(id: model.id)
            switchRequest = ModelSwitchRequest(model: model, estimate: estimate)
            confirmingSwitch = true
        } catch {
            actionFailure = pageError(error)
        }
    }

    private func startSwitch(id: String) async {
        working = true
        actionFailure = nil
        defer { working = false }
        do {
            _ = try await core.embeddingModels().switchModel(id: id)
            await load()
        } catch {
            actionFailure = pageError(error)
        }
    }

    private struct ModelSwitchRequest {
        let model: EmbeddingModelInfo
        let estimate: SwitchEstimate
    }
}

private struct SettingsModelJobRow: View {
    let service: JobService
    let job: JobInfo
    let onDismiss: () async -> Void
    @State private var status: Status?
    @State private var progress: JobProgress?
    @State private var failure: Status?
    @State private var cancelling = false
    @State private var dismissing = false

    private var currentStatus: Status { status ?? job.state.status }
    private var currentProgress: JobProgress { progress ?? job.progress }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(settingsText(title)).font(.headline)
            Text(verbatim: statusMessage(for: currentStatus.code))
                .accessibilityIdentifier(title == "embedding.switch-job" ? "settings-switch-status" : "settings-download-status")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if settingsIsPending(currentStatus) {
                SettingsProgress(done: currentProgress.done, total: currentProgress.total, unit: currentProgress.unit)
                if let remaining = currentProgress.etaSeconds {
                    Text(settingsText("embedding.eta", Int64(remaining)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button(settingsText("embedding.cancel-job"), role: .destructive) {
                    Task { await cancel() }
                }
                .disabled(cancelling)
            } else {
                Button(settingsText("embedding.dismiss-job")) { Task { await dismissJob() } }
                    .disabled(dismissing)
            }
            if let failure { SettingsFailure(status: failure) }
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 3)
        .task(id: job.id) { await observe() }
    }

    private var title: String {
        switch job.kind {
        case .downloadModel: "embedding.download-job"
        case .switchModel: "embedding.switch-job"
        default: preconditionFailure("Embedding settings display model jobs")
        }
    }

    private func observe() async {
        do {
            for try await event in service.watchJob(id: job.id).events() {
                switch event {
                case let .stateChanged(state): status = state.status
                case let .progressChanged(progress): self.progress = progress
                default: break
                }
            }
        } catch {
            failure = pageError(error)
        }
    }

    private func cancel() async {
        cancelling = true
        failure = nil
        defer { cancelling = false }
        do {
            try await service.cancelJob(id: job.id)
        } catch {
            failure = pageError(error)
        }
    }

    private func dismissJob() async {
        dismissing = true
        failure = nil
        defer { dismissing = false }
        do {
            try await service.dismissJob(id: job.id)
            await onDismiss()
        } catch {
            failure = pageError(error)
        }
    }
}

private struct SettingsProgress: View {
    let done: Int64
    let total: Int64
    let unit: ProgressUnit

    var body: some View {
        if total > 0 {
            ProgressView(value: Double(done), total: Double(total)) {
                Text(progressLabel)
                    .font(.footnote.monospacedDigit())
            }
        } else {
            ProgressView()
        }
    }

    private var progressLabel: String {
        switch unit {
        case .bytes: settingsText("embedding.progress.bytes", settingsBytes(done), settingsBytes(total))
        case .chunks: settingsText("embedding.progress.chunks", done, total)
        default: settingsText("embedding.progress.count", done, total)
        }
    }
}
