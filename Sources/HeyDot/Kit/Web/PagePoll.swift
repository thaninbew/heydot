import Foundation

struct PageRead {
    let reply: [String: Any]
    let loading: Bool
    let loadFailed: Bool
}

@MainActor
struct PagePoll {
    var interval: Duration = .milliseconds(200)
    var signedOutHold: Duration = .milliseconds(1500)
    var now: () -> ContinuousClock.Instant = { .now }
    var pause: (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    func press(within: Duration, read: () async -> PageRead?) async -> (outcome: String, reply: [String: Any]) {
        let deadline = now() + within
        var signedOutSince: ContinuousClock.Instant?
        while true {
            guard let page = await read() else { return ("timeout", [:]) }
            if page.loadFailed && !page.loading { return ("load-failed", page.reply) }
            let outcome = page.reply["outcome"] as? String ?? "error"
            let time = now()
            signedOutSince = outcome == "signed-out" && !page.loading ? (signedOutSince ?? time) : nil
            switch outcome {
            case "pressed", "would-press", "challenge", "ambiguous", "disabled": return (outcome, page.reply)
            case "wrong-dot" where !page.loading: return (outcome, page.reply)
            case "signed-out" where signedOutSince.map { time - $0 >= signedOutHold } ?? false: return (outcome, page.reply)
            default: break
            }
            if time >= deadline {
                let settled = switch outcome {
                case "not-visible": "hidden"
                case "not-found": "not-found"
                default: "timeout"
                }
                return (settled, page.reply)
            }
            await pause(interval)
        }
    }

    /// Polls `read` until it reports a connection: "connected", "no-mic" at the deadline, "cancelled" on nil.
    func connection(within: Duration, read: () async -> Bool?) async -> String {
        let deadline = now() + within
        while true {
            guard let connected = await read() else { return "cancelled" }
            if connected { return "connected" }
            if now() >= deadline { return "no-mic" }
            await pause(interval)
        }
    }
}
