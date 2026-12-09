# Remote Claude Code sessions

If you run Claude Code on another machine (a home server, a cloud box, inside
tmux over ssh…), TokenStat can watch those sessions too. The menu bar
stoplight combines local and remote sessions: red if any needs permission,
yellow if any is working, green only when all are idle.

## Setup

1. **Key-based ssh.** TokenStat connects in the background and can't type a
   password, so this must work without prompting:

   ```bash
   ssh -o BatchMode=yes <host> true
   ```

   If it asks for a password, add your key with `ssh-copy-id <host>`. If it
   complains about the host key, run a normal `ssh <host>` once and accept it.

2. **Settings → Remote Claude Code (ssh) → Host.** Enter an alias from
   `~/.ssh/config` (e.g. `myserver`) or `user@host`, then Save.

The status line under the field (and the "Remote ·" line in the menu) shows
`Connected to <host>` or the ssh error. TokenStat reconnects by itself after
network drops or sleep.

The remote can be Linux or macOS; it only needs `bash`. Nothing gets installed
there — TokenStat streams a small read-only shell loop over the ssh connection
that watches `~/.claude/projects`.

## Optional: instant red

Without hooks, red appears after about 20 seconds of silence on a pending tool
call. To turn red the moment Claude asks for permission, add these hooks to
`~/.claude/settings.json` **on the remote machine** (the same ones work
locally). Merge them into an existing `"hooks"` object if you have one:

```json
{
  "hooks": {
    "Notification": [
      { "hooks": [ { "type": "command",
        "command": "grep -qi permission && date +%s > \"$HOME/.claude/.tokenstat-blocked\"; true" } ] }
    ],
    "PreToolUse": [
      { "matcher": "*", "hooks": [ { "type": "command",
        "command": "rm -f \"$HOME/.claude/.tokenstat-blocked\"" } ] }
    ],
    "UserPromptSubmit": [
      { "hooks": [ { "type": "command",
        "command": "rm -f \"$HOME/.claude/.tokenstat-blocked\"" } ] }
    ],
    "Stop": [
      { "hooks": [ { "type": "command",
        "command": "rm -f \"$HOME/.claude/.tokenstat-blocked\"" } ] }
    ]
  }
}
```
