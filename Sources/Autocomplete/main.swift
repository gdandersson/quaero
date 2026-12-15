import AppKit
import Carbon
import ApplicationServices
import CompletionCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var status: NSStatusItem!
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let picker = Picker()
    private let highlight = SourceHighlight()
    private var busy = false
    private var shortcut = ActivationShortcut.load()
    private var settings: ShortcutSettings?
    private var shortcutTitle: NSMenuItem?
    private var recordingShortcut = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = MenuBarIcon.ready
        status.button?.toolTip = "Quaero · \(shortcut.label)"
        let menu = NSMenu()
        let title = NSMenuItem(title: "Quaero · \(shortcut.label)", action: nil, keyEquivalent: "")
        shortcutTitle = title
        menu.addItem(title)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Permission Status…", action: #selector(setup), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Quaero", action: #selector(quit), keyEquivalent: "q").target = self
        status.menu = menu
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { delegate.activate() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if installed != noErr || !registerShortcut(shortcut) {
            message("Could not register \(shortcut.label)", "Another app may already use this shortcut. Choose another keybinding in Settings.")
        }
        // ScreenCaptureKit requests capture permission only if the OCR fallback is needed.
        // Do not treat a legacy screen-capture preflight result as a startup failure.
        if !AXIsProcessTrusted() { requestAccessibility() }
    }

    private func registerShortcut(_ candidate: ActivationShortcut) -> Bool {
        var replacement: EventHotKeyRef?
        guard RegisterEventHotKey(candidate.keyCode, candidate.modifiers, EventHotKeyID(signature: 0x4155544F, id: 1), GetApplicationEventTarget(), 0, &replacement) == noErr else { return false }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = replacement
        return true
    }

    @objc private func showSettings() {
        picker.close(nil)
        highlight.clear()
        if settings == nil {
            settings = ShortcutSettings(current: shortcut, apply: { [weak self] candidate in
                guard let self, self.registerShortcut(candidate) else { return false }
                self.shortcut = candidate
                candidate.save()
                self.shortcutTitle?.title = "Quaero · \(candidate.label)"
                self.status.button?.toolTip = "Quaero · \(candidate.label)"
                return true
            }, recordingChanged: { [weak self] recording in
                guard let self else { return }
                self.recordingShortcut = recording
                if recording {
                    if let hotKey = self.hotKey { UnregisterEventHotKey(hotKey) }
                    self.hotKey = nil
                } else if self.hotKey == nil, !self.registerShortcut(self.shortcut) {
                    self.message("Could not restore \(self.shortcut.label)", "Choose another keybinding in Settings.")
                }
            })
        }
        settings?.show()
    }

    @objc private func setup() {
        let accessibility = AXIsProcessTrusted()
        let screen = CGPreflightScreenCaptureAccess()
        let alert = NSAlert()
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            alert.icon = icon
        }
        alert.messageText = "Quaero Permission Status"
        alert.informativeText = "Accessibility: \(accessibility ? "allowed" : "not granted to this running build")\nScreen Recording preflight: \(screen ? "allowed" : "not confirmed; actual capture is checked when OCR runs")\n\nRunning app: \(Bundle.main.bundleURL.path)\n\nThese are the only permissions used. No microphone or system audio is captured.\n\nIf Settings shows an enabled switch but this build is not trusted, quit Quaero, remove its old entry with the minus button, then add this exact app with the plus button and relaunch. Local ad-hoc builds can lose permission after rebuilding."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Accessibility Settings")
        alert.addButton(withTitle: "Screen Recording Settings")
        alert.addButton(withTitle: "Reveal Running App")
        switch alert.runModal() {
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        case NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3):
            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        default: break
        }
    }

    private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if !AXIsProcessTrusted() { setup() }
    }

    private func activate() {
        guard !recordingShortcut else { return }
        if busy { picker.close(nil); return }
        guard AXIsProcessTrusted() else { requestAccessibility(); return }
        guard let target = TextTarget.capture() else {
            message("Choose a text field", "Place the cursor in a normal text field in another app, then press \(shortcut.label). Password fields are excluded.")
            return
        }
        highlight.clear()
        busy = true
        status.button?.image = MenuBarIcon.searching
        Task { @MainActor [self] in
            do {
                let result = try await ScreenReader.candidates(for: target)
                let candidates = result.words
                guard target.isUnchanged() else { finish(); return }
                if candidates.isEmpty {
                    message("No completions found", target.prefix.isEmpty ? "No readable words were found on your displays." : "No visible words extend “\(target.prefix)”.")
                    await target.restoreFocus()
                    finish()
                } else if candidates.count == 1 {
                    await highlight.show(candidates[0], in: result, fading: true).value
                    await insert(candidates[0], into: target)
                } else {
                    status.button?.image = MenuBarIcon.ready
                    picker.show(candidates, highlight: { [weak self] word in
                        guard let self else { return }
                        if let word { self.highlight.show(word, in: result, fading: false) }
                        else { self.highlight.clear() }
                    }) { [weak self] choice in
                        guard let self else { return }
                        guard let choice else { self.finish(); return }
                        Task { @MainActor in await self.insert(choice, into: target, returningFromPicker: true) }
                    }
                }
            } catch {
                finish()
                let detail = error as NSError
                message("Could not read the screen", "\(error.localizedDescription)\n\nError: \(detail.domain) (\(detail.code))\nRunning app: \(Bundle.main.bundleURL.path)\n\nUse Permission Status in the menu bar to check this build's access. Screen Recording is needed only for OCR; accessible-text matching does not require it.")
            }
        }
    }

    @MainActor private func insert(_ candidate: String, into target: TextTarget, returningFromPicker: Bool = false) async {
        // Closing a nonactivating panel returns keyboard focus to the original app.
        if returningFromPicker { try? await Task.sleep(nanoseconds: 30_000_000) }
        let inserted = await target.insert(Matcher.suffix(of: candidate, after: target.prefix))
        finish()
        if !inserted { NSSound.beep() }
    }

    private func finish() {
        busy = false
        status.button?.image = MenuBarIcon.ready
    }

    private func message(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.runModal()
        alert.window.orderOut(nil)
    }

    @objc private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
