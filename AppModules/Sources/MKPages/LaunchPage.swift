import SwiftUI

public struct LaunchPage: View {
    public enum State {
        case opening
        case ready(version: String)
        case failed(code: UInt32)
    }

    private let state: State

    public init(state: State) {
        self.state = state
    }

    public var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                switch state {
                case .opening:
                    ProgressView {
                        Text("launch.loading", bundle: .module)
                    }
                case let .ready(version):
                    Text("launch.core-version", bundle: .module)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(verbatim: version)
                        .font(.title2)
                        .accessibilityIdentifier("mkcore.version")
                case let .failed(code):
                    Text("launch.error", bundle: .module)
                    Text(verbatim: "E\(code)")
                        .monospaced()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding()
            .navigationTitle(Text("launch.title", bundle: .module))
        }
    }
}
