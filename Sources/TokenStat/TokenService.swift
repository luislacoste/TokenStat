import AppKit
import os

// Reads Claude usage from the Anthropic OAuth API:
//   GET https://api.anthropic.com/api/oauth/usage
// The OAuth token is retrieved from the macOS Keychain where Claude Code stores it.
// Polls every 5 minutes; backs off to 15 minutes after HTTP 429.
// The token is re-read from the Keychain on every fetch. A failed fetch is retried up to 3 attempts.
// Refreshes right after the Mac wakes, and a watchdog restarts the poll loop if it ever stalls.
// Each fetch is logged: log show --predicate 'subsystem == "com.tokenstat.app"' --last 1h

@MainActor
final class ClaudeService {
    static let shared = ClaudeService()
    private init() {}

    private(set) var snapshot: UsageSnapshot = .empty
    private(set) var lastError: String?
    var onUpdate: (() -> Void)?

    private var pollTask: Task<Void, Never>?
    private var watchdog: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var lastAttempt = Date()
    private let log = Logger(subsystem: "com.tokenstat.app", category: "usage")

    // User-configurable refresh interval (minutes), clamped 1–60, default 5
    var refreshInterval: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: "refresh_interval")
            return v > 0 ? v : 5
        }
        set { UserDefaults.standard.set(max(1, min(60, newValue)), forKey: "refresh_interval") }
    }

    private var normalNs:  UInt64 { UInt64(refreshInterval) * 60 * 1_000_000_000 }
    private let backoffNs: UInt64 = 15 * 60 * 1_000_000_000
    // After any other failure (expired token, network down) try again soon instead of
    // waiting a full refresh interval: a fresh `claude login` should show up within seconds.
    private let errorRetryNs: UInt64 = 30 * 1_000_000_000

    // MARK: - Lifecycle

    func start() {
        pollTask?.cancel()
        lastAttempt = Date()
        pollTask = Task { await self.fetchLoop() }

        // After sleep the pending Task.sleep can run late (or a request can die with the
        // network), so fetch fresh data as soon as the Mac wakes.
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.log.notice("Mac woke — restarting poll loop")
                    self?.start()
                }
            }
        }

        // Watchdog: if no fetch has started for well over an interval, the loop is stuck.
        if watchdog == nil {
            let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkStalled() }
            }
            RunLoop.main.add(t, forMode: .common)
            watchdog = t
        }
    }

    func stop() {
        pollTask?.cancel()
        watchdog?.invalidate()
        watchdog = nil
    }

    private func checkStalled() {
        let limit = TimeInterval(refreshInterval * 60) * 2 + 60
        let idle  = Date().timeIntervalSince(lastAttempt)
        guard idle > max(limit, 15 * 60 + 60) else { return }   // allow for the 429 back-off
        log.error("Poll loop stalled for \(Int(idle)) s — restarting")
        start()
    }

    func refresh() { Task { await self.fetch() } }

    // MARK: - Poll loop

    private func fetchLoop() async {
        var delay: UInt64 = 0
        while !Task.isCancelled {
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            if Task.isCancelled { break }
            let rateLimited = await fetch()
            delay = rateLimited ? backoffNs : (lastError != nil ? errorRetryNs : normalNs)
        }
    }

    // A failed fetch is tried again right away, up to this many attempts in total.
    private let maxAttempts = 3
    private let retryDelayNs: UInt64 = 3 * 1_000_000_000   // 3 s, then 6 s

    // Returns true when the server rate-limited us (back off).
    @discardableResult
    private func fetch() async -> Bool {
        lastAttempt = Date()
        var failure: NSError?
        for attempt in 1...maxAttempts {
            do {
                let token    = try accessToken()
                let response = try await fetchOAuthUsage(token: token)

                snapshot = UsageSnapshot(
                    fiveHourUtilization:      Int(response.fiveHour?.utilization     ?? 0),
                    sevenDayUtilization:      Int(response.sevenDay?.utilization     ?? 0),
                    sevenDaySonnetUtilization: response.sevenDaySonnet.map { Int($0.utilization) },
                    fiveHourResetIn:  response.fiveHour?.resetsAtDate.map  { formatTimeRemaining(until: $0) },
                    sevenDayResetIn:  response.sevenDay?.resetsAtDate.map  { formatTimeRemaining(until: $0) },
                    lastUpdated: Date()
                )
                lastError = nil
                log.notice("Usage updated: 5h \(self.snapshot.fiveHourUtilization)%, 7d \(self.snapshot.sevenDayUtilization)%")
                onUpdate?()
                return false

            } catch let err as NSError {
                failure = err
                log.error("Fetch attempt \(attempt) failed: \(err.code) \(err.localizedDescription, privacy: .public)")
                if err.code == 429 { break }       // rate limited: retrying now would only make it worse
                if attempt < maxAttempts, !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: retryDelayNs * UInt64(attempt))
                }
            }
        }

        guard let err = failure else { return false }
        if err.code == 401 {
            lastError = "Auth token expired — will retry"
            onUpdate?()
            return false
        }
        if err.code == 429 {
            lastError = "Rate limited — retrying in 15 min"
            onUpdate?()
            return true
        }
        lastError = err.localizedDescription
        onUpdate?()
        return false
    }

    // MARK: - Keychain

    // Read on every fetch, never cached: Claude Code rotates the token and `claude login`
    // can switch accounts, and a cached token keeps working (showing stale usage) for hours.
    private func accessToken() throws -> String {
        try readOAuthAccessToken()
    }

    // MARK: - API

    private func fetchOAuthUsage(token: String) async throws -> OAuthUsageResponse {
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        req.setValue("Bearer \(token)",  forHTTPHeaderField: "Authorization")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        req.timeoutInterval = 20   // never let a dead connection hang the poll loop

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "OAuthUsage", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(body)"])
        }
        do {
            return try JSONDecoder().decode(OAuthUsageResponse.self, from: data)
        } catch {
            let rawBody = String(data: data, encoding: .utf8) ?? "<unreadable>"
            throw NSError(domain: "OAuthUsage", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "JSON decode error: \(error)\nResponse: \(rawBody)"
            ])
        }
    }
}

// MARK: - Claude Code Keychain helper

private struct KeychainCredentials: Decodable {
    let claudeAiOauth: OAuthData
    struct OAuthData: Decodable { let accessToken: String }
}

// Reads the token via /usr/bin/security instead of SecItemCopyMatching.
// Claude Code stores its credentials with that same binary, so `security`
// is already on the keychain item's ACL — the read is always silent.
private func readOAuthAccessToken() throws -> String {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    proc.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
    let out = Pipe()
    proc.standardOutput = out
    proc.standardError  = Pipe()
    try proc.run()
    proc.waitUntilExit()

    let data = out.fileHandleForReading.readDataToEndOfFile()
    guard proc.terminationStatus == 0,
          let json = String(data: data, encoding: .utf8)?
              .trimmingCharacters(in: .whitespacesAndNewlines),
          !json.isEmpty else {
        throw NSError(domain: "Keychain", code: Int(proc.terminationStatus), userInfo: [
            NSLocalizedDescriptionKey:
                "Claude Code credentials not found in Keychain. " +
                "Make sure Claude Code is installed and you are logged in."
        ])
    }
    let creds = try JSONDecoder().decode(KeychainCredentials.self, from: Data(json.utf8))
    return creds.claudeAiOauth.accessToken
}
