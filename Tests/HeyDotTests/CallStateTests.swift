import AppKit
import Foundation
import Testing
import WebKit
@testable import HeyDotKit

private let dot = "https://chatgpt.com/dots/sol"

@MainActor private func fixtureBackend(_ html: String) async throws -> WebCallBackend {
    _ = NSApplication.shared
    let backend = WebCallBackend(log: Log(url: URL(fileURLWithPath: "/dev/null")), store: .nonPersistent())
    let view = backend.ensureView()
    view.loadHTMLString(html, baseURL: URL(string: dot))
    let deadline = Date().addingTimeInterval(10)
    while (view.isLoading || view.url == nil) && Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
    return backend
}

private let hydratingDotPage = """
<html><head><title>Sol</title></head><body><div id=app><a href="/auth/login">Log in</a></div><script>
const app = document.getElementById("app");
setTimeout(() => { app.innerHTML = "<p>Sol</p>"; }, 600);
setTimeout(() => {
  const b = document.createElement("button"); b.textContent = "Start call";
  b.onclick = () => b.setAttribute("aria-pressed", "true");
  app.appendChild(b);
}, 1200);
</script></body></html>
"""

@MainActor @Test func aSignedInDotPageThatStillHydratesIsNotSignedOut() async throws {
    let backend = try await fixtureBackend(hydratingDotPage)
    let result = await backend.check(dotURL: dot)
    #expect(result.outcome == "would-press", "got \(result.outcome)")
}

@MainActor private final class FakeClock {
    var now = ContinuousClock.now
    var poll: PagePoll {
        var p = PagePoll()
        p.now = { [unowned self] in self.now }
        p.pause = { [unowned self] in self.now += $0 }
        return p
    }
}

@MainActor @Test func pageReadingsSettleIntoTheRightOutcome() async {
    func settle(_ script: [String], loading: Int = 0, within: Duration = .seconds(8)) async -> String {
        let clock = FakeClock()
        var i = 0
        return await clock.poll.press(within: within) {
            defer { i += 1 }
            return PageRead(reply: ["outcome": script[min(i, script.count - 1)]], loading: i < loading, loadFailed: false)
        }.outcome
    }
    let brieflySignedOut = Array(repeating: "signed-out", count: 3) + ["not-found"]
    #expect(await settle(brieflySignedOut) == "not-found")
    #expect(await settle(brieflySignedOut + ["would-press"]) == "would-press")
    #expect(await settle(["signed-out"]) == "signed-out")
    #expect(await settle(["signed-out"], loading: 1000) == "timeout")
    #expect(await settle(["signed-out", "not-found", "signed-out", "not-found"], within: .seconds(1)) == "not-found")
    #expect(await settle(["ambiguous"]) == "ambiguous")
    #expect(await settle(["not-found"]) == "not-found")
    #expect(await settle(["not-visible"]) == "hidden")
}

@MainActor @Test func aClickWithoutALiveMicrophoneIsNotACall() async throws {
    let backend = try await fixtureBackend("""
    <html><body><button onclick="this.setAttribute('aria-pressed','true')">Start call</button></body></html>
    """)
    _ = try await backend.ensureView().callAsyncJavaScript(
        "Object.defineProperty(document, 'visibilityState', {get: () => 'visible', configurable: true}); return true",
        in: nil, contentWorld: .defaultClient)
    backend.connectTimeout = .milliseconds(600)
    let result = await backend.call(dotURL: dot, wakeAt: Date())
    #expect(result.outcome == "no-mic", "got \(result.outcome)")
    #expect(!result.connected && !backend.inCall)
}

@MainActor @Test func onlyALiveMicrophoneCountsAsConnected() async {
    func connect(_ script: [Bool?]) async -> String {
        let clock = FakeClock()
        var i = 0
        return await clock.poll.connection(within: .seconds(2)) {
            defer { i += 1 }
            return script[min(i, script.count - 1)]
        }
    }
    #expect(await connect([false]) == "no-mic")
    #expect(await connect([false, false, true]) == "connected")
    #expect(await connect([false, nil]) == "cancelled")
}

@MainActor @Test func wakeAndTryACallShareOneCallState() async {
    let web = FakeWeb()
    var s = AppSettings(); s.dotURL = dot; s.onboarded = true
    let app = AppModel(settings: s, engine: FakeEngine(), enroller: FakeEnroller(), web: web,
                       hooks: QARender.fakeHooks(), store: nil, log: Log(url: URL(fileURLWithPath: "/dev/null")))
    let flow = OnboardingModel(app: app, tuner: FakeTuner())
    for (outcome, succeeds) in [("signed-out", false), ("not-found", false), ("pressed", false), ("no-mic", false), ("connected", true)] {
        web.outcome = outcome
        await flow.realTestCall()
        #expect(flow.testResult == app.lastResult, "\(outcome)")
        #expect((app.status == .listening) == succeeds, "\(outcome)")
    }
    web.inCall = true
    await flow.realTestCall()
    #expect(flow.testResult?.outcome == "disabled" && web.calls.count == 5)
}
