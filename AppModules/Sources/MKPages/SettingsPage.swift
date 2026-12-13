import MKCore
import SwiftUI

struct SettingsPage: View {
    let core: Core
    @Binding var askOnLeft: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(settingsText("general.title")).font(.headline)
                VStack(alignment: .leading, spacing: 10) {
                    Text(settingsText("general.position"))
                    WorkspacePicker(title: settingsText("general.position"), selection: $askOnLeft, choices: [
                        (settingsText("general.left"), true),
                        (settingsText("general.right"), false)
                    ])
                    .accessibilityIdentifier("settings.ask-position")
                    Text(settingsText("general.position-detail"))
                        .foregroundStyle(.primary.opacity(0.6))
                        .font(.footnote)
                }
                Text(settingsText("models.title")).font(.headline).padding(.top, 8)
                NavigationLink {
                    SettingsProvidersPage(core: core)
                } label: {
                    settingsEntry(
                        title: "providers.title", detail: "providers.detail", icon: "server.rack"
                    )
                }
                .accessibilityIdentifier("settings-providers")

                NavigationLink {
                    SettingsEmbeddingPage(core: core)
                } label: {
                    settingsEntry(
                        title: "embedding.title", detail: "embedding.detail", icon: "cpu"
                    )
                }
                .accessibilityIdentifier("settings-embedding")

                Text(settingsText("about.title")).font(.headline).padding(.top, 8)
                HStack(spacing: 12) {
                    Text(settingsText("about.version"))
                    Spacer()
                    Text(verbatim: coreVersion()).accessibilityIdentifier("mkcore.version")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .padding(.top, 8)
            }
            .buttonStyle(.plain)
            .padding(20)
        }
        .navigationTitle(settingsText("title"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func settingsEntry(title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .light))
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(settingsText(title)).font(.headline)
                Text(settingsText(detail))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 48)
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.09)))
        .contentShape(.rect)
    }
}

func settingsText(_ key: String) -> String {
    String(localized: String.LocalizationValue(key), table: "Settings", bundle: .module)
}

func settingsText(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: settingsText(key), locale: Locale(identifier: "zh-Hans"), arguments: arguments)
}

struct SettingsFailure: View {
    let status: Status
    var retry: (() -> Void)?

    var body: some View {
        Text(verbatim: statusMessage(for: status.code))
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("settings-error")
        if status.retryable, let retry {
            Button(settingsText("common.retry"), action: retry)
        }
    }
}

func settingsIsPending(_ status: Status) -> Bool {
    status.code / 10_000 == 1
}

func settingsBytes(_ count: Int64) -> String {
    count.formatted(.byteCount(style: .file).locale(Locale(identifier: "zh-Hans")))
}
