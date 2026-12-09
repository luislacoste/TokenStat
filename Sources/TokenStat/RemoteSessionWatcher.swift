import Foundation

extension Notification.Name {
    static let remoteSessionStatusChanged = Notification.Name("RemoteSessionStatusChanged")
}

// Streams Claude Code session state from another machine over ssh, for
// sessions running there (e.g. inside tmux on a home server). A small shell
// loop runs on the remote host and, whenever the newest session file or the
// blocked marker changes, prints a frame:
//   @@F <remote now> <marker mtime> <session mtime>
//   <last few user/assistant JSONL lines>
//   @@E
// plus an "@@H" heartbeat every ~10 s so an orphaned ssh notices and exits.
// Needs key-based ssh auth (BatchMode — no password prompt possible) and bash
// on the remote. Works with Linux and macOS remotes.
final class RemoteSessionWatcher: @unchecked Sendable {
    static let shared = RemoteSessionWatcher()
    private init() {}

    struct Snapshot {
        let markerMtime:  Date?     // converted to the local clock
        let sessionMtime: Date?
        let lines: [String]
    }

    enum Status: Equatable {
        case off
        case connecting
        case connected
        case failed(String)
    }

    // ssh host (alias from ~/.ssh/config or user@host). Empty = disabled.
    var host: String {
        get { UserDefaults.standard.string(forKey: "remote_ssh_host") ?? "" }
        set {
            guard newValue != host else { return }
            UserDefaults.standard.set(newValue, forKey: "remote_ssh_host")
            start()
        }
    }

    var snapshot: Snapshot? {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    var status: Status {
        lock.lock(); defer { lock.unlock() }
        return currentStatus
    }

    // One-line description for the menu and Settings.
    var statusText: String {
        switch status {
        case .off:              return "Off"
        case .connecting:       return "Connecting to \(host)…"
        case .connected:        return "Connected to \(host)"
        case .failed(let why):  return "\(host): \(why)"
        }
    }

    private let lock = NSLock()
    private var current: Snapshot?
    private var currentStatus: Status = .off
    private var process: Process?
    private var generation = 0
    private var buffer = Data()
    private var lastStderr = ""
    private var frame: (now: Double, marker: Double, session: Double, lines: [String])?

    private static let script = #"""
    p="$HOME/.claude/projects"; mk="$HOME/.claude/.tokenstat-blocked"; last=""; n=0
    if [ "$(uname)" = Darwin ]; then
      newest() { find "$p" -name '*.jsonl' -exec stat -f '%m %N' {} + 2>/dev/null | sort -n | tail -n 1; }
      mtime()  { stat -f %m "$1" 2>/dev/null || echo 0; }
    else
      newest() { find "$p" -name '*.jsonl' -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -n 1; }
      mtime()  { stat -c %Y "$1" 2>/dev/null || echo 0; }
    fi
    while :; do
      f=$(newest)
      m=$(mtime "$mk")
      key="$f|$m"
      if [ "$key" != "$last" ]; then
        last=$key
        t=${f%% *}
        echo "@@F $(date +%s) $m ${t:-0}"
        [ -n "$f" ] && tail -c 262144 "${f#* }" | grep -E '"type": ?"(user|assistant)"' | tail -n 5
        echo "@@E"
      fi
      # Heartbeat: if TokenStat died without closing ssh, this write fails and ends the loop.
      n=$((n + 1)); [ $((n % 10)) -eq 0 ] && echo "@@H"
      sleep 1
    done
    """#

    func start() {
        stop()
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else { return }

        lock.lock()
        generation += 1
        let gen = generation
        buffer = Data()
        frame = nil
        lastStderr = ""
        lock.unlock()
        // Keep showing the last failure while retrying instead of flickering.
        if case .failed = status {} else { setStatus(.connecting) }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10",
                       "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2",
                       h, "bash -s"]
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardError  = err
        p.standardInput  = inp

        out.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let data = fh.availableData
            if data.isEmpty { fh.readabilityHandler = nil; return }
            self?.ingest(data, gen: gen)
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let data = fh.availableData
            if data.isEmpty { fh.readabilityHandler = nil; return }
            guard let self else { return }
            let lines = String(decoding: data, as: UTF8.self)
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard let line = lines.last else { return }
            self.lock.lock()
            if gen == self.generation { self.lastStderr = line }
            self.lock.unlock()
        }
        p.terminationHandler = { [weak self] proc in
            guard let self else { return }
            self.lock.lock()
            let stale = gen != self.generation
            let wasConnected = self.currentStatus == .connected
            let reason = self.lastStderr
            if !stale { self.current = nil; self.process = nil }
            self.lock.unlock()
            guard !stale else { return }

            let why: String
            if wasConnected        { why = "connection lost — retrying…" }
            else if !reason.isEmpty { why = reason }
            else                    { why = "ssh exited with code \(proc.terminationStatus)" }
            self.setStatus(.failed(why))

            // Reconnect after a short pause (network drop, laptop sleep, …).
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                self.lock.lock()
                let still = gen == self.generation
                self.lock.unlock()
                if still { self.start() }
            }
        }

        do {
            try p.run()
        } catch {
            setStatus(.failed(error.localizedDescription))
            return
        }
        lock.lock(); process = p; lock.unlock()
        inp.fileHandleForWriting.write(Data(Self.script.utf8))
        try? inp.fileHandleForWriting.close()
    }

    func stop() {
        lock.lock()
        generation += 1
        let p = process
        process = nil
        current = nil
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
        if host.trimmingCharacters(in: .whitespaces).isEmpty { setStatus(.off) }
    }

    private func setStatus(_ s: Status) {
        lock.lock()
        let changed = s != currentStatus
        currentStatus = s
        lock.unlock()
        guard changed else { return }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .remoteSessionStatusChanged, object: nil)
        }
    }

    // MARK: - Frame parsing

    private func ingest(_ data: Data, gen: Int) {
        lock.lock()
        guard gen == generation else { lock.unlock(); return }
        var gotFrame = false
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            let line = String(decoding: lineData, as: UTF8.self)

            if line.hasPrefix("@@F ") {
                let f = line.split(separator: " ").dropFirst().compactMap { Double($0) }
                frame = f.count == 3 ? (f[0], f[1], f[2], []) : nil
            } else if line == "@@E" {
                guard let fr = frame else { continue }
                // Shift remote timestamps onto the local clock to cancel out skew.
                let skew = Date().timeIntervalSince1970 - fr.now
                let date: (Double) -> Date? = { $0 > 0 ? Date(timeIntervalSince1970: $0 + skew) : nil }
                current = Snapshot(markerMtime: date(fr.marker),
                                   sessionMtime: date(fr.session),
                                   lines: fr.lines)
                frame = nil
                gotFrame = true
            } else if frame != nil {
                frame?.lines.append(line)
            }
        }
        lock.unlock()
        if gotFrame { setStatus(.connected) }
    }
}
