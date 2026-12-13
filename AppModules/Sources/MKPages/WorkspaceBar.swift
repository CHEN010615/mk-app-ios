import SwiftUI

struct WorkspacePicker<Choice: Hashable>: View {
    let title: String
    @Binding var selection: Choice
    let choices: [(String, Choice)]
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        if size.isAccessibilitySize {
            VStack(spacing: 4) {
                ForEach(choices, id: \.1) { name, value in
                    Button {
                        selection = value
                    } label: {
                        HStack {
                            Text(name)
                            Spacer()
                            if selection == value { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                        .font(.footnote)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(.quaternary, in: .rect(cornerRadius: 12))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == value ? .isSelected : [])
                }
            }
        } else {
            Picker(title, selection: $selection) {
                ForEach(choices, id: \.1) { name, value in
                    Text(name).tag(value)
                }
            }
            .pickerStyle(.segmented)
        }
    }
}

struct DismissKeyboardButton: View {
    @FocusState.Binding var focused: Bool

    var body: some View {
        if focused {
            Button {
                focused = false
            } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(pageText("action.done"))
            .toolbar(.hidden, for: .tabBar)
        }
    }
}

// 系统重选会弹回导航根页。仅拦截当前标签的轻点，拖动仍交给系统。
struct WorkspaceReselection: UIGestureRecognizerRepresentable {
    func makeCoordinator(converter: CoordinateSpaceConverter) -> WorkspaceTabGestureDelegate { .init() }

    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer()
        tap.delegate = context.coordinator
        return tap
    }
}

// TabView 处理点按、拖动与玻璃动效。仅补充尚未越过分界线的短甩。
struct WorkspaceFlick: UIGestureRecognizerRepresentable {
    @Binding var selection: WorkspaceTab

    func makeCoordinator(converter: CoordinateSpaceConverter) -> WorkspaceTabGestureDelegate { .init() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.cancelsTouchesInView = false
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.state == .began || pan.state == .changed {
            context.coordinator.lastMove = CACurrentMediaTime()
        }
        guard pan.state == .ended, let bar = context.coordinator.bar,
              let source = context.coordinator.source else { return }
        let dx = pan.translation(in: bar).x
        let speed = pan.velocity(in: bar).x
        // 手指停住后松开，UIKit 仍可能给出上一段移动的速度。
        guard CACurrentMediaTime() - context.coordinator.lastMove < 0.1,
              abs(dx) < source.bounds.width / 2, abs(speed) > 150 else { return }
        var point = pan.location(in: bar)
        let limit = source.bounds.width / 4
        point.x += min(max(speed * 0.08, -limit), limit)
        guard let target = bar.hitTest(point, with: nil) as? UIControl, target !== source,
              let tab = WorkspaceTab.allCases.first(where: { $0.title == target.accessibilityLabel }) else { return }
        // 等系统处理完本次松手，再选中惯性落点。
        Task { @MainActor in selection = tab }
    }
}

@MainActor final class WorkspaceTabGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    var lastMove: CFTimeInterval = 0
    weak var bar: UITabBar?
    weak var source: UIControl?

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let control = touch.view as? UIControl else { return false }
        var parent = control.superview
        while let view = parent {
            if let tabBar = view as? UITabBar {
                bar = tabBar
                if gestureRecognizer is UITapGestureRecognizer { return control.isSelected }
                source = control
                return true
            }
            parent = view.superview
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        // 只让底栏内部手势等待轻点判定，惯性滑动仍能从按下时开始跟踪。
        guard gestureRecognizer is UITapGestureRecognizer, let bar, let view = other.view else { return false }
        return view.isDescendant(of: bar)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIPanGestureRecognizer
    }
}
