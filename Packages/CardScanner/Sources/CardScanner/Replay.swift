import CoreImage

extension CardRecognizer {
    /// What this version answers for the one frame that was saved of a scan, as if the camera went on showing it. `cardtool photos` and the app
    /// ask in the same way. That can't be compared with what was answered then, which saw many frames, but with another version's replay.
    ///
    /// Gives `.none` when it doesn't decide.
    public func replay(_ frame: CIImage) throws -> (event: ScanTracker.Event, result: FrameResult) {
        let result = try recognize(frame: frame)
        var tracker = ScanTracker()
        for _ in 0..<15 {
            switch tracker.feed(result, numberOnly: index?.numberOnly ?? [:], setSizes: index?.setSizes ?? [], barePrinted: index?.barePrinted ?? [], now: 0) {
            case .none, .abandoned: continue
            case let event: return (event, result)
            }
        }
        return (.none, result)
    }
}
