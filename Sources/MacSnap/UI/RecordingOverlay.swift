import AppKit
import MacSnapCore

/// Floating pill-shaped overlay shown during active recording
public class RecordingOverlay: NSWindow {
    private var timeLabel: NSTextField!
    private var recordingDot: NSView!
    private var stopButton: NSButton!
    private var escapeMonitor: Any?
    private var pulseTimer: Timer?
    private var dotVisible = true

    public var onStop: (() -> Void)?

    public init() {
        let size = NSSize(width: 160, height: 40)
        guard let screen = NSScreen.main else {
            super.init(
                contentRect: .zero,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            return
        }

        let frame = NSRect(
            x: (screen.frame.width - size.width) / 2,
            y: screen.frame.maxY - size.height - 50,
            width: size.width,
            height: size.height
        )

        super.init(
            contentRect: frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )

        self.level = .floating
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isMovableByWindowBackground = true

        setupUI()
        setupEscapeMonitor()
        startPulse()
    }

    deinit {
        if let monitor = escapeMonitor {
            NSEvent.removeMonitor(monitor)
        }
        pulseTimer?.invalidate()
    }

    private func setupUI() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 160, height: 40))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        container.layer?.cornerRadius = 20

        // Recording dot
        recordingDot = NSView(frame: NSRect(x: 14, y: 13, width: 14, height: 14))
        recordingDot.wantsLayer = true
        recordingDot.layer?.backgroundColor = NSColor.systemRed.cgColor
        recordingDot.layer?.cornerRadius = 7
        container.addSubview(recordingDot)

        // Time label
        timeLabel = NSTextField(labelWithString: "00:00")
        timeLabel.frame = NSRect(x: 34, y: 9, width: 70, height: 22)
        timeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .medium)
        timeLabel.textColor = .white
        timeLabel.alignment = .left
        container.addSubview(timeLabel)

        // Stop button
        stopButton = NSButton(frame: NSRect(x: 118, y: 6, width: 28, height: 28))
        stopButton.bezelStyle = .circular
        stopButton.isBordered = false
        stopButton.wantsLayer = true
        stopButton.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.2).cgColor
        stopButton.layer?.cornerRadius = 14

        let stopIcon = NSView(frame: NSRect(x: 9, y: 9, width: 10, height: 10))
        stopIcon.wantsLayer = true
        stopIcon.layer?.backgroundColor = NSColor.white.cgColor
        stopIcon.layer?.cornerRadius = 2
        stopButton.addSubview(stopIcon)

        stopButton.target = self
        stopButton.action = #selector(stopClicked)
        container.addSubview(stopButton)

        self.contentView = container
    }

    private func setupEscapeMonitor() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // ESC
                self?.onStop?()
                return nil
            }
            return event
        }
    }

    private func startPulse() {
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.dotVisible.toggle()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                self.recordingDot.animator().alphaValue = self.dotVisible ? 1.0 : 0.3
            }
        }
    }

    @objc private func stopClicked() {
        onStop?()
    }

    public func updateDuration(_ seconds: TimeInterval) {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        timeLabel.stringValue = String(format: "%02d:%02d", minutes, secs)
    }

    public func dismiss() {
        pulseTimer?.invalidate()
        pulseTimer = nil
        if let monitor = escapeMonitor {
            NSEvent.removeMonitor(monitor)
            escapeMonitor = nil
        }
        orderOut(nil)
    }
}
