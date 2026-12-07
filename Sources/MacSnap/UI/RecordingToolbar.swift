import AppKit
import MacSnapCore

final class RecordingToolbarPanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

public final class RecordingToolbar: NSObject, NSMenuDelegate {
    public var onRecord: ((RecordingMode) -> Void)?
    public var onCancel: (() -> Void)?
    public var onModeChange: ((RecordingMode) -> Void)?

    public var mode: RecordingMode { selectedMode }

    private let panel: RecordingToolbarPanel
    private var modeButtons: [RecordingMode: NSButton] = [:]
    private let optionsButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private var selectedMode: RecordingMode

    public override init() {
        selectedMode = ConfigManager.shared.config.recording.mode
        panel = RecordingToolbarPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        configurePanel()
        buildContent()
        selectMode(selectedMode)
    }

    public func show() {
        guard let screen = screenAtCursor() else { return }
        let size = panel.frame.size
        let origin = NSPoint(
            x: screen.visibleFrame.midX - size.width / 2,
            y: screen.visibleFrame.minY + 48
        )
        panel.setFrameOrigin(origin)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    public func focus() {
        panel.makeKeyAndOrderFront(nil)
    }

    public func dismiss() {
        panel.orderOut(nil)
    }

    private func configurePanel() {
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.onCancel = { [weak self] in self?.cancel() }
    }

    private func buildContent() {
        let background = NSVisualEffectView(frame: panel.contentLayoutRect)
        background.material = .hudWindow
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 12
        background.layer?.masksToBounds = true
        background.autoresizingMask = [.width, .height]

        let closeButton = iconButton(symbol: "xmark.circle.fill", label: "Close", action: #selector(cancelClicked))
        closeButton.contentTintColor = .secondaryLabelColor

        let modes: [(RecordingMode, String, String)] = [
            (.fullScreen, "rectangle.inset.filled", "Full Screen"),
            (.window, "macwindow", "Window"),
            (.area, "rectangle.dashed", "Area")
        ]
        let modeViews: [NSView] = modes.map { mode, symbol, title in
            let button = modeButton(symbol: symbol, title: title)
            button.tag = RecordingMode.allCases.firstIndex(of: mode) ?? 0
            modeButtons[mode] = button
            return button
        }

        optionsButton.bezelStyle = .rounded
        optionsButton.isBordered = false
        optionsButton.font = .systemFont(ofSize: 12)
        optionsButton.controlSize = .small
        optionsButton.menu = NSMenu()
        optionsButton.menu?.delegate = self
        optionsButton.menu?.addItem(withTitle: "Options", action: nil, keyEquivalent: "")
        optionsButton.setAccessibilityLabel("Recording options")
        refreshOptionsTitle()

        let recordButton = NSButton(title: "Record", target: self, action: #selector(recordClicked))
        recordButton.bezelStyle = .rounded
        recordButton.controlSize = .regular
        recordButton.keyEquivalent = "\r"

        let stack = NSStackView(views: [closeButton, separator()] + modeViews + [separator(), optionsButton, recordButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
        stack.setCustomSpacing(10, after: closeButton)
        stack.setCustomSpacing(4, after: optionsButton)
        stack.translatesAutoresizingMaskIntoConstraints = false

        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor)
        ])
        panel.contentView = background
        background.layoutSubtreeIfNeeded()
        let fitting = stack.fittingSize
        panel.setContentSize(NSSize(width: fitting.width, height: max(fitting.height, ModeTileButton.height + 12)))
    }

    private func iconButton(symbol: String, label: String, action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        let button = NSButton(image: image ?? NSImage(), target: self, action: action)
        button.isBordered = false
        button.toolTip = label
        return button
    }

    private func modeButton(symbol: String, title: String) -> NSButton {
        let button = ModeTileButton(symbol: symbol, title: title)
        button.target = self
        button.action = #selector(modeClicked(_:))
        return button
    }

    private func separator() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return line
    }

    private func selectMode(_ mode: RecordingMode) {
        selectedMode = mode
        for (buttonMode, button) in modeButtons {
            let selected = buttonMode == mode
            button.state = selected ? .on : .off
            (button as? ModeTileButton)?.isSelectedTile = selected
        }
    }

    private func refreshOptionsTitle() {
        let recording = ConfigManager.shared.config.recording
        let symbol = recording.usesMicrophone ? "mic.fill" : "mic.slash"
        let item = optionsButton.menu?.items.first
        item?.title = "Options"
        item?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        optionsButton.toolTip = microphoneSummary(recording)
    }

    private func microphoneSummary(_ recording: RecordingConfig) -> String {
        guard let id = recording.microphoneID else { return "Microphone: None" }
        if id == RecordingConfig.systemDefaultMicrophone {
            return "Microphone: System Default"
        }
        return "Microphone: \(recording.microphoneName ?? "Selected")"
    }

    // MARK: - Options menu

    public func menuNeedsUpdate(_ menu: NSMenu) {
        let recording = ConfigManager.shared.config.recording
        menu.removeAllItems()
        menu.addItem(withTitle: "Options", action: nil, keyEquivalent: "")

        menu.addItem(header("Microphone"))
        menu.addItem(choice("None", checked: recording.microphoneID == nil, action: #selector(selectMicrophone(_:)), value: nil))

        let defaultName = AudioInputDevices.systemDefault()?.name
        let defaultTitle = defaultName.map { "System Default (\($0))" } ?? "System Default"
        menu.addItem(choice(
            defaultTitle,
            checked: recording.microphoneID == RecordingConfig.systemDefaultMicrophone,
            action: #selector(selectMicrophone(_:)),
            value: RecordingConfig.systemDefaultMicrophone
        ))

        let devices = AudioInputDevices.available()
        for device in devices {
            let item = choice(device.name, checked: recording.microphoneID == device.id, action: #selector(selectMicrophone(_:)), value: device.id)
            menu.addItem(item)
        }
        if let id = recording.microphoneID,
           id != RecordingConfig.systemDefaultMicrophone,
           !devices.contains(where: { $0.id == id }) {
            let name = recording.microphoneName ?? "Saved microphone"
            let item = choice("\(name) (not connected, uses System Default)", checked: true, action: nil, value: id)
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())
        menu.addItem(header("Audio"))
        menu.addItem(choice("Record System Audio", checked: recording.systemAudio, action: #selector(toggleSystemAudio), value: nil))

        menu.addItem(.separator())
        menu.addItem(header("Options"))
        menu.addItem(choice("Show Mouse Pointer", checked: recording.showCursor, action: #selector(toggleCursor), value: nil))

        menu.addItem(.separator())
        menu.addItem(header("Frame Rate"))
        for fps in [30, 60] {
            menu.addItem(choice("\(fps) fps", checked: recording.frameRate == fps, action: #selector(selectFrameRate(_:)), value: String(fps)))
        }

        menu.addItem(.separator())
        menu.addItem(header("Quality"))
        for quality in RecordingQuality.allCases {
            menu.addItem(choice(quality.displayName, checked: recording.quality == quality, action: #selector(selectQuality(_:)), value: quality.rawValue))
        }

        menu.addItem(.separator())
        menu.addItem(header("Format"))
        for format in RecordingFormat.allCases {
            menu.addItem(choice(format.displayName, checked: recording.format == format, action: #selector(selectFormat(_:)), value: format.rawValue))
        }
        refreshOptionsTitle()
    }

    private func header(_ title: String) -> NSMenuItem {
        if #available(macOS 14.0, *) {
            return NSMenuItem.sectionHeader(title: title)
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func choice(_ title: String, checked: Bool, action: Selector?, value: String?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = checked ? .on : .off
        item.representedObject = value
        return item
    }

    @objc private func selectMicrophone(_ sender: NSMenuItem) {
        let id = sender.representedObject as? String
        let name = id == nil || id == RecordingConfig.systemDefaultMicrophone ? nil : sender.title
        var recording = ConfigManager.shared.config.recording
        recording.microphoneID = id
        recording.microphoneName = name
        ConfigManager.shared.update(\.recording, to: recording)
        refreshOptionsTitle()
    }

    @objc private func toggleSystemAudio() {
        ConfigManager.shared.update(\.recording.systemAudio, to: !ConfigManager.shared.config.recording.systemAudio)
    }

    @objc private func toggleCursor() {
        ConfigManager.shared.update(\.recording.showCursor, to: !ConfigManager.shared.config.recording.showCursor)
    }

    @objc private func selectFrameRate(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let fps = Int(value) else { return }
        ConfigManager.shared.update(\.recording.frameRate, to: fps)
    }

    @objc private func selectQuality(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let quality = RecordingQuality(rawValue: value) else { return }
        ConfigManager.shared.update(\.recording.quality, to: quality)
    }

    @objc private func selectFormat(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let format = RecordingFormat(rawValue: value) else { return }
        ConfigManager.shared.update(\.recording.format, to: format)
    }

    // MARK: - Actions

    @objc private func modeClicked(_ sender: NSButton) {
        let mode = RecordingMode.allCases[sender.tag]
        guard mode != selectedMode else {
            selectMode(mode)
            return
        }
        selectMode(mode)
        ConfigManager.shared.update(\.recording.mode, to: mode)
        onModeChange?(mode)
    }

    @objc private func recordClicked() {
        dismiss()
        onRecord?(selectedMode)
    }

    @objc private func cancelClicked() {
        cancel()
    }

    private func cancel() {
        dismiss()
        onCancel?()
    }

    private func screenAtCursor() -> NSScreen? {
        let location = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(location) } ?? NSScreen.main
    }
}

final class ModeTileButton: NSButton {
    static let height: CGFloat = 30
    private let iconView = NSImageView()

    var isSelectedTile = false {
        didSet { updateAppearance() }
    }

    init(symbol: String, title: String) {
        super.init(frame: .zero)
        self.title = ""
        setButtonType(.pushOnPushOff)
        isBordered = false
        imagePosition = .noImage
        wantsLayer = true
        layer?.cornerRadius = 7
        setAccessibilityLabel(title)
        toolTip = title

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .regular))
        iconView.imageScaling = .scaleNone
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 38),
            heightAnchor.constraint(equalToConstant: Self.height),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        return frame.contains(point) ? self : nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        iconView.contentTintColor = isSelectedTile ? .labelColor : .secondaryLabelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isSelectedTile
                ? NSColor.labelColor.withAlphaComponent(0.14).cgColor
                : NSColor.clear.cgColor
        }
    }
}
