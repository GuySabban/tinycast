@MainActor
protocol PasteboardCaptureControlling: AnyObject {
    func pauseCapture()
    func resumeCapture()
    func prepareForTinycastPasteboardMutation()
    func synchronizeAfterTinycastPasteboardMutation(changeCount: Int)
}
