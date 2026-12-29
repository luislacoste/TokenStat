import AppKit

@MainActor
final class SettingsPanel: NSObject, NSWindowDelegate {
    static let shared = SettingsPanel()
    private override init() {}

    private var window: NSWindow?
    private var intervalField: NSTextField!
    private var soundCheckbox: NSButton!
    private var capsLockCheckbox: NSButton!
    private var remoteHostField: NSTextField!
    private var remoteStatusLabel: NSTextField!
    private var statusLabel:   NSTextField!

    func show() {
        if window == nil { build() }
        intervalField.stringValue    = "\(ClaudeService.shared.refreshInterval)"
        soundCheckbox.state          = ActivityMonitor.shared.soundOnChange ? .on : .off
        capsLockCheckbox.state       = CapsLockLight.shared.enabled ? .on : .off
        remoteHostField.stringValue  = RemoteSessionWatcher.shared.host
        renderRemoteStatus()
        statusLabel.stringValue   = ""
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Build window

    private func build() {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 410),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        w.title = "TokenStat Settings"
        w.delegate = self
        w.isReleasedWhenClosed = false
        let v = w.contentView!

        // ── Refresh interval ─────────────────────────────────

        label(v, "Refresh Interval", y: 376, bold: true)
        label(v, "Fetch new data every", y: 348, x: 20, w: 148)

        intervalField = NSTextField(frame: NSRect(x: 172, y: 344, width: 52, height: 24))
        intervalField.alignment      = .center
        intervalField.font           = .monospacedSystemFont(ofSize: 12, weight: .regular)
        intervalField.placeholderString = "5"
        v.addSubview(intervalField)

        label(v, "minutes", y: 348, x: 230, w: 80)
        label(v, "Minimum 1 · Maximum 60", y: 322, small: true)

        // ── Separator ─────────────────────────────────────────

        let box = NSBox(frame: NSRect(x: 0, y: 302, width: 360, height: 1))
        box.boxType = .separator
        v.addSubview(box)

        // ── Notifications ─────────────────────────────────────

        label(v, "Notifications", y: 278, bold: true)

        soundCheckbox = NSButton(checkboxWithTitle: "Play a sound when it turns green or red",
                                  target: nil, action: nil)
        soundCheckbox.frame = NSRect(x: 20, y: 250, width: 320, height: 20)
        v.addSubview(soundCheckbox)

        capsLockCheckbox = NSButton(checkboxWithTitle: "Blink the Caps Lock light",
                                    target: nil, action: nil)
        capsLockCheckbox.frame = NSRect(x: 20, y: 222, width: 250, height: 20)
        capsLockCheckbox.toolTip = "Built-in keyboard only. Blip = working, fast blink = needs permission, 3 flashes = ready."
        v.addSubview(capsLockCheckbox)

        let capsTestBtn = NSButton(title: "Test", target: self, action: #selector(onTestCapsLock))
        capsTestBtn.bezelStyle = .rounded
        capsTestBtn.controlSize = .small
        capsTestBtn.frame = NSRect(x: 280, y: 220, width: 60, height: 24)
        v.addSubview(capsTestBtn)

        // ── Separator ─────────────────────────────────────────

        let box3 = NSBox(frame: NSRect(x: 0, y: 202, width: 360, height: 1))
        box3.boxType = .separator
        v.addSubview(box3)

        // ── Remote sessions ───────────────────────────────────

        label(v, "Remote Claude Code (ssh)", y: 178, bold: true)

        label(v, "Host", y: 150, x: 20, w: 90)
        remoteHostField = NSTextField(frame: NSRect(x: 116, y: 146, width: 224, height: 24))
        remoteHostField.placeholderString = "myserver"
        v.addSubview(remoteHostField)

        remoteStatusLabel = label(v, "", y: 124, small: true)
        remoteStatusLabel.lineBreakMode = .byTruncatingTail
        NotificationCenter.default.addObserver(forName: .remoteSessionStatusChanged,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.renderRemoteStatus() }
        }

        // ── Separator ─────────────────────────────────────────

        let box4 = NSBox(frame: NSRect(x: 0, y: 118, width: 360, height: 1))
        box4.boxType = .separator
        v.addSubview(box4)

        // ── Follow ────────────────────────────────────────────

        label(v, "Follow", y: 94, bold: true)

        let igBtn = linkButton("Instagram", action: #selector(openInstagram),
                               frame: NSRect(x: 20, y: 64, width: 140, height: 26))
        v.addSubview(igBtn)

        let ghBtn = linkButton("GitHub", action: #selector(openGitHub),
                               frame: NSRect(x: 168, y: 64, width: 100, height: 26))
        v.addSubview(ghBtn)

        // ── Status / buttons ──────────────────────────────────

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.frame     = NSRect(x: 20, y: 34, width: 240, height: 18)
        statusLabel.font      = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        v.addSubview(statusLabel)

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(onCancel))
        cancel.frame       = NSRect(x: 216, y: 14, width: 72, height: 26)
        cancel.bezelStyle  = .rounded
        cancel.keyEquivalent = "\u{1b}"
        v.addSubview(cancel)

        let save = NSButton(title: "Save", target: self, action: #selector(onSave))
        save.frame       = NSRect(x: 296, y: 14, width: 52, height: 26)
        save.bezelStyle  = .rounded
        save.keyEquivalent = "\r"
        v.addSubview(save)

        self.window = w
    }

    // MARK: - Actions

    @objc private func onSave() {
        let raw = intervalField.stringValue.trimmingCharacters(in: .whitespaces)
        guard let v = Int(raw), (1...60).contains(v) else {
            statusLabel.stringValue = "Enter a number between 1 and 60."
            statusLabel.textColor   = .systemOrange
            return
        }

        ClaudeService.shared.refreshInterval = v
        ClaudeService.shared.refresh()
        ActivityMonitor.shared.soundOnChange = (soundCheckbox.state == .on)
        CapsLockLight.shared.enabled = (capsLockCheckbox.state == .on)
        CapsLockLight.shared.show(ActivityMonitor.shared.state)
        RemoteSessionWatcher.shared.host = remoteHostField.stringValue
            .trimmingCharacters(in: .whitespaces)
        statusLabel.stringValue = "Saved"
        statusLabel.textColor   = .systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.window?.close() }
    }

    @objc private func onCancel() { window?.close() }

    private func renderRemoteStatus() {
        let remote = RemoteSessionWatcher.shared
        switch remote.status {
        case .off:
            remoteStatusLabel.stringValue = "ssh alias or user@host · empty = this Mac only"
            remoteStatusLabel.textColor   = .secondaryLabelColor
        case .connecting:
            remoteStatusLabel.stringValue = remote.statusText
            remoteStatusLabel.textColor   = .secondaryLabelColor
        case .connected:
            remoteStatusLabel.stringValue = "● " + remote.statusText
            remoteStatusLabel.textColor   = .systemGreen
        case .failed:
            remoteStatusLabel.stringValue = remote.statusText
            remoteStatusLabel.textColor   = .systemRed
        }
        remoteStatusLabel.toolTip = remote.statusText
    }

    @objc private func onTestCapsLock() {
        CapsLockLight.shared.test(.blocked)
    }

    @objc private func openInstagram() {
        NSWorkspace.shared.open(URL(string: "https://www.instagram.com/luislacoste_")!)
    }

    @objc private func openGitHub() {
        NSWorkspace.shared.open(URL(string: "https://github.com/luislacoste")!)
    }

    // MARK: - Layout helpers

    @discardableResult
    private func label(_ v: NSView, _ text: String, y: CGFloat,
                       x: CGFloat = 20, w: CGFloat = 320,
                       bold: Bool = false, small: Bool = false) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.frame = NSRect(x: x, y: y, width: w, height: 20)
        if bold  { f.font      = .boldSystemFont(ofSize: 12) }
        if small { f.font      = .systemFont(ofSize: 11)
                   f.textColor = .secondaryLabelColor }
        v.addSubview(f)
        return f
    }

    private func linkButton(_ title: String, action: Selector, frame: NSRect) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.frame      = frame
        b.bezelStyle = .rounded
        return b
    }
}
