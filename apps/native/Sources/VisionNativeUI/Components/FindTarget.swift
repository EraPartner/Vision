import SwiftUI
import VisionNativeCore

extension EnvironmentValues {
    /// Where the page's views offer themselves to the menu bar.
    @Entry var nativeCommandTargets: NativeCommandTargets?
}

extension View {
    /// Edit › Find (⌘F) puts the cursor in this search field while it is on screen.
    func findTarget(_ focused: FocusState<Bool>.Binding) -> some View {
        modifier(FindTargetModifier(focused: focused))
    }
}

private struct FindTargetModifier: ViewModifier {
    let focused: FocusState<Bool>.Binding
    @State private var id = UUID()
    @Environment(\.nativeCommandTargets) private var targets

    func body(content: Content) -> some View {
        content
            // A dialog counts itself as open right after its content appears, so ask a turn later.
            .task {
                guard !Task.isCancelled else { return }
                targets?.addFindTarget(id, level: VisionModalRegistry.shared.openCount) { focused.wrappedValue = true }
            }
            .onDisappear { targets?.removeFindTarget(id) }
    }
}
