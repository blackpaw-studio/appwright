/// Waits for UIKit to have nothing presented or on its way down. iOS drops a sheet that starts while another is still
/// going, so whatever presents one right after a dismissal (a screen pushed under a closing sheet, a pane changing place)
/// waits here first.
public enum PresentationIdle {
    /// One pause, about 30 ms.
    public static let pauseLength = Duration.milliseconds(30)
    /// With `pauseLength`, about five seconds. The limit only covers something else staying up.
    public static let maxPauses = 170

    @MainActor
    public static func pause() async { try? await Task.sleep(for: pauseLength) }

    /// Returns once `isPresentingAnything` is false, `isNeeded` is, the task is cancelled, or the limit is reached.
    /// Callers read their state again afterwards: it is not the state they started with.
    @MainActor
    public static func wait(while isNeeded: () -> Bool = { true }, isPresentingAnything: () -> Bool,
                            pause: () async -> Void = PresentationIdle.pause) async {
        for _ in 0..<maxPauses {
            guard !Task.isCancelled, isNeeded(), isPresentingAnything() else { return }
            await pause()
        }
    }
}
