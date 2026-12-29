# TokenStat

<img src="Resources/AppIcon.png" width="128" alt="TokenStat icon">

A lightweight macOS menu bar app that shows your Claude usage limits in real time and a stoplight for what Claude Code is doing right now.

Reads usage directly from the Anthropic OAuth API using the credentials Claude Code already stores in your Keychain — no API key, no configuration beyond `claude login`.

## What it shows

**Usage limits** (menu bar bar + menu):

- **Current Session** — utilization for the active 5-hour rolling window
- **7-Day Window** — utilization across the past 7 days
- **7-Day Sonnet** — Sonnet-specific utilization for the past 7 days

Each section shows a color-coded progress bar (green → red) and a countdown to the next reset.

**Claude Code stoplight** (next to the bar in the menu bar):

| Light | Meaning |
|-------|---------|
| 🟢 Green | Ready — Claude finished its turn and is waiting for your prompt |
| 🟡 Yellow | Working — thinking, generating or running a tool |
| 🔴 Red | Blocked — Claude is waiting for you to approve a permission prompt |

The state is read from Claude Code's session logs in `~/.claude/projects`, polled every second.

## Settings

Menu bar icon → **Settings…**

| Setting | What it does |
|---------|--------------|
| Refresh Interval | How often usage is fetched (1–60 minutes, default 5) |
| Play a sound when it turns green or red | Plays a system sound on ready (Glass) and blocked (Sosumi). No notification banner. |
| Blink the Caps Lock light | Uses the Caps Lock LED on a MacBook's built-in keyboard as a second stoplight: a short blip every 1.5 s while working, fast blink when Claude needs permission, three quick flashes when it's ready. Caps Lock itself is never turned on. **Test** previews it. |
| Remote Claude Code (ssh) | Also watch Claude Code sessions on another machine. See [REMOTE.md](REMOTE.md). |

## Optional: instant red

Without extra setup, red appears after ~20 s of silence on a pending tool call. To turn red the instant Claude asks for permission, add the hooks listed in [REMOTE.md → Optional: instant red](REMOTE.md#optional-instant-red) to `~/.claude/settings.json` (on this Mac, and on any remote you watch).

## Optional: remote sessions over ssh

Running Claude Code on another machine (a server, inside tmux over ssh…)? TokenStat can watch those sessions too and combine them into the same stoplight. See [REMOTE.md](REMOTE.md).

## Requirements

- macOS 13 or later
- [Claude Code](https://claude.ai/code) installed and logged in (`claude login`)
- Swift toolchain (Xcode or Command Line Tools) to build

## Build & run

```bash
bash build.sh
open TokenStat.app
```

To install: `cp -r TokenStat.app /Applications/`

## For contributors and AI agents

See [AGENTS.md](AGENTS.md) for the architecture, file map, conventions and how to verify changes.

## Versioning

TokenStat uses **Semantic Versioning**: `MAJOR.MINOR.PATCH`

| Number | When it changes | Example |
|--------|----------------|---------|
| **MAJOR** | A breaking change — the app works differently in a way that isn't backwards compatible, or a fundamental redesign | `1.x.x` → `2.0.0` |
| **MINOR** | A new feature added in a backwards-compatible way — something new you can use without changing how you already use the app | `1.0.x` → `1.1.0` |
| **PATCH** | A bug fix or small improvement — behavior is corrected but nothing new is added | `1.0.0` → `1.0.1` |

Current version: **1.0.0**

## Author

Made by Luis Lacoste

- Instagram: [@luislacoste_](https://www.instagram.com/luislacoste_)
- GitHub: [luislacoste](https://github.com/luislacoste)
