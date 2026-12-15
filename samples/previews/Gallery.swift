import SwiftUI
import UIKit

// Live previews spike sample. Each preview prints a `PREVIEW-E2E` marker once it is on screen; sim-preview-e2e.sh checks it.
// #Preview("Not a preview") { Text("comment") }

private struct Card: View {
    let title: String
    var body: some View {
        Text(title).font(.largeTitle.bold()).padding(40).background(.teal, in: .rect(cornerRadius: 20))
            .onAppear { print("PREVIEW-E2E card \(title)") }
    }
}

final class BadgeLabel: UILabel {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { print("PREVIEW-E2E badge \(text ?? "")") }
    }
}

#Preview("Private card") {
    Card(title: "private")
}

@available(iOS 17, *)
#Preview {
    let title = "unnamed"
    VStack {
        Card(title: title)
        Text("}")
    }
}

#Preview("Counter", traits: .sizeThatFitsLayout) {
    @Previewable @State var count = 0
    @Previewable @State var names: [String] = [
        "one",
        "two",
    ]
    let label = "count \(count) of \(names.count)"
    Text(label).font(.largeTitle)
        .task { count = 7; names.append("three") }
        .onChange(of: label) { _, new in print("PREVIEW-E2E counter \(new)") }
}

#Preview("UIKit view") {
    let label = BadgeLabel()
    label.text = "uikit view"
    label.textAlignment = .center
    label.font = .preferredFont(forTextStyle: .largeTitle)
    return label
}

#Preview("UIKit controller") {
    let controller = UINavigationController(rootViewController: UIViewController())
    let label = BadgeLabel(frame: CGRect(x: 40, y: 200, width: 300, height: 60))
    label.text = "uikit controller"
    controller.topViewController?.title = "Controller"
    controller.topViewController?.view.addSubview(label)
    return controller
}

#Preview("Field") {
    @Previewable @State var text = ""
    @Previewable @FocusState var isFocused: Bool
    Form {
        TextField("Type here", text: $text).focused($isFocused)
        Text("typed: \(text)")
    }
    .onAppear { print("PREVIEW-E2E field"); isFocused = true }
    .onChange(of: text) { print("PREVIEW-E2E typed \(text)") }
}

/// The whole scene's size, safe area included.
private func layoutText(_ proxy: GeometryProxy) -> String {
    let insets = proxy.safeAreaInsets
    let width = proxy.size.width + insets.leading + insets.trailing, height = proxy.size.height + insets.top + insets.bottom
    return "\(Int(width.rounded()))x\(Int(height.rounded())) safe \(Int(insets.top.rounded())) \(Int(insets.bottom.rounded()))"
}

#Preview("Layout") {
    @Previewable @Environment(\.colorScheme) var scheme
    @Previewable @State var taps = 0
    @Previewable @State var text = ""
    VStack(spacing: 20) {
        Button { taps += 1; print("PREVIEW-E2E tapped \(taps)") } label: {
            Text("Tap \(taps)").frame(width: 160, height: 60)
        }
        .buttonStyle(.borderedProminent)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { print("PREVIEW-E2E button \(Int($0.midX)) \(Int($0.midY))") }
        TextField("Type here", text: $text)
            .textFieldStyle(.roundedBorder).frame(width: 200)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { print("PREVIEW-E2E textfield \(Int($0.midX)) \(Int($0.midY))") }
            .onChange(of: text) { print("PREVIEW-E2E typed \(text)") }
        Spacer()
    }
    .padding(.top, 20)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
        GeometryReader { proxy in
            Color.yellow.opacity(0.3)
                .onChange(of: layoutText(proxy), initial: true) { _, new in
                    print("PREVIEW-E2E layout \(new)")
                }
        }
    }
    .border(.red)
    .onChange(of: scheme, initial: true) { _, new in print("PREVIEW-E2E scheme \(new == .dark ? "dark" : "light")") }
}
