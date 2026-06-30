import Cocoa
import Carbon
import os.log

/// Global Fn key listener using CGEvent tap.
/// Suppresses Fn key events to prevent triggering the emoji picker.
final class FnKeyMonitor {

    var onFnPressed: (() -> Void)?
    var onFnReleased: (() -> Void)?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var isFnDown = false
    private var globalEventMonitor: Any?

    // Global pointer for C callback (C callbacks cannot capture context)
    private static var current: FnKeyMonitor?

    private static let log = OSLog(subsystem: "com.voiceinput.app", category: "FnKeyMonitor")
    private static let logFile = NSTemporaryDirectory() + "voiceinput_fnkey.log"

    /// Write log line to both os_log and a temp file (for easy debugging).
    private static func logf(_ message: String) {
        os_log("%{public}@", log: log, message)
        let line = "\(Date().timeIntervalSince1970) \(message)\n"
        if let handle = FileHandle(forWritingAtPath: logFile) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            handle.closeFile()
        } else {
            try? line.write(toFile: logFile, atomically: true, encoding: .utf8)
        }
        print(message)
    }

    func start() {
        guard eventTap == nil else { return }
        FnKeyMonitor.current = self

        // Clear previous log
        try? "".write(toFile: FnKeyMonitor.logFile, atomically: true, encoding: .utf8)

        // Check if we already have permission before creating the tap
        let prePermitted = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent)
        // kIOHIDAccessType: 0=Denied, 1=Observe(listen only), 2=Granted(can suppress), 3=Provisional
        FnKeyMonitor.logf("[FnKeyMonitor] 📋 IOHIDCheckAccess(ListenEvent): \(prePermitted.rawValue) (0=denied,1=observe,2=granted,3=provisional)")
        FnKeyMonitor.logf("[FnKeyMonitor] 📋 AXIsProcessTrusted: \(AXIsProcessTrusted())")

        if prePermitted != kIOHIDAccessTypeGranted {
            // Request permission (will show the system prompt in macOS 14+)
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            FnKeyMonitor.logf("[FnKeyMonitor] ⏳ Requesting Input Monitoring permission via IOHIDRequestAccess...")
        }

        // Listen to both flagsChanged and keyDown/keyUp — Fn may come through either
        let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue)
                               | (1 << CGEventType.keyDown.rawValue)
                               | (1 << CGEventType.keyUp.rawValue)

        // Try .defaultTap first (can suppress events), fall back to .listenOnly
        var tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: FnKeyMonitor.eventCallback,
            userInfo: nil
        )

        if tap == nil {
            FnKeyMonitor.logf("[FnKeyMonitor] ⚠️ defaultTap failed (no input monitoring permission), trying listenOnly...")
            tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: mask,
                callback: FnKeyMonitor.eventCallback,
                userInfo: nil
            )
        }

        if let tap = tap {
            FnKeyMonitor.logf("[FnKeyMonitor] ✅ CGEvent tap created successfully.")
            self.eventTap = tap
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            self.runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            FnKeyMonitor.logf("[FnKeyMonitor] 🟢 CGEvent tap enabled. Listening for Fn key (keycode 63)...")
        } else {
            FnKeyMonitor.logf("[FnKeyMonitor] ❌ CGEvent tap creation failed. Relying on NSEvent global monitor.")
            promptForPermissions()
        }

        // Backup: NSEvent global monitor (uses Accessibility/AXIsProcessTrusted permission)
        // This catches events from OTHER apps (not our own). Works for Fn flag changes.
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown, .keyUp]) { [weak self] event in
            self?.handleNSEvent(event)
        }
        FnKeyMonitor.logf("[FnKeyMonitor] 🟢 NSEvent global monitor installed.")
    }

    /// Prompt user to grant input monitoring permission in System Settings.
    private func promptForPermissions() {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "需要「输入监控」权限"
            alert.informativeText = "VoiceInput 需要输入监控权限来监听 Fn 键。\n\n请前往：\n系统设置 → 隐私与安全性 → 输入监控\n将 VoiceInput 添加并开启。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "稍后")

            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Listening") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    func stop() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let monitor = globalEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
        eventTap = nil
        runLoopSource = nil
        globalEventMonitor = nil
        FnKeyMonitor.current = nil
    }

    // MARK: - NSEvent handler (backup, uses Accessibility permission)

    private func handleNSEvent(_ event: NSEvent) {
        let keycode = event.keyCode
        let flags = event.modifierFlags
        let fnFlag = flags.contains(.function)

        if event.type == .flagsChanged {
            if keycode == 63 || fnFlag != isFnDown {
                handleFnFlag(fnFlag: fnFlag, keycode: Int(keycode), source: "NSEvent")
            }
        } else if event.type == .keyDown {
            if keycode == 63, !isFnDown {
                isFnDown = true
                FnKeyMonitor.logf("[FnKeyMonitor] 🔽 Fn PRESSED (NSEvent keyDown 63)")
                onFnPressed?()
            }
        } else if event.type == .keyUp {
            if keycode == 63, isFnDown {
                isFnDown = false
                FnKeyMonitor.logf("[FnKeyMonitor] 🔼 Fn RELEASED (NSEvent keyUp 63)")
                onFnReleased?()
            }
        }
    }

    /// Shared Fn flag edge detection logic.
    private func handleFnFlag(fnFlag: Bool, keycode: Int, source: String) {
        // Fn key is keycode 63 on most Macs, but the flag edge is the reliable signal
        if fnFlag && !isFnDown {
            isFnDown = true
            FnKeyMonitor.logf("[FnKeyMonitor] 🔽 Fn PRESSED (\(source), keycode=\(keycode))")
            onFnPressed?()
        } else if !fnFlag && isFnDown {
            isFnDown = false
            FnKeyMonitor.logf("[FnKeyMonitor] 🔼 Fn RELEASED (\(source), keycode=\(keycode))")
            onFnReleased?()
        }
    }

    // MARK: - Static Callback (C-style, cannot capture self)

    private static let eventCallback: CGEventTapCallBack = { proxy, type, event, userInfo in
        guard let monitor = FnKeyMonitor.current else {
            return Unmanaged.passRetained(event)
        }

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            FnKeyMonitor.logf("[FnKeyMonitor] ⚠️ Tap disabled by \(type == .tapDisabledByTimeout ? "timeout" : "user input"), re-enabling...")
            if let tap = monitor.eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passRetained(event)
        }

        // Check Fn key via flags
        if type == .flagsChanged {
            let keycode = event.getIntegerValueField(.keyboardEventKeycode)
            let flags = event.flags
            let fnFlag = flags.contains(.maskSecondaryFn)

            if keycode == 63 {
                monitor.handleFnFlag(fnFlag: fnFlag, keycode: Int(keycode), source: "CGEvent kc63")
                // Suppress Fn key events to prevent emoji picker
                return nil
            }

            // Fallback: Fn flag edge on other keycodes
            if fnFlag != monitor.isFnDown {
                monitor.handleFnFlag(fnFlag: fnFlag, keycode: Int(keycode), source: "CGEvent flag")
                return nil
            }
        }

        // Also check keyDown/keyUp for keycode 63 (some systems route Fn through here)
        if type == .keyDown || type == .keyUp {
            let keycode = event.getIntegerValueField(.keyboardEventKeycode)
            if keycode == 63 {
                if type == .keyDown {
                    monitor.handleFnFlag(fnFlag: true, keycode: Int(keycode), source: "CGEvent keyDown63")
                } else {
                    monitor.handleFnFlag(fnFlag: false, keycode: Int(keycode), source: "CGEvent keyUp63")
                }
                return nil
            }
        }

        return Unmanaged.passRetained(event)
    }
}
