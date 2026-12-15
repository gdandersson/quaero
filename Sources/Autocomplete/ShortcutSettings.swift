import AppKit
import Carbon
import ServiceManagement

struct ActivationShortcut: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var keyLabel: String

    static let standard = ActivationShortcut(keyCode: UInt32(kVK_Escape), modifiers: UInt32(cmdKey), keyLabel: "Esc")
    private static let preferenceKey = "activationShortcut"

    var label: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + keyLabel
    }

    static func load() -> Self {
        guard let saved = UserDefaults.standard.dictionary(forKey: preferenceKey),
              let code = saved["keyCode"] as? Int, (0...127).contains(code),
              let modifiers = saved["modifiers"] as? Int, modifiers > 0,
              modifiers & ~Int(cmdKey | controlKey | optionKey | shiftKey) == 0,
              modifiers & Int(cmdKey | controlKey | optionKey) != 0,
              let label = saved["keyLabel"] as? String, !label.isEmpty else { return .standard }
        return Self(keyCode: UInt32(code), modifiers: UInt32(modifiers), keyLabel: label)
    }

    func save() {
        UserDefaults.standard.set(["keyCode": Int(keyCode), "modifiers": Int(modifiers), "keyLabel": keyLabel], forKey: Self.preferenceKey)
    }

    static func from(_ event: NSEvent) -> Self? {
        let flags = event.modifierFlags
        guard !flags.intersection([.command, .control, .option]).isEmpty else { return nil }
        var modifiers: UInt32 = 0
        for (flag, carbon) in [(NSEvent.ModifierFlags.command, cmdKey), (.control, controlKey), (.option, optionKey), (.shift, shiftKey)] {
            if flags.contains(flag) { modifiers |= UInt32(carbon) }
        }
        let special: [UInt16: String] = [53: "Esc", 36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        let key = special[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? ""
        guard !key.isEmpty else { return nil }
        return Self(keyCode: UInt32(event.keyCode), modifiers: modifiers, keyLabel: key)
    }
}

final class ShortcutSettings: NSObject, NSWindowDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 242), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let recorder = NSButton()
    private let loginService = SMAppService.mainApp
    private let startAtLogin = NSButton(checkboxWithTitle: "Start at login", target: nil, action: nil)
    private let loginApproval = NSButton(title: "Allow in System Settings…", target: nil, action: nil)
    private let hint = NSTextField(wrappingLabelWithString: "Click the shortcut to change it. Default: ⌘Esc.")
    private var monitor: Any?
    private var current: ActivationShortcut
    private let apply: (ActivationShortcut) -> Bool
    private let recordingChanged: (Bool) -> Void

    init(current: ActivationShortcut, apply: @escaping (ActivationShortcut) -> Bool, recordingChanged: @escaping (Bool) -> Void) {
        self.current = current
        self.apply = apply
        self.recordingChanged = recordingChanged
        super.init()
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let label = NSTextField(labelWithString: "Activate Quaero")
        label.frame = NSRect(x: 24, y: 185, width: 175, height: 22)
        recorder.frame = NSRect(x: 210, y: 177, width: 156, height: 36)
        recorder.bezelStyle = .rounded
        recorder.title = current.label
        recorder.target = self
        recorder.action = #selector(record)
        hint.frame = NSRect(x: 24, y: 116, width: 342, height: 42)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        startAtLogin.frame = NSRect(x: 24, y: 75, width: 140, height: 23)
        startAtLogin.target = self
        startAtLogin.action = #selector(changeStartAtLogin)
        loginApproval.frame = NSRect(x: 168, y: 73, width: 198, height: 27)
        loginApproval.bezelStyle = .rounded
        loginApproval.target = self
        loginApproval.action = #selector(openLoginItems)
        loginApproval.isHidden = true
        window.contentView?.addSubview(startAtLogin)
        window.contentView?.addSubview(loginApproval)
        window.contentView?.addSubview(label)
        window.contentView?.addSubview(recorder)
        window.contentView?.addSubview(hint)

        let separator = NSBox(frame: NSRect(x: 24, y: 57, width: 342, height: 1))
        separator.boxType = .separator
        window.contentView?.addSubview(separator)

        if let bundleVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            var components = bundleVersion.split(separator: ".")
            if components.count == 3, components.last == "0" {
                components.removeLast()
            }
            let version = NSTextField(labelWithString: "v" + components.joined(separator: "."))
            version.font = .systemFont(ofSize: 12)
            version.textColor = .secondaryLabelColor
            version.sizeToFit()
            version.setFrameOrigin(NSPoint(x: 24, y: 24))
            window.contentView?.addSubview(version)
        }

        let repository = NSButton(title: "View on GitHub", target: self, action: #selector(openProjectRepository))
        repository.isBordered = false
        repository.attributedTitle = NSAttributedString(string: repository.title, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ])
        repository.sizeToFit()
        repository.setFrameOrigin(NSPoint(x: 366 - repository.frame.width, y: 22))
        window.contentView?.addSubview(repository)
    }

    func show() {
        refreshLoginStatus()
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func refreshLoginStatus() {
        let status = loginService.status
        startAtLogin.state = (status == .enabled || status == .requiresApproval) ? .on : .off
        loginApproval.isHidden = status != .requiresApproval
    }

    @objc private func changeStartAtLogin() {
        stop()
        let enabled = startAtLogin.state == .on
        defer { refreshLoginStatus() }
        do {
            if enabled {
                try loginService.register()
            } else {
                try loginService.unregister()
            }
        } catch {
            // macOS may register the item but require approval before it can launch.
            let status = loginService.status
            if enabled, status == .enabled || status == .requiresApproval { return }
            if !enabled, status == .notRegistered { return }
            let alert = NSAlert(error: error)
            alert.messageText = enabled ? "Could not enable Start at login" : "Could not disable Start at login"
            alert.beginSheetModal(for: window)
        }
    }

    @objc private func openProjectRepository() {
        NSWorkspace.shared.open(URL(string: "https://github.com/gdandersson/quaero")!)
    }

    @objc private func openLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshLoginStatus() }

    @objc private func record() {
        guard monitor == nil else { stop(); return }
        recordingChanged(true)
        recorder.title = "Press shortcut…"
        hint.stringValue = "Use ⌘, ⌃ or ⌥ with a key. Press Esc to cancel."
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.keyCode == UInt16(kVK_Escape), event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                self.stop()
                return nil
            }
            guard let shortcut = ActivationShortcut.from(event) else {
                self.hint.stringValue = "Include Command, Control or Option in the shortcut."
                return nil
            }
            if self.apply(shortcut) {
                self.current = shortcut
                self.stop()
                self.hint.stringValue = "Shortcut saved. Default: ⌘Esc."
            } else {
                self.stop()
                self.hint.stringValue = "That shortcut is unavailable. Your previous shortcut is unchanged."
            }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        recorder.title = current.label
        recordingChanged(false)
        hint.stringValue = "Click the shortcut to change it. Default: ⌘Esc."
    }

    func windowWillClose(_ notification: Notification) { stop() }
    func windowDidResignKey(_ notification: Notification) { stop() }
}
