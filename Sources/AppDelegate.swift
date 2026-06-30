import Cocoa
import Carbon
import IOKit.hid

final class AppDelegate: NSObject, NSApplicationDelegate {

    // MARK: - Components
    private var statusItem: NSStatusItem!
    private var fnMonitor: FnKeyMonitor!
    private var recorder: AudioRecorder!
    private var recognizer: SpeechRecognizerManager!
    private var overlay: OverlayPanelController!
    private var injector: TextInjector!
    private var llmRefiner: LLMRefiner!
    private var settingsWindowController: SettingsWindowController?

    // MARK: - State
    private var isRecording = false

    private static func logf(_ message: String) {
        let path = NSTemporaryDirectory() + "voiceinput_app.log"
        let line = "\(Date().timeIntervalSince1970) \(message)\n"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            handle.closeFile()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Language menu items
    private var langItems: [NSMenuItem] = []
    private var llmEnabledItem: NSMenuItem!

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Request Accessibility permission if not already granted
        let accessibilityOpts: NSDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        let accessibilityTrusted = AXIsProcessTrustedWithOptions(accessibilityOpts)
        AppDelegate.logf("[App] 🚀 applicationDidFinishLaunching. AXIsProcessTrusted=\(accessibilityTrusted)")

        // Also request Input Monitoring permission
        let inputMonPermitted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        AppDelegate.logf("[App] 🚀 IOHIDCheckAccess(ListenEvent)=\(inputMonPermitted.rawValue)")
        if inputMonPermitted != kIOHIDAccessTypeGranted {
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }

        // Initialize components
        injector = TextInjector()
        llmRefiner = LLMRefiner()
        overlay = OverlayPanelController()

        recorder = AudioRecorder()
        recorder.onRMSUpdate = { [weak self] rms in
            DispatchQueue.main.async {
                self?.overlay.updateRMS(rms)
            }
        }

        recognizer = SpeechRecognizerManager()
        recognizer.onPartialResult = { [weak self] text in
            DispatchQueue.main.async {
                self?.overlay.updateTranscript(text)
            }
        }
        recognizer.onFinalResult = { [weak self] text in
            DispatchQueue.main.async {
                self?.handleFinalTranscript(text)
            }
        }
        recognizer.onError = { [weak self] error in
            DispatchQueue.main.async {
                self?.handleError(error)
            }
        }

        // Wire AudioRecorder → SpeechRecognizerManager audio buffers
        recorder.onAudioBuffer = { [weak self] buffer in
            self?.recognizer.appendAudioBuffer(buffer)
        }

        fnMonitor = FnKeyMonitor()
        fnMonitor.onFnPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.startRecording()
            }
        }
        fnMonitor.onFnReleased = { [weak self] in
            DispatchQueue.main.async {
                self?.stopRecording()
            }
        }

        setupMenuBar()
        fnMonitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        fnMonitor?.stop()
        recorder?.stop()
    }

    // MARK: - Menu Bar

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "mic.circle",
                accessibilityDescription: "VoiceInput"
            )
        }

        let menu = NSMenu()

        // Title
        let titleItem = NSMenuItem(title: "VoiceInput", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        // Language submenu
        let langMenuItem = NSMenuItem(title: "语言", action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        let languages: [(String, String)] = [
            ("简体中文", "zh-CN"),
            ("English", "en-US"),
            ("繁體中文", "zh-TW"),
            ("日本語", "ja-JP"),
            ("한국어", "ko-KR"),
        ]
        for (name, code) in languages {
            let item = NSMenuItem(title: name, action: #selector(languageSelected(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = code
            item.state = (code == AppSettings.shared.language) ? .on : .off
            langItems.append(item)
            langMenu.addItem(item)
        }
        langMenuItem.submenu = langMenu
        menu.addItem(langMenuItem)

        // LLM Refinement submenu
        let llmMenuItem = NSMenuItem(title: "LLM Refinement", action: nil, keyEquivalent: "")
        let llmMenu = NSMenu()

        llmEnabledItem = NSMenuItem(title: "启用 LLM 纠错", action: #selector(toggleLLM(_:)), keyEquivalent: "")
        llmEnabledItem.target = self
        llmEnabledItem.state = AppSettings.shared.llmEnabled ? .on : .off
        llmMenu.addItem(llmEnabledItem)

        let llmSettingsItem = NSMenuItem(title: "Settings…", action: #selector(openLLMSettings(_:)), keyEquivalent: "")
        llmSettingsItem.target = self
        llmMenu.addItem(llmSettingsItem)

        llmMenuItem.submenu = llmMenu
        menu.addItem(llmMenuItem)

        menu.addItem(.separator())

        // Quit
        let quitItem = NSMenuItem(title: "退出 VoiceInput", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - Menu Actions

    @objc private func languageSelected(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        AppSettings.shared.language = code
        recognizer.setLanguage(code)
        // Update checkmarks
        for item in langItems {
            item.state = (item.representedObject as? String == code) ? .on : .off
        }
    }

    @objc private func toggleLLM(_ sender: NSMenuItem) {
        AppSettings.shared.llmEnabled.toggle()
        sender.state = AppSettings.shared.llmEnabled ? .on : .off
    }

    @objc private func openLLMSettings(_ sender: NSMenuItem) {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController()
        }
        settingsWindowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - Recording Flow

    private func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        AppDelegate.logf("[App] ▶️ startRecording")

        // Update icon
        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "mic.circle.fill",
                accessibilityDescription: "Recording"
            )
            button.contentTintColor = .systemRed
        }

        overlay.show()
        recognizer.startRecording()
        recorder.start()
    }

    private func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        AppDelegate.logf("[App] ⏹️ stopRecording")

        // Update icon
        if let button = statusItem.button {
            button.image = NSImage(
                systemSymbolName: "mic.circle",
                accessibilityDescription: "VoiceInput"
            )
            button.contentTintColor = nil
        }

        recorder.stop()
        recognizer.stopRecording()
        // overlay will be dismissed after final transcript is handled
    }

    // MARK: - Transcript Handling

    private func handleFinalTranscript(_ text: String) {
        let finalText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        AppDelegate.logf("[App] 📝 handleFinalTranscript: '\(finalText)' (raw: '\(text)')")
        AppDelegate.logf("[App] 📝 llmEnabled=\(AppSettings.shared.llmEnabled) isConfigured=\(llmRefiner.isConfigured) isEmpty=\(finalText.isEmpty)")

        if AppSettings.shared.llmEnabled && llmRefiner.isConfigured && !finalText.isEmpty {
            // Show refining state
            overlay.showRefining()

            llmRefiner.refine(text: finalText) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self = self else { return }

                    let output: String
                    switch result {
                    case .success(let refined):
                        output = refined
                    case .failure:
                        // On failure, use original transcript
                        output = finalText
                    }

                    AppDelegate.logf("[App] 📝 LLM refined → injecting: '\(output)'")
                    self.overlay.hide {
                        self.injector.inject(output)
                    }
                }
            }
        } else {
            // No LLM — inject directly
            AppDelegate.logf("[App] 📝 injecting directly: '\(finalText)'")
            overlay.hide { [weak self] in
                self?.injector.inject(finalText)
            }
        }
    }

    private func handleError(_ error: String) {
        AppDelegate.logf("[App] ❌ handleError: \(error)")
        overlay.hide { [weak self] in
            self?.overlay.updateTranscript("")
        }
    }
}
