import MKCore

public final class ForegroundOnlyScheduler: BackgroundScheduler {
    public init() {}

    // iOS v1 pauses import and embedding while the app is in the background.
    public func requestRun(work: BackgroundWork) throws {}
    public func cancel(work: BackgroundWork) throws {}
}
