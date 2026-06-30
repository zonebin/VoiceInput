import Cocoa
import Carbon

/// Injects text by copying to clipboard and simulating Cmd+V paste.
/// Detects CJK input methods and temporarily switches to ASCII before pasting.
final class TextInjector {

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

    func inject(_ text: String) {
        guard !text.isEmpty else {
            Self.logf("[Inject] ⚠️ text is empty, skipping")
            return
        }
        Self.logf("[Inject] 📋 injecting '\(text)'")

        // 1. Save original clipboard
        let originalPasteboard = savePasteboard()

        // 2. Set text to clipboard
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        // 3. Check if current input source is CJK, and switch to ASCII if needed
        let originalInputSource = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        let wasCJK = isCJKInputSource(originalInputSource)
        Self.logf("[Inject] wasCJK=\(wasCJK)")

        if wasCJK {
            switchToASCIIInputSource()
        }

        // 4. Small delay to let input source switch take effect, then paste
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            // Simulate Cmd+V
            Self.logf("[Inject] 📋 simulating Cmd+V")
            self?.simulatePaste()

            // 5. Restore original input source and clipboard after paste
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                if wasCJK, let original = originalInputSource {
                    TISSetInputMethodKeyboardLayoutOverride(original)
                    TISEnableInputSource(original)
                }

                // Restore original clipboard
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    self?.restorePasteboard(originalPasteboard)
                }
            }
        }
    }

    // MARK: - Pasteboard

    private struct PasteboardSnapshot {
        let items: [[NSPasteboard.PasteboardType: Data]]
    }

    private func savePasteboard() -> PasteboardSnapshot? {
        let pasteboard = NSPasteboard.general
        let types = pasteboard.types ?? []
        if types.isEmpty { return nil }

        var items: [[NSPasteboard.PasteboardType: Data]] = []
        for type in types {
            if let data = pasteboard.data(forType: type) {
                items.append([type: data])
            }
        }
        return PasteboardSnapshot(items: items)
    }

    private func restorePasteboard(_ snapshot: PasteboardSnapshot?) {
        guard let snapshot = snapshot else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        for item in snapshot.items {
            for (type, data) in item {
                pasteboard.setData(data, forType: type)
            }
        }
    }

    // MARK: - Input Source Management

    private func isCJKInputSource(_ source: TISInputSource?) -> Bool {
        guard let source = source else { return false }
        let langs = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages)
        let inputSourceType = TISGetInputSourceProperty(source, kTISPropertyInputSourceType)

        guard let typeValue = inputSourceType else { return false }
        let type = Unmanaged<CFString>.fromOpaque(typeValue).takeUnretainedValue() as String

        // Check if it's a non-ASCII input source
        if type == (kTISTypeKeyboardInputMode as String) {
            return true
        }

        // Check languages for CJK
        if let langsValue = langs {
            let langArray = Unmanaged<CFArray>.fromOpaque(langsValue).takeUnretainedValue() as? [String] ?? []
            for lang in langArray {
                if lang.hasPrefix("zh") || lang.hasPrefix("ja") || lang.hasPrefix("ko") {
                    return true
                }
            }
        }

        return false
    }

    private func switchToASCIIInputSource() {
        // Find ABC or US keyboard input source
        let filter: [String: Any] = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsASCIICapable as String: kCFBooleanTrue as Any
        ]
        let sources = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] ?? []

        for source in sources {
            let isASCIICapable = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable)
            if let isASCIICapable = isASCIICapable {
                let capable = Unmanaged<CFBoolean>.fromOpaque(isASCIICapable).takeUnretainedValue()
                if CFBooleanGetValue(capable) {
                    TISSelectInputSource(source)
                    return
                }
            }
        }
    }

    // MARK: - Simulate Cmd+V

    private func simulatePaste() {
        // Try CGEvent with hidSystemState first
        let posted = postCGEventPaste(sourceState: .hidSystemState)
        Self.logf("[Inject] 📋 CGEvent(hidSystemState) Cmd+V posted=\(posted) (AXIsProcessTrusted=\(AXIsProcessTrusted()))")

        // Verify pasteboard actually has our text (sanity check)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let pb = NSPasteboard.general
            let current = pb.string(forType: .string) ?? "(empty)"
            Self.logf("[Inject] 📋 pasteboard now contains: '\(current)'")
        }
    }

    /// Post Cmd+V via CGEvent. Returns true if events were created and posted.
    @discardableResult
    private func postCGEventPaste(sourceState: CGEventSourceStateID) -> Bool {
        let source = CGEventSource(stateID: sourceState)
        guard let source = source else {
            Self.logf("[Inject] ⚠️ CGEventSource(\(sourceState)) is nil")
            return false
        }

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: true) else {
            Self.logf("[Inject] ⚠️ Failed to create keyDown event")
            return false
        }
        keyDown.flags = .maskCommand

        guard let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 0x09, keyDown: false) else {
            Self.logf("[Inject] ⚠️ Failed to create keyUp event")
            return false
        }
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
