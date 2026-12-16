import MKCore
#if MK_REAL_CORE
import MKRealCoreAdapters
#else
import MKCoreAdapters
#endif
import SwiftUI

public struct LaunchPage: View {
    public enum State {
        case opening
        case ready(Core, ProviderStore)
        case configurationFailed(Status, retry: @MainActor () -> Void)
        case failed(code: UInt32)
    }

    let state: State
    let fileSource: (URL) -> any FileSource
    let folderSource: (URL) -> any FolderSource

    public init(
        state: State,
        fileSource: @escaping (URL) -> any FileSource,
        folderSource: @escaping (URL) -> any FolderSource
    ) {
        self.state = state
        self.fileSource = fileSource
        self.folderSource = folderSource
    }

    public var body: some View {
        switch state {
        case .opening:
            ProgressView { Text("launch.loading", bundle: .module) }
        case let .failed(code):
            ContentUnavailableView {
                Label { Text("launch.error", bundle: .module) } icon: { Image(systemName: "exclamationmark.circle") }
            } description: {
                Text(verbatim: statusMessage(for: code))
            }
        case let .configurationFailed(status, retry):
            ContentUnavailableView {
                Label(settingsText("provider.load-error"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: statusMessage(for: status.code))
            } actions: {
                Button(settingsText("provider.reload"), action: retry)
            }
        case let .ready(core, providers):
            WorkspaceTabs(core: core, fileSource: fileSource, folderSource: folderSource)
                .environment(providers)
        }
    }
}

enum WorkspaceTab: String, CaseIterable {
    case collection, history, settings, ask

    var title: String {
        switch self {
        case .collection: pageText("tab.collection")
        case .history: pageText("tab.history")
        case .settings: pageText("tab.settings")
        case .ask: pageText("tab.ask")
        }
    }

    var symbol: String {
        switch self {
        case .collection: "books.vertical"
        case .history: "clock"
        case .settings: "gearshape"
        case .ask: "bubble.left.and.bubble.right"
        }
    }
}

private struct WorkspaceTabs: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var selection = WorkspaceTab.ask
    @AppStorage("workspace.askOnLeft") private var askOnLeft = false
    let core: Core
    let fileSource: (URL) -> any FileSource
    let folderSource: (URL) -> any FolderSource

    // iOS 27 直接把末项移到首位会串用图标。保留问答的索引，只翻转底栏并反排其余三项。
    private var tabs: [WorkspaceTab] {
        askOnLeft ? [.settings, .history, .collection, .ask] : WorkspaceTab.allCases
    }

    private var askColor: Color {
        colorScheme == .dark
            ? Color(red: 0.57, green: 0.75, blue: 0.88)
            : Color(red: 0.22, green: 0.40, blue: 0.54)
    }

    var body: some View {
        TabView(selection: $selection) {
            ForEach(tabs, id: \.self) { tab in
                Tab(value: tab) {
                    NavigationStack {
                        switch tab {
                        case .collection:
                            CollectionPage(core: core, fileSource: fileSource, folderSource: folderSource)
                        case .history:
                            HistoryPage(core: core)
                        case .settings:
                            SettingsPage(core: core, askOnLeft: $askOnLeft)
                        case .ask:
                            AskPage(core: core)
                        }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                } label: {
                    Label {
                        Text(tab.title)
                    } icon: {
                        if tab == .ask {
                            Image(systemName: tab.symbol).symbolRenderingMode(.palette).foregroundStyle(askColor)
                        } else {
                            Image(systemName: tab.symbol)
                        }
                    }
                    .environment(\.symbolVariants, selection == tab ? .fill : .none)
                }
                .accessibilityIdentifier("home.\(tab.rawValue)")
            }
        }
        .tabBarMinimizeBehavior(.never)
        .gesture(WorkspaceReselection())
        .gesture(WorkspaceFlick(selection: $selection))
        .tint(.primary)
        .environment(\.layoutDirection, askOnLeft ? .rightToLeft : .leftToRight)
    }
}

func pageText(_ key: String.LocalizationValue) -> String {
    String(localized: key, table: "Workspace", bundle: .module)
}
