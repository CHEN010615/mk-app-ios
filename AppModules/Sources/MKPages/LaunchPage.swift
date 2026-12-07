import MKCore
import SwiftUI

public struct LaunchPage: View {
    public enum State {
        case opening
        case ready(Core)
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
        case let .ready(core):
            WorkspaceTabs(core: core, fileSource: fileSource, folderSource: folderSource)
        }
    }
}

private struct WorkspaceTabs: View {
    let core: Core
    let fileSource: (URL) -> any FileSource
    let folderSource: (URL) -> any FolderSource

    var body: some View {
        TabView {
            Tab(pageText("tab.documents"), systemImage: "doc.on.doc") {
                stack { DocumentsPage(core: core, fileSource: fileSource, folderSource: folderSource) }
            }.accessibilityIdentifier("home.documents")
            Tab(pageText("tab.libraries"), systemImage: "square.stack.3d.up") {
                stack { LibrariesPage(core: core) }
            }.accessibilityIdentifier("home.libraries")
            Tab(pageText("tab.search"), systemImage: "magnifyingglass") {
                stack { SearchPage(core: core) }
            }.accessibilityIdentifier("home.search")
            Tab(pageText("tab.chats"), systemImage: "bubble.left.and.bubble.right") {
                stack { ChatsPage(core: core) }
            }.accessibilityIdentifier("home.chats")
            Tab(pageText("tab.history"), systemImage: "clock") {
                stack { HistoryPage(core: core) }
            }.accessibilityIdentifier("home.history")
        }
        .tint(.primary)
    }

    private func stack<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content().toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        SettingsPage(core: core)
                    } label: {
                        Label(pageText("tab.settings"), systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("home.settings")
                }
            }
        }
    }
}

func pageText(_ key: String.LocalizationValue) -> String {
    String(localized: key, table: "Workspace", bundle: .module)
}
