import AppKit
import MacSnapCore
import UserNotifications

/// Main application delegate for MacSnap
public class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarController: MenuBarController!
    private var preferencesWindow: NSWindow?
    private var areaSelectorWindow: AreaSelectorWindow?
    private var windowPicker: WindowPickerController?
    private var timedCaptureOverlay: TimedCaptureOverlay?
    private var capturePreviewWindow: CapturePreviewWindow?

    // Capture state - prevents multiple simultaneous captures
    private var isCaptureInProgress = false
    private var pendingScreenCaptureRequest = false
    private var didRequestScreenCapturePermissionThisLaunch = false

    // Recording state
    private var recordingOverlay: RecordingOverlay?
    private var recordingToolbar: RecordingToolbar?
    private var recordingAreaSelector: AreaSelectorWindow?
    private var isRecordingInProgress = false

    // Permission monitoring
    private var permissionCheckTimer: Timer?
    private var accessibilityPermissionGranted = false

    // File editing state
    private var directoryMonitor: DispatchSourceFileSystemObject?
    private var editingFileURL: URL?
    private var debounceTimer: Timer?

    /// Check if running as a proper app bundle (required for UserNotifications)
    private var isRunningInBundle: Bool {
        return Bundle.main.bundleIdentifier != nil
    }

    // MARK: - Application Lifecycle

    public func applicationDidFinishLaunching(_ notification: Notification) {
        Logger.info("Application starting...")

        // Setup menu bar
        menuBarController = MenuBarController()
        menuBarController.appDelegate = self
        menuBarController.setup()

        // Ensure output directory exists
        do {
            try ConfigManager.shared.ensureOutputDirectoryExists()
        } catch {
            Logger.warning("Could not create output directory: \(error.localizedDescription)")
        }

        // Check permissions FIRST (shows welcome dialog on first launch)
        // This must happen before setupHotkeys() to avoid duplicate permission prompts
        checkPermissions()

        // Register hotkeys AFTER permissions are handled
        setupHotkeys()

        // Listen for config changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(configDidChange),
            name: ConfigManager.configDidChangeNotification,
            object: nil
        )

        // Restore the login item if the user wants it but macOS lost it
        LoginItemManager.shared.reconcile()

        Logger.info("Application ready")
    }

    public func applicationDidBecomeActive(_ notification: Notification) {
        guard pendingScreenCaptureRequest,
              !didRequestScreenCapturePermissionThisLaunch,
              !CaptureEngine.shared.hasScreenCapturePermission()
        else {
            return
        }

        didRequestScreenCapturePermissionThisLaunch = true
        pendingScreenCaptureRequest = false

        Logger.info("Requesting screen capture permission (app active)")
        CaptureEngine.shared.requestScreenCapturePermission()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        permissionCheckTimer?.invalidate()
        permissionCheckTimer = nil
        stopWatchingDirectory()
        HotkeyManager.shared.unregisterAll()
    }

    /// Called when user tries to open the app while it's already running
    /// (e.g., clicking the app icon in Finder, Spotlight, or Dock)
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Open preferences when user tries to re-open the app
        showPreferences()
        return true
    }

    // MARK: - Permissions

    private func checkPermissions() {
        // Check initial accessibility state
        accessibilityPermissionGranted = HotkeyManager.shared.hasAccessibilityPermission()

        // Request accessibility permission (only once)
        if !accessibilityPermissionGranted {
            HotkeyManager.shared.requestAccessibilityPermission()
            // Start monitoring for permission grant
            startPermissionMonitoring()
        }

        // Trigger screen recording permission using ScreenCaptureKit
        pendingScreenCaptureRequest = !CaptureEngine.shared.hasScreenCapturePermission()

        requestNotificationPermission()
    }

    private func startPermissionMonitoring() {
        // Poll every 2 seconds to check if accessibility permission was granted
        permissionCheckTimer?.invalidate()
        permissionCheckTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] timer in
            guard let self = self else {
                timer.invalidate()
                return
            }

            let hasPermission = HotkeyManager.shared.hasAccessibilityPermission()

            if hasPermission && !self.accessibilityPermissionGranted {
                // Permission was just granted!
                Logger.info("Accessibility permission granted - setting up hotkeys")
                self.accessibilityPermissionGranted = true

                // Re-register hotkeys now that we have permission
                HotkeyManager.shared.registerHotkeys()

                // Stop monitoring
                timer.invalidate()
                self.permissionCheckTimer = nil
            }
        }
    }

    // MARK: - Hotkeys

    private func setupHotkeys() {
        let manager = HotkeyManager.shared

        manager.setHandler(for: .fullScreen) { [weak self] in
            self?.performCapture(mode: .fullScreen)
        }

        manager.setHandler(for: .area) { [weak self] in
            self?.performCapture(mode: .area)
        }

        manager.setHandler(for: .window) { [weak self] in
            self?.performCapture(mode: .window)
        }

        manager.setHandler(for: .custom) { [weak self] in
            self?.performCapture(mode: .custom)
        }

        manager.setRecordingHandler { [weak self] in
            self?.toggleRecording()
        }

        manager.registerHotkeys()
        Logger.debug("Hotkeys registered")
    }

    @objc private func configDidChange() {
        HotkeyManager.shared.registerHotkeys()
    }

    // MARK: - Capture Actions

    public func performCapture(mode: CaptureMode) {
        // Don't allow screenshot captures while recording
        if isRecordingInProgress {
            Logger.debug("Ignoring capture request - recording in progress")
            return
        }

        // If a capture is already in progress, cancel it first so the user can switch modes
        if isCaptureInProgress {
            cancelActiveCapture()
        }

        isCaptureInProgress = true

        switch mode {
        case .fullScreen:
            captureFullScreen()
        case .area:
            startAreaSelection()
        case .window:
            startWindowSelection()
        case .timed:
            performTimedCapture(delay: 5)
        case .custom:
            startAreaSelectionForCustomRegion()
        }
    }

    private func captureCompleted() {
        isCaptureInProgress = false
    }

    private func cancelActiveCapture() {
        // Nil out callbacks before cancelling to prevent async callbacks
        // from resetting isCaptureInProgress for the new capture
        if let picker = windowPicker {
            picker.onCancel = nil
            picker.onWindowSelected = nil
            picker.cancel()
            windowPicker = nil
        }
        if let selector = areaSelectorWindow {
            selector.onCancel = nil
            selector.onSelection = nil
            selector.cancelSelection()
            areaSelectorWindow = nil
        }
        if let overlay = timedCaptureOverlay {
            overlay.onCancel = nil
            overlay.onComplete = nil
            overlay.cancel()
            timedCaptureOverlay = nil
        }
        isCaptureInProgress = false
    }

    private func captureFullScreen() {
        // Capture immediately to preserve hover states and UI
        // No delay needed since there's no overlay to dismiss
        defer { captureCompleted() }
        do {
            let result = try CaptureEngine.shared.captureFullScreen()
            handleCaptureResult(result)
        } catch {
            handleCaptureError(error)
        }
    }

    private func startAreaSelection() {
        let config = ConfigManager.shared.config

        areaSelectorWindow = AreaSelectorWindow()
        areaSelectorWindow?.showDimensionInput = true  // Show W/H input in overlay

        // If area region is already set, show it as preset
        if config.areaRegion.isSet {
            areaSelectorWindow?.presetRegion = config.areaRegion.rect
        }

        areaSelectorWindow?.onSelection = { [weak self] rect in
            self?.areaSelectorWindow = nil

            // Save the selected area region for next time
            var updatedConfig = ConfigManager.shared.config
            updatedConfig.areaRegion.setFromRect(rect)
            ConfigManager.shared.config = updatedConfig

            // Update menu to show new dimensions
            self?.menuBarController.updateMenu()

            // Delay to ensure overlay is fully removed from screen buffer
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                defer { self?.captureCompleted() }
                do {
                    let result = try CaptureEngine.shared.captureArea(rect)
                    self?.handleCaptureResult(result)
                } catch {
                    self?.handleCaptureError(error)
                }
            }
        }
        areaSelectorWindow?.onCancel = { [weak self] in
            self?.areaSelectorWindow = nil
            self?.captureCompleted()
        }
        areaSelectorWindow?.startSelection()
    }

    private func startAreaSelectionForCustomRegion() {
        // Custom Region: ALWAYS draw fresh, NEVER save, capture immediately after drawing
        areaSelectorWindow = AreaSelectorWindow()
        areaSelectorWindow?.captureImmediately = true  // No Enter confirmation needed

        areaSelectorWindow?.onSelection = { [weak self] rect in
            self?.areaSelectorWindow = nil

            // DO NOT save - custom region is always fresh
            // Capture immediately
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                defer { self?.captureCompleted() }
                do {
                    let result = try CaptureEngine.shared.captureArea(rect)
                    let customResult = CaptureResult(
                        image: result.image,
                        mode: .custom,
                        captureRect: rect,
                        sourceApp: nil
                    )
                    self?.handleCaptureResult(customResult)
                } catch {
                    self?.handleCaptureError(error)
                }
            }
        }
        areaSelectorWindow?.onCancel = { [weak self] in
            self?.areaSelectorWindow = nil
            self?.captureCompleted()
        }
        areaSelectorWindow?.startSelection()
    }

    private func startWindowSelection() {
        windowPicker = WindowPickerController()
        windowPicker?.onWindowSelected = { [weak self] windowInfo in
            self?.windowPicker = nil
            defer { self?.captureCompleted() }
            do {
                let result = try CaptureEngine.shared.captureWindow(windowInfo.windowID)
                self?.handleCaptureResult(result)
            } catch {
                self?.handleCaptureError(error)
            }
        }
        windowPicker?.onCancel = { [weak self] in
            self?.windowPicker = nil
            self?.captureCompleted()
        }
        windowPicker?.startPicking()
    }

    public func performTimedCapture(delay: Int) {
        timedCaptureOverlay = TimedCaptureOverlay(delay: delay, mode: .fullScreen)
        timedCaptureOverlay?.onComplete = { [weak self] _ in
            self?.timedCaptureOverlay = nil
            defer { self?.captureCompleted() }
            do {
                let result = try CaptureEngine.shared.captureFullScreen()
                self?.handleCaptureResult(result)
            } catch {
                self?.handleCaptureError(error)
            }
        }
        timedCaptureOverlay?.onCancel = { [weak self] in
            self?.timedCaptureOverlay = nil
            self?.captureCompleted()
        }
        timedCaptureOverlay?.startCountdown()
    }

    // MARK: - Recording Actions

    public func toggleRecording() {
        if RecordingEngine.shared.isRecording {
            stopRecording()
        } else if recordingToolbar != nil {
            dismissRecordingToolbar()
        } else {
            showRecordingToolbar()
        }
    }

    public func showRecordingToolbar() {
        guard !isRecordingInProgress else { return }
        if isCaptureInProgress { cancelActiveCapture() }
        recordingToolbar?.dismiss()

        let toolbar = RecordingToolbar()
        toolbar.onRecord = { [weak self] mode in
            self?.recordingToolbar = nil
            if mode == .area, self?.recordingAreaSelector?.confirmSelection() == true {
                return
            }
            self?.dismissRecordingArea()
            self?.startRecording(mode: mode)
        }
        toolbar.onCancel = { [weak self] in
            self?.recordingToolbar = nil
            self?.dismissRecordingArea()
        }
        toolbar.onModeChange = { [weak self] mode in
            self?.updateRecordingArea(for: mode)
        }
        recordingToolbar = toolbar
        toolbar.show()
        updateRecordingArea(for: toolbar.mode)
    }

    private func dismissRecordingToolbar() {
        recordingToolbar?.dismiss()
        recordingToolbar = nil
        dismissRecordingArea()
    }

    private func updateRecordingArea(for mode: RecordingMode) {
        if mode == .area {
            showRecordingArea()
        } else {
            dismissRecordingArea()
        }
    }

    private func showRecordingArea() {
        guard recordingAreaSelector == nil else { return }
        let selector = AreaSelectorWindow()
        selector.presetRegion = savedRecordingArea() ?? defaultRecordingArea()
        selector.usesFrozenBackground = false
        selector.keepsSelectionOnClick = true
        selector.onSelection = { [weak self] rect in
            guard let self else { return }
            self.recordingAreaSelector = nil
            self.saveRecordingArea(rect)
            self.recordingToolbar?.dismiss()
            self.recordingToolbar = nil
            guard !self.isRecordingInProgress else { return }
            self.isRecordingInProgress = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.beginRecording(mode: .area, rect: rect)
            }
        }
        selector.onCancel = { [weak self, weak selector] in
            if let rect = selector?.currentSelection {
                self?.saveRecordingArea(rect)
            }
            self?.recordingAreaSelector = nil
            self?.dismissRecordingToolbar()
        }
        recordingAreaSelector = selector
        selector.startSelection()
        recordingToolbar?.focus()
    }

    private func dismissRecordingArea() {
        guard let selector = recordingAreaSelector else { return }
        recordingAreaSelector = nil
        if let rect = selector.currentSelection {
            saveRecordingArea(rect)
        }
        selector.dismiss()
    }

    private func savedRecordingArea() -> CGRect? {
        let area = ConfigManager.shared.config.recording.area
        guard area.isSet, area.width > 5, area.height > 5 else { return nil }
        let rect = area.rect
        let onScreen = NSScreen.screens.contains { screen in
            let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            return CGDisplayBounds(displayID).intersects(rect)
        }
        return onScreen ? rect : nil
    }

    private func defaultRecordingArea() -> CGRect {
        let location = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(location) } ?? NSScreen.main ?? NSScreen.screens[0]
        let frame = screen.frame
        let width = (min(1280, frame.width * 0.6)).rounded()
        let height = (min(720, frame.height * 0.6)).rounded()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? frame.height
        return CGRect(
            x: (frame.midX - width / 2).rounded(),
            y: (primaryHeight - frame.midY - height / 2).rounded(),
            width: width,
            height: height
        )
    }

    private func saveRecordingArea(_ rect: CGRect) {
        var area = AreaRegionConfig()
        area.setFromRect(rect)
        ConfigManager.shared.update(\.recording.area, to: area)
    }

    public func startRecording(mode: RecordingMode) {
        if isCaptureInProgress { cancelActiveCapture() }
        guard !isRecordingInProgress else { return }
        dismissRecordingToolbar()
        isRecordingInProgress = true

        switch mode {
        case .fullScreen:
            beginRecording(mode: .fullScreen)
        case .area:
            startAreaRecordingSelection()
        case .window:
            startWindowRecordingSelection()
        }
    }

    public func stopRecording() {
        RecordingEngine.shared.stopRecording()
    }

    private func startAreaRecordingSelection() {
        areaSelectorWindow = AreaSelectorWindow()
        areaSelectorWindow?.captureImmediately = true

        areaSelectorWindow?.onSelection = { [weak self] rect in
            self?.areaSelectorWindow = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self?.beginRecording(mode: .area, rect: rect)
            }
        }
        areaSelectorWindow?.onCancel = { [weak self] in
            self?.areaSelectorWindow = nil
            self?.isRecordingInProgress = false
        }
        areaSelectorWindow?.startSelection()
    }

    private func startWindowRecordingSelection() {
        windowPicker = WindowPickerController()
        windowPicker?.onWindowSelected = { [weak self] windowInfo in
            self?.windowPicker = nil
            self?.beginRecording(
                mode: .window,
                windowID: windowInfo.windowID
            )
        }
        windowPicker?.onCancel = { [weak self] in
            self?.windowPicker = nil
            self?.isRecordingInProgress = false
        }
        windowPicker?.startPicking()
    }

    private func beginRecording(
        mode: RecordingMode,
        rect: CGRect? = nil,
        windowID: CGWindowID? = nil
    ) {
        RecordingEngine.shared.delegate = self

        Task {
            do {
                try await RecordingEngine.shared.startRecording(
                    mode: mode,
                    rect: rect,
                    windowID: windowID
                )
            } catch {
                await MainActor.run {
                    handleRecordingError(error)
                }
            }
        }
    }

    private func handleRecordingError(_ error: Error) {
        Logger.error("Recording error: \(error.localizedDescription)")
        recordingOverlay?.dismiss()
        recordingOverlay = nil
        isRecordingInProgress = false
        menuBarController.setRecordingState(false)

        switch error as? RecordingError {
        case .permissionDenied:
            showPermissionAlert()
        case .microphonePermissionDenied:
            showRecordingAlert(
                message: "MacSnap can't use the microphone",
                info: "Allow MacSnap in System Settings > Privacy & Security > Microphone, or pick None under Options.",
                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
            )
        default:
            showRecordingAlert(message: "Recording failed", info: error.localizedDescription, settingsURL: nil)
        }
    }

    private func showRecordingAlert(message: String, info: String, settingsURL: String?) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.alertStyle = .warning
        if settingsURL != nil {
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Cancel")
        } else {
            alert.addButton(withTitle: "OK")
        }
        if alert.runModal() == .alertFirstButtonReturn,
           let settingsURL, let url = URL(string: settingsURL) {
            NSWorkspace.shared.open(url)
        }
    }

    private func handleRecordingComplete(fileURL: URL) {
        menuBarController.addRecentCapture(fileURL)

        if ConfigManager.shared.config.capture.showNotification {
            showRecordingNotification(for: fileURL)
        }
    }

    private func showRecordingNotification(for url: URL) {
        guard isRunningInBundle else { return }

        let content = UNMutableNotificationContent()
        content.title = "Recording Saved"
        content.body = url.lastPathComponent
        content.categoryIdentifier = "recording"

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    // MARK: - Capture Result Handling

    private func handleCaptureResult(_ result: CaptureResult) {
        let config = ConfigManager.shared.config

        // Play sound immediately if enabled
        if config.capture.soundEnabled {
            NSSound(named: NSSound.Name("Blow"))?.play()
        }

        // Save file FIRST (so we have file URL for clipboard)
        var savedURL: URL?
        if config.output.fileEnabled {
            do {
                savedURL = try FileWriter.shared.save(result)
                menuBarController.addRecentCapture(savedURL!)
                Logger.debug("File saved to: \(savedURL!.path)")
            } catch {
                Logger.error("Failed to save file: \(error.localizedDescription)")
            }
        }

        // Copy to clipboard WITH file URL (required for clipboard history apps)
        if config.output.clipboardEnabled {
            let success: Bool
            if let fileURL = savedURL {
                success = ClipboardManager.shared.copyImageAndFileToClipboard(result.image, fileURL: fileURL)
            } else {
                success = ClipboardManager.shared.copyToClipboard(result.image)
            }
            if success {
                Logger.debug("Image copied to clipboard")
            } else {
                Logger.error("Failed to copy to clipboard")
            }
        }

        // Show preview if enabled, otherwise just notify
        if config.capture.showPreview {
            showCapturePreview(result, savedURL: savedURL)
        } else if let url = savedURL {
            menuBarController.showCaptureNotification(savedTo: url)
            if config.capture.showNotification {
                showSystemNotification(for: url)
            }
        }
    }

    private func showCapturePreview(_ result: CaptureResult, savedURL: URL?) {
        let config = ConfigManager.shared.config

        capturePreviewWindow = CapturePreviewWindow(
            result: result,
            duration: config.capture.previewDuration,
            savedFileURL: savedURL
        )

        capturePreviewWindow?.onDismiss = { [weak self] action in
            self?.capturePreviewWindow = nil

            switch action {
            case .save:
                // File already saved, clipboard already set - just show notification
                if let url = savedURL {
                    self?.menuBarController.showCaptureNotification(savedTo: url)
                    if config.capture.showNotification {
                        self?.showSystemNotification(for: url)
                    }
                }
            case .edit:
                self?.openInPreviewForEditing(result, existingURL: savedURL)
            case .delete:
                // Delete the already-saved file
                if let url = savedURL {
                    try? FileManager.default.removeItem(at: url)
                    Logger.debug("Screenshot deleted by user: \(url.lastPathComponent)")
                } else {
                    Logger.debug("Screenshot discarded by user")
                }
            }
        }

        capturePreviewWindow?.show()
    }

    private func openInPreviewForEditing(_ result: CaptureResult, existingURL: URL? = nil) {
        var fileURL: URL

        // Use existing URL if available, otherwise save/create temp
        if let existing = existingURL {
            fileURL = existing
        } else {
            let config = ConfigManager.shared.config
            if config.output.fileEnabled {
                do {
                    fileURL = try FileWriter.shared.save(result)
                    menuBarController.addRecentCapture(fileURL)
                } catch {
                    Logger.error("Failed to save file: \(error.localizedDescription)")
                    fileURL = createTempFile(for: result)
                }
            } else {
                fileURL = createTempFile(for: result)
            }
        }

        editingFileURL = fileURL

        // Start watching for changes
        startWatchingDirectory(fileURL.deletingLastPathComponent())

        // Open in Preview.app
        NSWorkspace.shared.open(
            [fileURL],
            withApplicationAt: URL(fileURLWithPath: "/System/Applications/Preview.app"),
            configuration: NSWorkspace.OpenConfiguration()
        ) { [weak self] _, error in
            if let error = error {
                Logger.error("Failed to open Preview: \(error.localizedDescription)")
                self?.stopWatchingDirectory()
            }
        }

        // Note: Clipboard already has the image from processCapture()
        // checkForEditedFile() will update clipboard when user saves edits
    }

    private func createTempFile(for result: CaptureResult) -> URL {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macsnap_edit_\(UUID().uuidString).png")

        let nsImage = NSImage(cgImage: result.image, size: NSSize(
            width: result.image.width,
            height: result.image.height
        ))

        if let tiffData = nsImage.tiffRepresentation,
           let bitmap = NSBitmapImageRep(data: tiffData),
           let pngData = bitmap.representation(using: .png, properties: [:]) {
            try? pngData.write(to: fileURL)
        }

        return fileURL
    }

    // MARK: - File Watching

    private func startWatchingDirectory(_ directoryURL: URL) {
        stopWatchingDirectory()

        let fileDescriptor = open(directoryURL.path, O_EVTONLY)
        guard fileDescriptor >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fileDescriptor,
            eventMask: [.write],
            queue: .main
        )

        source.setEventHandler { [weak self] in
            self?.debounceTimer?.invalidate()
            self?.debounceTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
                self?.checkForEditedFile()
            }
        }

        source.setCancelHandler {
            close(fileDescriptor)
        }

        source.resume()
        directoryMonitor = source
    }

    private func stopWatchingDirectory() {
        debounceTimer?.invalidate()
        debounceTimer = nil
        directoryMonitor?.cancel()
        directoryMonitor = nil
    }

    private func checkForEditedFile() {
        guard let fileURL = editingFileURL,
              FileManager.default.fileExists(atPath: fileURL.path) else { return }

        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            let modDate = attributes[.modificationDate] as? Date ?? Date.distantPast
            let timeSinceModified = Date().timeIntervalSince(modDate)

            guard timeSinceModified < 5 else { return }

            let imageData = try Data(contentsOf: fileURL)
            guard let nsImage = NSImage(data: imageData) else { return }

            // Use ClipboardManager for consistent single-entry clipboard behavior
            if ClipboardManager.shared.copyImageAndFileToClipboard(nsImage, fileURL: fileURL) {
                Logger.debug("Edited image copied to clipboard")

                if ConfigManager.shared.config.capture.soundEnabled {
                    NSSound(named: NSSound.Name("Blow"))?.play()
                }

                showEditCompleteNotification()
            }
        } catch {
            Logger.error("Error processing edited file: \(error.localizedDescription)")
        }
    }

    // MARK: - Finalize Capture

    private func finalizeCaptureResult(_ result: CaptureResult, skipClipboard: Bool = false) {
        let config = ConfigManager.shared.config
        var savedURL: URL?

        // Save to file
        if config.output.fileEnabled {
            do {
                savedURL = try FileWriter.shared.save(result)
                menuBarController.addRecentCapture(savedURL!)
            } catch {
                Logger.error("Failed to save file: \(error.localizedDescription)")
            }
        }

        // Copy to clipboard (with file URL if available) - skip if already copied
        if config.output.clipboardEnabled && !skipClipboard {
            let success: Bool
            if let fileURL = savedURL {
                // Copy with file URL so user can paste as file
                success = ClipboardManager.shared.copyImageAndFileToClipboard(result.image, fileURL: fileURL)
            } else {
                success = ClipboardManager.shared.copyToClipboard(result.image)
            }

            if !success {
                Logger.error("Failed to copy to clipboard")
            }
        }

        // Show notifications
        if let url = savedURL {
            menuBarController.showCaptureNotification(savedTo: url)

            if config.capture.showNotification {
                showSystemNotification(for: url)
            }
        }
    }

    // MARK: - Error Handling

    private func handleCaptureError(_ error: Error) {
        Logger.error("Capture error: \(error.localizedDescription)")

        if let captureError = error as? CaptureError,
           case .capturePermissionDenied = captureError {
            showPermissionAlert()
        }
    }

    // MARK: - Notifications

    private func showSystemNotification(for url: URL) {
        guard isRunningInBundle else { return }

        let content = UNMutableNotificationContent()
        content.title = "Screenshot Captured"
        content.body = url.lastPathComponent
        content.categoryIdentifier = "screenshot"

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    private func showEditCompleteNotification() {
        guard isRunningInBundle else { return }

        let content = UNMutableNotificationContent()
        content.title = "Screenshot Updated"
        content.body = "Edited image copied to clipboard"

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    private func requestNotificationPermission() {
        guard isRunningInBundle else { return }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error = error {
                Logger.warning("Notification permission error: \(error.localizedDescription)")
            }
        }
    }

    private func showPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "Screen Recording Permission Required"
        alert.informativeText = "MacSnap needs screen recording permission to capture screenshots. Please enable it in System Settings > Privacy & Security > Screen Recording."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    // MARK: - Preferences

    public func openOutputFolder() {
        let config = ConfigManager.shared.config
        let path = config.output.expandedDirectory
        let url = URL(fileURLWithPath: path)

        // Create directory if needed
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        NSWorkspace.shared.open(url)
    }

    public func showPreferences() {
        if preferencesWindow == nil {
            let preferencesView = PreferencesView()
            let hostingView = NSHostingView(rootView: preferencesView)
            hostingView.frame = NSRect(x: 0, y: 0, width: 560, height: 580)

            preferencesWindow = PreferencesWindow(
                contentRect: hostingView.frame,
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            preferencesWindow?.title = "MacSnap Preferences"
            preferencesWindow?.contentView = hostingView
            preferencesWindow?.center()
            preferencesWindow?.isReleasedWhenClosed = false
        }

        preferencesWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - RecordingEngineDelegate

extension AppDelegate: RecordingEngineDelegate {
    public func recordingDidStart() {
        Logger.info("Recording started")
        let overlay = RecordingOverlay()
        overlay.onStop = { [weak self] in
            self?.stopRecording()
        }
        overlay.orderFrontRegardless()
        recordingOverlay = overlay
        menuBarController.setRecordingState(true)
    }

    public func recordingDidStop(fileURL: URL) {
        DispatchQueue.main.async { [weak self] in
            self?.recordingOverlay?.dismiss()
            self?.recordingOverlay = nil
            self?.isRecordingInProgress = false
            self?.menuBarController.setRecordingState(false)
            self?.handleRecordingComplete(fileURL: fileURL)
        }
    }

    public func recordingDidFail(error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.handleRecordingError(error)
        }
    }

    public func recordingDurationUpdated(_ seconds: TimeInterval) {
        DispatchQueue.main.async { [weak self] in
            self?.recordingOverlay?.updateDuration(seconds)
        }
    }
}

import SwiftUI
