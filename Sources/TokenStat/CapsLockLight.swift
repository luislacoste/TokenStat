import AppKit
import IOKit.hid

// Optional: mirrors the stoplight on the Caps Lock LED of the built-in keyboard.
//   working → a short blip every 1.5 s
//   blocked → steady fast blink
//   ready   → three quick flashes, then back to normal
// Only the LED is driven — Caps Lock itself is never toggled. If the user has
// Caps Lock on, the light is left alone. Uses IOHIDEventSystemClient, which is
// exported by IOKit but not in the public headers, so a macOS update could
// break it; every call fails soft.
final class CapsLockLight: @unchecked Sendable {
    static let shared = CapsLockLight()
    private init() {}

    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "caps_lock_light") }
        set {
            UserDefaults.standard.set(newValue, forKey: "caps_lock_light")
            if !newValue { set(pattern: []) }
        }
    }

    // ── Public API ───────────────────────────────────────

    func show(_ activity: ClaudeActivity) {
        guard enabled else { return }
        set(pattern: Self.pattern(for: activity), repeating: activity != .ready)
    }

    // Plays a pattern for a few seconds regardless of the setting (Settings → Test).
    func test(_ activity: ClaudeActivity, seconds: TimeInterval = 4) {
        set(pattern: Self.pattern(for: activity), repeating: true, until: Date() + seconds)
    }

    func shutdown() {
        set(pattern: [])
        lock.lock(); defer { lock.unlock() }
        writeLED("Auto")
    }

    // ── Patterns: (LED on?, seconds) ─────────────────────

    private static func pattern(for activity: ClaudeActivity) -> [(Bool, TimeInterval)] {
        switch activity {
        case .working: return [(true, 0.12), (false, 1.38)]
        case .blocked: return [(true, 0.25), (false, 0.25)]
        case .ready:   return [(true, 0.1), (false, 0.12), (true, 0.1), (false, 0.12), (true, 0.1), (false, 0.1)]
        }
    }

    // ── Player thread ────────────────────────────────────

    private let lock = NSCondition()
    private var steps: [(Bool, TimeInterval)] = []
    private var repeating = false
    private var deadline: Date?
    private var version = 0
    private var thread: Thread?

    private func set(pattern: [(Bool, TimeInterval)], repeating: Bool = false, until: Date? = nil) {
        lock.lock()
        steps = pattern
        self.repeating = repeating
        deadline = until
        version += 1
        if thread == nil, !pattern.isEmpty {
            let t = Thread { [weak self] in self?.run() }
            t.name = "TokenStat.CapsLockLight"
            t.qualityOfService = .userInteractive
            thread = t
            t.start()
        }
        lock.signal()
        lock.unlock()
    }

    private func run() {
        lock.lock()
        while true {
            let v = version
            if steps.isEmpty || Self.capsLockIsOn {
                writeLED("Auto")
                if steps.isEmpty { lock.wait() } else { _ = lock.wait(until: Date() + 0.5) }
                continue
            }
            if let d = deadline, Date() >= d {
                steps = []; deadline = nil
                continue
            }
            var interrupted = false
            for (on, dur) in steps {
                writeLED(on ? "On" : "Off")
                _ = lock.wait(until: Date() + dur)
                if version != v { interrupted = true; break }
            }
            if !interrupted, !repeating { steps = [] }
        }
    }

    private static var capsLockIsOn: Bool {
        NSEvent.modifierFlags.contains(.capsLock)
    }

    // ── HID access (private IOKit symbols) ───────────────

    // The service objects point back into the client, so the client must stay
    // alive as long as they are used (releasing it crashes inside IOKit).
    private var client: AnyObject?
    private var keyboards: [AnyObject]?

    // Called with `lock` held.
    private func writeLED(_ value: String) {
        if keyboards == nil { keyboards = builtInKeyboards() }
        for kb in keyboards ?? [] {
            _ = hidServiceSetProperty(kb, "HIDCapsLockLED" as CFString, value as CFString)
        }
    }

    private func builtInKeyboards() -> [AnyObject] {
        // Type 2 = passive client: can set service properties, can't read keystrokes.
        if client == nil { client = hidClientCreate(kCFAllocatorDefault, 2, nil)?.takeRetainedValue() }
        guard let client,
              let services = hidClientCopyServices(client)?.takeRetainedValue() as? [AnyObject]
        else { return [] }
        return services.filter { s in
            hidServiceConformsTo(s, 0x01, 0x06).boolValue &&   // Generic Desktop / Keyboard
            (hidServiceCopyProperty(s, "Built-In" as CFString)?.takeRetainedValue() as? Bool ?? false)
        }
    }
}

@_silgen_name("IOHIDEventSystemClientCreateWithType")
private func hidClientCreate(_ allocator: CFAllocator?, _ type: Int32, _ props: CFDictionary?) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDEventSystemClientCopyServices")
private func hidClientCopyServices(_ client: AnyObject) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientConformsTo")
private func hidServiceConformsTo(_ service: AnyObject, _ page: UInt32, _ usage: UInt32) -> DarwinBoolean
@_silgen_name("IOHIDServiceClientCopyProperty")
private func hidServiceCopyProperty(_ service: AnyObject, _ key: CFString) -> Unmanaged<AnyObject>?
@_silgen_name("IOHIDServiceClientSetProperty")
private func hidServiceSetProperty(_ service: AnyObject, _ key: CFString, _ value: AnyObject) -> DarwinBoolean
