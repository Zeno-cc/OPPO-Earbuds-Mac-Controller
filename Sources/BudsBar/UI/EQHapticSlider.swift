import AppKit

/// A drag-local policy: suppress duplicates and fast ticks, never queue feedback.
struct EQSliderHapticFeedback {
    private var previousGain: Int8?
    private var lastFeedbackTime: TimeInterval?
    static let minimumInterval: TimeInterval = 0.05

    mutating func begin(at gain: Int8) {
        previousGain = gain
        lastFeedbackTime = nil
    }

    mutating func end() {
        previousGain = nil
        lastFeedbackTime = nil
    }

    mutating func feedback(for gain: Int8, at time: TimeInterval) -> NSHapticFeedbackManager.FeedbackPattern? {
        guard let previousGain, previousGain != gain else { return nil }
        self.previousGain = gain
        if let lastFeedbackTime, time - lastFeedbackTime < Self.minimumInterval { return nil }
        lastFeedbackTime = time
        // Alignment for each detent; generic distinguishes the neutral value.
        // AppKit owns intensity, hardware support and user preferences.
        return gain == 0 ? .generic : .alignment
    }
}

/// AppKit reports cancellation separately from mouse-up, even outside the track.
final class EQTrackingCell: NSSliderCell {
    var endedWithMouseUp = false

    override func stopTracking(last lastPoint: NSPoint, current stopPoint: NSPoint,
                               in controlView: NSView, mouseIsUp flag: Bool) {
        endedWithMouseUp = flag
        super.stopTracking(last: lastPoint, current: stopPoint, in: controlView, mouseIsUp: flag)
    }
}

/// Retain NSSlider's own tracking, keyboard and accessibility implementation.
final class EQHapticSlider: NSSlider {
    var beginInput: (() -> Void)?
    var released: ((Int) -> Void)?
    private var key: UInt16?
    private var gesture = EQGainGesture()

    func cancelInput() {
        key = nil
        gesture = EQGainGesture()
    }

    private func begin() {
        gesture.begin(Int8(doubleValue.rounded()))
        beginInput?()
    }

    private func finish() {
        if let direction = gesture.finish(), window?.isKeyWindow == true {
            released?(direction)
        }
        cancelInput()
    }

    override func keyDown(with event: NSEvent) {
        guard isEnabled, [123, 124, 125, 126, 115, 119, 116, 121].contains(event.keyCode)
        else { super.keyDown(with: event); return }
        if key != event.keyCode {
            key = event.keyCode
            begin()
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        super.keyUp(with: event)
        if key == event.keyCode { finish() }
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { cancelInput() }
        return resigned
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        cancelInput()
        super.viewWillMove(toWindow: newWindow)
        if let newWindow {
            NotificationCenter.default.addObserver(self, selector: #selector(lostFocus(_:)),
                name: NSWindow.didResignKeyNotification, object: newWindow)
        }
    }

    @objc private func lostFocus(_ note: Notification) { cancelInput() }

    private var isPointerTracking = false
    private var feedback = EQSliderHapticFeedback()

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { super.mouseDown(with: event); return }
        cancelInput()
        begin()
        (cell as? EQTrackingCell)?.endedWithMouseUp = false
        isPointerTracking = true
        feedback.begin(at: Int8(doubleValue.rounded()))
        defer {
            isPointerTracking = false
            feedback.end()
        }
        super.mouseDown(with: event)
        // NSSlider blocks through native tracking, including releases outside its bounds.
        if (cell as? EQTrackingCell)?.endedWithMouseUp == true { finish() }
        else { cancelInput() }
    }

    func didChangeGain(_ gain: Int8) {
        gesture.change(gain)
        // Keyboard, VoiceOver, clicks and programmatic curve loads are silent.
        guard isPointerTracking else { return }
        if NSApp.currentEvent?.type == .leftMouseDown {
            // A click on the track may jump to a new value before dragging starts.
            feedback.begin(at: gain)
            return
        }
        guard NSApp.currentEvent?.type == .leftMouseDragged,
              let pattern = feedback.feedback(for: gain, at: ProcessInfo.processInfo.systemUptime) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}
