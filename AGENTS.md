# AGENTS.md

Guide for AI coding agents (and humans) working on TokenStat. User-facing docs are in [README.md](README.md) and [REMOTE.md](REMOTE.md).

## What this is

A macOS menu bar app (AppKit, no SwiftUI, no Xcode project) built with Swift Package Manager. It shows:

1. Claude usage limits (5-hour, 7-day, 7-day Sonnet) from the Anthropic OAuth usage API.
2. A stoplight for Claude Code's current activity (ready / working / blocked), from local session logs and optionally a remote machine over ssh.

No dock icon (`.accessory` activation policy, `LSUIElement`). No third-party dependencies.

## Build, run, verify

```bash
swift build                 # fast compile check (debug)
bash build.sh               # release build + TokenStat.app bundle (+ codesign if a "TokenStat" cert exists)
pkill -x TokenStat; open TokenStat.app   # restart the running app after a rebuild
```

There is no test suite. Verify by building, relaunching, and checking behavior. UI can't be inspected from a terminal, so ask the user to confirm visual changes rather than taking screenshots.

## File map (`Sources/TokenStat/`)

| File | Responsibility |
|------|----------------|
| `main.swift` | App bootstrap; minimal main menu so Cmd+C/V/X/A work in Settings text fields |
| `AppDelegate.swift` | Creates `StatusBarController`; stops services on quit |
| `TokenService.swift` | `ClaudeService`: polls `GET https://api.anthropic.com/api/oauth/usage`, backs off to 15 min on HTTP 429. Re-reads the Keychain token on every fetch (never cached). Retries a failed fetch up to 3 attempts (3 s, then 6 s apart); if it still fails (other than 429), the next poll is in 30 s. Each request has a 20 s timeout; it refreshes on wake, and a 60 s watchdog restarts a stalled loop. Logs each fetch to the unified log: `/usr/bin/log show --predicate 'subsystem == "com.tokenstat.app"' --last 1h` |
| `Models.swift` | Usage response / snapshot models |
| `ActivityMonitor.swift` | Stoplight state machine. Ticks every 1 s, classifies the newest session JSONL, combines local + remote state, plays sounds, drives the Caps Lock light |
| `RemoteSessionWatcher.swift` | Optional: streams session state from a remote host over a long-lived `ssh <host> bash -s` |
| `StatusBarController.swift` | Menu bar icon (usage bar + stoplight drawing) and the dropdown menu |
| `SettingsWindowController.swift` | `SettingsPanel`: hand-laid-out `NSWindow` (absolute frames, y measured from the bottom) |
| `CapsLockLight.swift` | Optional: mirrors the stoplight on the built-in keyboard's Caps Lock LED (blip = working, fast blink = blocked, 3 flashes = ready). Writes the `HIDCapsLockLED` property via private `IOHIDEventSystemClient` symbols (`@_silgen_name`); never toggles Caps Lock, backs off while Caps Lock is on, restores `Auto` on quit |

App icon: `scripts/make-icon.swift` draws it in code and writes `Resources/AppIcon.icns` (bundled by `build.sh`) and `Resources/AppIcon.png` (README preview). Edit the script and run `swift scripts/make-icon.swift` to change it; don't hand-edit the generated files.

## Stoplight logic (`ActivityMonitor`)

Inputs: the newest `*.jsonl` under `~/.claude/projects` and the marker file `~/.claude/.tokenstat-blocked`.

1. Marker modified within 30 min → **blocked** (written by a Claude Code `Notification` hook on permission prompts; removed by `PreToolUse`, `UserPromptSubmit`, `Stop` hooks — see REMOTE.md for the JSON).
2. No session, or newest session older than 30 min → **ready**.
3. Otherwise walk the file tail backwards, skipping bookkeeping entries, to the last `user`/`assistant` entry:
   - assistant with `text` → ready
   - assistant with `thinking`, or user `tool_result` → working
   - assistant `tool_use` → working if written ≤ 20 s ago, else blocked (likely a permission prompt)
   - user prompt → working for up to 2 min, then ready
4. Local and remote states are merged by urgency: blocked > working > ready.

Sound and the Caps Lock light change on state transitions only (in `tick()`).

## Remote sessions (`RemoteSessionWatcher`)

- Runs `/usr/bin/ssh -o BatchMode=yes … <host> bash -s` and writes a small read-only shell loop to its stdin. Nothing is installed on the remote.
- The loop prints a frame only when the newest session file or the marker changes:
  `@@F <remote now> <marker mtime> <session mtime>`, the last ≤5 user/assistant JSONL lines, then `@@E`. It prints `@@H` every ~10 s as a heartbeat so an orphaned ssh exits on SIGPIPE.
- Remote timestamps are shifted onto the local clock using `<remote now>` (clock-skew safe).
- Linux (`find -printf`, `stat -c`) and macOS (`stat -f`) remotes are both supported.
- Reconnects 5 s after the process exits. Status (`off / connecting / connected / failed(reason)`) is posted via `Notification.Name.remoteSessionStatusChanged`; the menu and Settings observe it. The failure reason is ssh's last stderr line.

## Persistent settings (UserDefaults, domain `com.tokenstat.app`)

| Key | Type | Meaning |
|-----|------|---------|
| `refresh_interval` | Int | Usage poll interval in minutes (1–60, default 5) |
| `sound_on_change` | Bool | Play a sound on green/red |
| `caps_lock_light` | Bool | Blink the Caps Lock LED with the stoplight |
| `remote_ssh_host` | String | ssh host to watch; empty = disabled |

## Conventions and constraints

- **Keychain:** read the Claude Code OAuth token by running the `security` CLI as a subprocess. Do **not** use `SecItemCopyMatching` — it triggers Keychain password prompts.
- **No macOS notification banners:** alerts are sound-only (`NSSound`) by design. Don't reintroduce `UserNotifications`.
- **Never commit secrets or personal data:** no tokens, chat ids, hostnames, IPs, or user paths in code, docs or examples. Use placeholders (`<host>`, `myserver`, `123456789`).
- Match the existing style: section comments like `// ── Name ───`, `@MainActor` singletons with `static let shared`, settings as computed properties over `UserDefaults`.
- Settings window layout uses absolute frames; when adding a row, grow the window height and shift the rows above it up by the same amount.
- `TokenStat.app/` and `.build/` are build artifacts (gitignored).

## Branches

- `main` — macOS app.
- `linux` — a separate Linux tray port (`TrayController.swift`); not merged into `main`.
