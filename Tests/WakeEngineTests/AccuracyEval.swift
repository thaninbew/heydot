import Accelerate
import CSherpa
import Foundation
import Testing
@testable import WakeEngine

// Offline, reproducible wake phrase accuracy harness. Gated: it returns at once unless HEYDOT_EVAL=1, so a normal
// `swift test` stays fast and never synthesizes speech.
//
//   HEYDOT_EVAL=1 swift test --filter wakeAccuracyEval 2>&1 | grep 'EVAL|'
//
// Speech comes from macOS `say` (synthetic voices, no personal recordings), cached outside the repository under
// HEYDOT_EVAL_CACHE (default /tmp/heydot-eval-cache), keyed by voice, rate and text, so reruns skip synthesis.
// Noisy copies are mixed deterministically (seeded) at run time. This file simulates the current tuning screen:
// a take counts when it is plausible and agrees with the user's other takes (`Takes`), until four agree.

private enum AccuracyEval {
    // MARK: Corpus

    /// English voices with varied accents and genders; novelty voices are skipped.
    static let voices = AmbientSpeech.voices
    static let testRates = [140, 175, 210]
    /// Rushed speech: `say` runs the words together at these rates, with no pause after "hey".
    static let fastRates = [260, 320]
    static let enrollRates = [150, 165, 190, 200]
    /// Further attempts when a sample doesn't tick (the user says it again).
    static let retryRates = [155, 180, 195, 205]
    /// Rate for the bug flow's mistaken "hey john" take.
    static let negativeRate = 165
    static let babbleRate = 175, tvRate = 175
    /// Varied tuning: two takes said normally, then quieter, turned away, louder ("!") and as a question ("?").
    static let variedRate = 175

    /// HEYDOT_EVAL_PHRASES (comma-separated) and HEYDOT_EVAL_SCENARIOS (Scenario names) narrow a run while iterating.
    static let phrases = only("HEYDOT_EVAL_PHRASES") ?? ["hey luminaropolis", "hey tray", "hey trey", "hey dot", "hey nova", "hey maximilian"]
    static let scenarios = only("HEYDOT_EVAL_SCENARIOS")?.compactMap { name in Scenario.allCases.first { "\($0)" == name } } ?? Scenario.allCases
    static func only(_ key: String) -> [String]? {
        ProcessInfo.processInfo.environment[key].map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
    }
    /// Similar-sounding names per phrase. Homophone spellings of the phrase itself ("hey tray") are not confusables.
    static let similar: [String: [String]] = [
        "hey luminaropolis": ["hey lumina", "hey lunar", "hey metropolis"],
        "hey tray": ["hey ray", "hey troy", "hey dre"],
        "hey trey": ["hey ray", "hey troy", "hey dre"],
        "hey dot": ["hey don", "hey doc", "hey dad"],
        "hey nova": ["hey noah", "hey nora", "hey nolan"],
        "hey maximilian": ["hey max", "hey maxwell", "hey million"],
        // Names whose sound-alikes are shorter spellings (HEYDOT_EVAL_PHRASES only).
        "hey lee": ["hey lets go", "hey leslie", "hey lemon"],
        "hey bee": ["hey ben", "hey becky", "hey beth"],
        "hey doot": ["hey dot", "hey don", "hey dude"],
        "hey jerry": ["hey jenny", "hey jeff", "hey gary"],
    ]
    static let sentences = ["i'm making a cup of coffee", "hey what time is it", "let's watch the game tonight"]

    static func name(_ phrase: String) -> String {
        phrase.split(separator: " ").dropFirst().joined(separator: " ")
    }
    /// The phrase with half a second of silence after its first word (`say` embedded command), said fast.
    static func paused(_ phrase: String) -> String {
        "\(phrase.split(separator: " ")[0]) [[slnc 500]] \(name(phrase))"
    }
    /// Everything that must be rejected for `phrase`.
    static func confusables(_ phrase: String) -> [String] {
        var out: [String] = []
        for text in ["hey", "hey john", "hey jeff", "hey there", name(phrase)] + (similar[phrase] ?? []) + sentences
        where text != phrase && !out.contains(text) { out.append(text) }
        return out
    }
    /// Ordinary "TV" sentences mixed under noisy test clips (spoken by a different voice).
    static let babble = [
        "the weather tomorrow looks cloudy with a chance of rain in the afternoon",
        "and now back to our top story of the evening",
        "he passes the ball down the left side and shoots",
        "stay tuned for more right after the break",
    ]

    // MARK: Synthesis and cache

    struct Utt: Hashable, Sendable {
        let voice: String, rate: Int, text: String
        var key: String { "\(voice)|\(rate)|\(text)" }
    }

    static var cache: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["HEYDOT_EVAL_CACHE"] ?? "/tmp/heydot-eval-cache", isDirectory: true)
    }
    static func file(_ u: Utt) -> URL {
        let slug = { (s: String) in String(s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(32)) }
        return cache.appendingPathComponent("\(slug(u.voice))-\(u.rate)-\(slug(u.text))-\(String(fnv(u.key), radix: 16)).wav")
    }

    final class Failures: @unchecked Sendable {
        let lock = NSLock(); var items: [String] = []
        func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    }

    /// Synthesizes every missing utterance with /usr/bin/say, 8 at a time. Returns how many were new.
    static func synthesize(_ all: Set<Utt>) throws -> Int {
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let missing = all.filter { !FileManager.default.fileExists(atPath: file($0).path) }.sorted { $0.key < $1.key }
        let failures = Failures(), width = 8
        DispatchQueue.concurrentPerform(iterations: width) { lane in
            for i in stride(from: lane, to: missing.count, by: width) {
                let u = missing[i], target = file(u)
                let temp = cache.appendingPathComponent(".tmp-\(UUID().uuidString).wav")
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
                p.arguments = ["-v", u.voice, "-r", String(u.rate), "-o", temp.path, "--file-format=WAVE", "--data-format=LEI16@16000", u.text]
                p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
                do { try p.run(); p.waitUntilExit() } catch { failures.add("\(u.key): \(error)"); continue }
                guard p.terminationStatus == 0 else { failures.add("\(u.key): say exited \(p.terminationStatus)"); try? FileManager.default.removeItem(at: temp); continue }
                if (try? FileManager.default.moveItem(at: temp, to: target)) == nil { try? FileManager.default.removeItem(at: temp) }
            }
        }
        if !failures.items.isEmpty { throw WakeEngineError.engine("say failed: " + failures.items.prefix(3).joined(separator: "; ")) }
        return missing.count
    }

    static func cacheBytes() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    // MARK: Deterministic noise

    static func fnv(_ s: String) -> UInt64 {
        s.utf8.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01b3 }
    }
    struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9e37_79b9_7f4a_7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9; z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
            return z ^ (z >> 31)
        }
        mutating func gaussian() -> Float {
            let u1 = max(Double(next() >> 11) / Double(1 << 53), 1e-12), u2 = Double(next() >> 11) / Double(1 << 53)
            return Float((-2 * log(u1)).squareRoot() * cos(2 * .pi * u2))
        }
    }
    /// RMS over the 20 ms frames within 20 dB of the loudest frame (the speech, not the silence around it).
    static func activeRMS(_ clip: Clip) -> Float {
        let frames = stride(from: 0, to: clip.count, by: 320).map { o -> Float in
            let f = clip[o..<min(o + 320, clip.count)]
            return (f.reduce(0) { $0 + $1 * $1 } / Float(f.count)).squareRoot()
        }
        let top = frames.max() ?? 0, active = frames.filter { $0 >= top * 0.1 }
        return active.isEmpty ? 0 : (active.reduce(0) { $0 + $1 * $1 } / Float(active.count)).squareRoot()
    }
    /// Speech plus white noise at 25 dB SNR plus another voice's sentence 12 dB under the speech.
    static func noisy(_ speech: Clip, babble: Clip, seed: UInt64) -> Clip {
        var rng = SplitMix(state: seed)
        let level = activeRMS(speech)
        let gain = babble.isEmpty ? 0 : level * pow(10, -12 / 20) / max(activeRMS(babble), 1e-6)
        let sigma = level * pow(10, -25 / 20)
        let offset = babble.isEmpty ? 0 : Int(rng.next() % UInt64(babble.count))
        return speech.indices.map { i in
            let b = babble.isEmpty ? 0 : babble[(offset + i) % babble.count] * gain
            return min(1, max(-1, speech[i] + b + rng.gaussian() * sigma))
        }
    }

    // MARK: Room acoustics (deterministic)

    static func gained(_ clip: Clip, _ dB: Float) -> Clip { let g = pow(10, dB / 20); return clip.map { min(1, max(-1, $0 * g)) } }
    /// A synthetic room: direct sound, then 5 ms later an exponentially decaying noise tail (RT60 `rt60` s) whose
    /// energy sits `drr` dB below the direct sound.
    static func reverb(_ clip: Clip, rt60: Float = 0.5, drr: Float, seed: UInt64) -> Clip {
        var rng = SplitMix(state: seed)
        let n = Int(rt60 * 0.7 * 16000)
        var h = Clip(repeating: 0, count: n)
        for i in 80..<n { h[i] = rng.gaussian() * exp(-6.9 * Float(i) / (rt60 * 16000)) }
        let tail = h.reduce(0) { $0 + $1 * $1 }.squareRoot()
        let scale = pow(10, -drr / 20) / max(tail, 1e-9)
        h = h.map { $0 * scale }; h[0] = 1
        let padded = Clip(repeating: 0, count: n - 1) + clip + Clip(repeating: 0, count: n / 2)
        let wet = vDSP.convolve(padded, withKernel: h)
        let peak = wet.reduce(0) { max($0, abs($1)) }, before = clip.reduce(0) { max($0, abs($1)) }
        return peak > 0 ? wet.map { $0 * before / peak } : wet
    }
    /// One-pole low-pass: a voice turned away loses its top end.
    static func dulled(_ clip: Clip, cutoff: Float = 2500) -> Clip {
        let a = exp(-2 * Float.pi * cutoff / 16000); var y: Float = 0
        return clip.map { y = (1 - a) * $0 + a * y; return y }
    }
    /// Said turned away or from a step back: some room, duller, 10 dB down.
    static func away(_ clip: Clip, seed: UInt64) -> Clip { gained(dulled(reverb(clip, drr: -3, seed: seed)), -10) }
    /// Said from across the room: as much room as voice, 24 dB down.
    static func far(_ clip: Clip, seed: UInt64) -> Clip { gained(reverb(clip, drr: 0, seed: seed), -24) }
    /// What the listener and tuning hear: the clip through automatic gain that has already settled on this speaker
    /// (the clip is played once to settle it, as earlier speech would).
    static func leveled(_ clip: Clip) -> Clip {
        var level = LevelControl(); _ = level.process(clip)
        return level.process(clip + Clip(repeating: 0, count: LevelControl.frame))
    }

    // MARK: Measurement

    struct Tally: Sendable {
        var hit = 0, total = 0
        mutating func add(_ detected: Bool) { total += 1; if detected { hit += 1 } }
        static func + (a: Tally, b: Tally) -> Tally { Tally(hit: a.hit + b.hit, total: a.total + b.total) }
        var text: String { total == 0 ? "n/a" : "\(hit)/\(total) (\(String(format: "%.1f", 100 * Double(hit) / Double(total)))%)" }
    }

    enum Scenario: String, Sendable, CaseIterable {
        case standard = "Standard", honest = "Tuned", bug = "Tuned (owner bug flow)"
        case varied = "Varied takes", variedAll = "Varied takes, all set threshold"
    }

    struct Outcome: Sendable {
        let scenario: Scenario, phrase: String
        var voice: String? = nil
        /// Positives at the test rates (clean, noisy), rushed at the fast rates, and fast with a pause after "hey".
        var taClean = Tally(), taNoisy = Tally(), taFast = Tally(), taPaused = Tally(), taFar = Tally(), faFar = Tally()
        /// Confusables at the test rates and at the fast rates.
        var fa: [String: Tally] = [:], faFast: [String: Tally] = [:]
        var settings: WakeSettings? = nil
        var caught = 0, falseHits = 0, enrolled = 0
        /// Tuning flow: attempts spoken, takes that agreed, whether the user's "hey john" was among them, voices
        /// that could not reach the three takes Continue needs (they fall back to standard settings, like Later).
        var attempts = 0, ticks = 0, johnTicked = 0, stuck = 0
        /// Wakes on the TV stream with these settings.
        var tv = 0
        var ta: Tally { taClean + taNoisy }
        var faAll: Tally { fa.values.reduce(Tally(), +) }
        var faFastAll: Tally { faFast.values.reduce(Tally(), +) }
        static func + (a: Outcome, b: Outcome) -> Outcome {
            var o = a; o.voice = nil; o.taClean = a.taClean + b.taClean; o.taNoisy = a.taNoisy + b.taNoisy
            o.taFast = a.taFast + b.taFast; o.taPaused = a.taPaused + b.taPaused; o.taFar = a.taFar + b.taFar; o.faFar = a.faFar + b.faFar
            o.fa = a.fa.merging(b.fa, uniquingKeysWith: +); o.faFast = a.faFast.merging(b.faFast, uniquingKeysWith: +)
            o.caught += b.caught; o.falseHits += b.falseHits; o.enrolled += b.enrolled
            o.attempts += b.attempts; o.ticks += b.ticks; o.johnTicked += b.johnTicked; o.stuck += b.stuck; o.tv += b.tv
            return o
        }
    }

    struct Corpus: Sendable {
        let clean: [Utt: Clip], dirty: [Utt: Clip]
        /// Clips of `text` by `voice` at `rates`, clean and noisy.
        func test(_ text: String, _ voice: String, rates: [Int] = testRates) -> [(clip: Clip, noisy: Bool)] {
            rates.flatMap { r -> [(clip: Clip, noisy: Bool)] in
                let u = Utt(voice: voice, rate: r, text: text)
                return [(clean[u]!, false), (dirty[u]!, true)]
            }
        }
        func clip(_ voice: String, _ rate: Int, _ text: String) -> Clip { clean[Utt(voice: voice, rate: rate, text: text)]! }
    }

    /// Every clip is heard through settled automatic gain, as the live listener hears it.
    static func measure(_ spotter: Spotter, _ o: inout Outcome, voices: [String], corpus: Corpus) throws {
        func hit(_ clip: Clip) throws -> Bool { try spotter.detect(leveled(clip)) > 0 }
        for voice in voices {
            for t in corpus.test(o.phrase, voice) {
                let h = try hit(t.clip)
                if t.noisy { o.taNoisy.add(h) } else { o.taClean.add(h) }
                if !t.noisy { o.taFar.add(try hit(far(t.clip, seed: fnv(voice + o.phrase) &+ UInt64(o.taFar.total)))) }
            }
            for t in corpus.test(o.phrase, voice, rates: fastRates) { o.taFast.add(try hit(t.clip)) }
            for t in corpus.test(paused(o.phrase), voice, rates: fastRates) { o.taPaused.add(try hit(t.clip)) }
            for text in confusables(o.phrase) {
                for t in corpus.test(text, voice) {
                    o.fa[text, default: Tally()].add(try hit(t.clip))
                    if !t.noisy { o.faFar.add(try hit(far(t.clip, seed: fnv(voice + text) &+ UInt64(o.faFar.total)))) }
                }
                for t in corpus.test(text, voice, rates: fastRates) { o.faFast[text, default: Tally()].add(try hit(t.clip)) }
            }
        }
    }

    static func fixed(_ phrase: String, corpus: Corpus, tv audio: Clip) throws -> Outcome {
        let settings = WakeSettings(phrase: phrase)
        var o = Outcome(scenario: .standard, phrase: phrase, settings: settings)
        try measure(try Spotter(settings: settings, directory: ModelFiles.locate()), &o, voices: voices, corpus: corpus)
        o.tv = try tvHits(settings, stream: audio)
        return o
    }

    /// Simulates the tuning screen for one speaker (OnboardingModel.heard): attempts in order (the bug flow says
    /// "hey john" second); a plausible recording is a take, and the takes that agree count, until four agree or
    /// the attempts run out. Then Continue (Enroller.calibrate) once at least three agree; otherwise the user takes
    /// Later.
    static func tuned(_ scenario: Scenario, _ phrase: String, voice: String, corpus: Corpus, tv audio: Clip) async throws -> Outcome {
        if scenario == .varied || scenario == .variedAll { return try await variedTuning(scenario, phrase, voice: voice, corpus: corpus, tv: audio) }
        let decoder = try PhraseDecoder(directory: ModelFiles.locate())
        var attempts = (enrollRates + retryRates).map { (clip: leveled(corpus.clip(voice, $0, phrase)), john: false) }
        if scenario == .bug { attempts.insert((leveled(corpus.clip(voice, negativeRate, "hey john")), true), at: 1) }
        var takes: [Utterance] = [], johns: [Bool] = [], spoken = 0
        for a in attempts where Takes.agreeing(takes.map(\.heard)).count < 4 {
            spoken += 1
            let u = Utterance(clip: a.clip, heard: decoder.pieces(a.clip))
            guard Takes.problem(u, phrase: phrase) == nil else { continue }
            takes.append(u); johns.append(a.john)
        }
        let agreeing = Takes.agreeing(takes.map(\.heard))
        let positives = agreeing.map { takes[$0].clip }
        var o = Outcome(scenario: scenario, phrase: phrase, voice: voice, enrolled: positives.count)
        o.attempts = spoken; o.ticks = positives.count; o.johnTicked = agreeing.filter { johns[$0] }.count
        if positives.count >= 3 {
            let cal = try await Enroller().calibrate(phrase: phrase, positives: positives, negatives: [])
            o.settings = cal.settings; o.caught = cal.caught; o.falseHits = cal.falseHits
        } else {
            o.settings = WakeSettings(phrase: phrase); o.stuck = 1
        }
        try measure(try Spotter(settings: o.settings!, directory: ModelFiles.locate()), &o, voices: [voice], corpus: corpus)
        o.tv = try tvHits(o.settings!, stream: audio)
        return o
    }

    /// The varied tuning screen: six slots, every plausible take ticks one (two normal, quieter, turned away,
    /// louder, as a question); with fewer than three agreeing after six, normal retries ("One more, please").
    /// Varied: agreeing normal takes set the threshold and agreeing varied takes only teach sequences.
    /// Varied, all: every agreeing take sets the threshold (the plain calibrate).
    static func variedTuning(_ scenario: Scenario, _ phrase: String, voice: String, corpus: Corpus, tv audio: Clip) async throws -> Outcome {
        let decoder = try PhraseDecoder(directory: ModelFiles.locate())
        let seed = fnv(voice + phrase)
        let slots: [(clip: Clip, normal: Bool)] = [
            (corpus.clip(voice, enrollRates[1], phrase), true), (corpus.clip(voice, enrollRates[2], phrase), true),
            (gained(corpus.clip(voice, enrollRates[0], phrase), -15), false), (away(corpus.clip(voice, enrollRates[3], phrase), seed: seed), false),
            (corpus.clip(voice, variedRate, phrase + "!"), false), (corpus.clip(voice, variedRate, phrase + "?"), false),
        ] + retryRates.map { (corpus.clip(voice, $0, phrase), true) }
        var takes: [Utterance] = [], normal: [Bool] = [], spoken = 0
        for a in slots where takes.count < 6 || Takes.agreeing(takes.map(\.heard)).count < 3 {
            spoken += 1
            let clip = leveled(a.clip)
            let u = Utterance(clip: clip, heard: decoder.pieces(clip))
            guard Takes.problem(u, phrase: phrase) == nil else { continue }
            takes.append(u); normal.append(a.normal)
        }
        let agreeing = Takes.agreeing(takes.map(\.heard))
        var positives = agreeing.filter { normal[$0] }.map { takes[$0].clip }
        var variations = agreeing.filter { !normal[$0] }.map { takes[$0].clip }
        if scenario == .variedAll || positives.isEmpty { positives += variations; variations = [] }
        var o = Outcome(scenario: scenario, phrase: phrase, voice: voice, enrolled: positives.count + variations.count)
        o.attempts = spoken; o.ticks = agreeing.count
        if agreeing.count >= 3 {
            let cal = try await Enroller().calibrate(phrase: phrase, positives: positives, variations: variations, negatives: [])
            o.settings = cal.settings; o.caught = cal.caught; o.falseHits = cal.falseHits
        } else {
            o.settings = WakeSettings(phrase: phrase); o.stuck = 1
        }
        try measure(try Spotter(settings: o.settings!, directory: ModelFiles.locate()), &o, voices: [voice], corpus: corpus)
        o.tv = try tvHits(o.settings!, stream: audio)
        return o
    }

    /// One continuous stream through settled automatic gain and one keyword stream, in 1280-sample chunks like the
    /// live listener.
    static func tvHits(_ settings: WakeSettings, stream audio: Clip) throws -> Int {
        let spotter = try Spotter(settings: settings, directory: ModelFiles.locate())
        let s = try spotter.stream(); defer { SherpaOnnxDestroyOnlineStream(s) }
        var hits = 0, level = LevelControl()
        for o in stride(from: 0, to: audio.count, by: 1280) { hits += spotter.accept(level.process(Array(audio[o..<min(o + 1280, audio.count)])), stream: s) }
        return hits
    }
}

@Test func wakeAccuracyEval() async throws {
    guard ProcessInfo.processInfo.environment["HEYDOT_EVAL"] == "1" else { return }
    typealias E = AccuracyEval
    let started = ContinuousClock.now
    if ProcessInfo.processInfo.environment["HEYDOT_MODEL_DIR"] == nil {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        setenv("HEYDOT_MODEL_DIR", root.appendingPathComponent("Vendor/models").path, 1)
    }
    _ = try ModelFiles.locate()

    // Everything to synthesize.
    var needed = Set<E.Utt>()
    var testTexts = Set<String>()
    for phrase in E.phrases { testTexts.insert(phrase); testTexts.formUnion(E.confusables(phrase)) }
    for voice in E.voices {
        for text in testTexts { for r in E.testRates + E.fastRates { needed.insert(.init(voice: voice, rate: r, text: text)) } }
        for phrase in E.phrases {
            for r in E.fastRates { needed.insert(.init(voice: voice, rate: r, text: E.paused(phrase))) }
            for r in E.enrollRates + E.retryRates { needed.insert(.init(voice: voice, rate: r, text: phrase)) }
            for mark in ["!", "?"] { needed.insert(.init(voice: voice, rate: E.variedRate, text: phrase + mark)) }
            needed.insert(.init(voice: voice, rate: E.negativeRate, text: "hey john"))
        }
        for text in E.babble { needed.insert(.init(voice: voice, rate: E.babbleRate, text: text)) }
    }
    for p in AmbientSpeech.stream { needed.insert(.init(voice: p.voice, rate: E.tvRate, text: p.text)) }
    let fresh = try E.synthesize(needed)
    let synthesized = ContinuousClock.now

    var clean: [E.Utt: Clip] = [:]
    for u in needed { clean[u] = try OfflineDetector.readWAV(E.file(u)) }
    var dirty: [E.Utt: Clip] = [:]
    let noisyTexts = testTexts.union(E.phrases.map(E.paused))
    for u in needed where (E.testRates + E.fastRates).contains(u.rate) && noisyTexts.contains(u.text) {
        let h = E.fnv(u.key), others = E.voices.filter { $0 != u.voice }
        let babble = clean[.init(voice: others[Int(h % UInt64(others.count))], rate: E.babbleRate, text: E.babble[Int((h >> 8) % UInt64(E.babble.count))])]!
        dirty[u] = E.noisy(clean[u]!, babble: babble, seed: h)
    }
    let corpus = E.Corpus(clean: clean, dirty: dirty)
    let silence = Clip(repeating: 0, count: 8000)
    let tvAudio = AmbientSpeech.stream.flatMap { silence + clean[.init(voice: $0.voice, rate: E.tvRate, text: $0.text)]! } + silence

    // Measure everything concurrently; every job owns its own Spotter (reused across that job's clips).
    var outcomes: [E.Outcome] = []
    try await withThrowingTaskGroup(of: E.Outcome.self) { group in
        for phrase in E.phrases {
            if E.scenarios.contains(.standard) { group.addTask { try E.fixed(phrase, corpus: corpus, tv: tvAudio) } }
            for voice in E.voices {
                for s in E.scenarios where s != .standard {
                    group.addTask { try await E.tuned(s, phrase, voice: voice, corpus: corpus, tv: tvAudio) }
                }
            }
        }
        for try await o in group { outcomes.append(o) }
    }
    let measured = ContinuousClock.now

    func out(_ line: String = "") { print("EVAL| " + line) }
    func f(_ x: Float) -> String { String(format: "%g", x) }
    func aggregate(_ s: E.Scenario, _ phrase: String) -> E.Outcome {
        let parts = outcomes.filter { $0.scenario == s && $0.phrase == phrase }
        return parts.dropFirst().reduce(parts[0], +)
    }
    let count = { (s: Duration) in String(format: "%.1f s", Double(s.components.seconds) + Double(s.components.attoseconds) / 1e18) }

    out("# HeyDot wake accuracy (offline, macOS say)")
    out("Voices: \(E.voices.joined(separator: ", ")). Test rates \(E.testRates), fast rates \(E.fastRates), enrollment rates \(E.enrollRates) then retries \(E.retryRates), bug-flow \"hey john\" at \(E.negativeRate).")
    out("Each test utterance is counted clean and noisy (white noise 25 dB SNR + another voice's sentence 12 dB under). Detected = detect(clip) > 0.")
    out("Standard = WakeSettings(phrase:) as the live listener gets it after Later or a phrase change. Fast = the phrase at the fast rates, no pause; fast paused = the same with 500 ms of silence after the first word.")
    out()
    for phrase in E.phrases {
        let tokenizer = try KeywordTokenizer()
        let keywords = try Spotter.keywords(WakeSettings(phrase: phrase), tokenizer: tokenizer).map { $0.joined(separator: " ") }
        out("Phrase \"\(phrase)\": standard keywords \(keywords); confusables \(E.confusables(phrase))")
    }
    out()
    out("## Summary (TA = true accept on positives, FA = false accept on confusables)")
    out()
    out("| Phrase | Scenario | TA | TA clean | TA noisy | TA far | TA fast | TA fast paused | FA | FA far | FA fast | FA \"hey john\" | TV wakes |")
    out("|---|---|---|---|---|---|---|---|---|---|---|---|---|")
    for phrase in E.phrases {
        for s in E.scenarios {
            let o = aggregate(s, phrase)
            out("| \(phrase) | \(s.rawValue) | \(o.ta.text) | \(o.taClean.text) | \(o.taNoisy.text) | \(o.taFar.text) | \(o.taFast.text) | \(o.taPaused.text) | \(o.faAll.text) | \(o.faFar.text) | \(o.faFastAll.text) | \((o.fa["hey john"]! + o.faFast["hey john"]!).text) | \(o.tv) |")
        }
    }
    for s in E.scenarios where s != .standard {
        out()
        out("## \(s.rawValue): per enrollment voice (agreeing takes\(s == .bug ? ", user said \"hey john\" as attempt 2" : ""))")
        out()
        let flow = outcomes.filter { $0.scenario == s }.reduce(E.Outcome(scenario: s, phrase: ""), +)
        out("Attempts \(flow.attempts), agreeing takes \(flow.ticks), \"hey john\" counted \(flow.johnTicked) times, voices stuck below three takes \(flow.stuck).")
        out()
        out("| Phrase | Voice | attempts | takes | threshold | learned | caught/enrolled | false hits | TA | TA fast | FA | FA fast |")
        out("|---|---|---|---|---|---|---|---|---|---|---|---|")
        for phrase in E.phrases {
            for voice in E.voices {
                guard let o = outcomes.first(where: { $0.scenario == s && $0.phrase == phrase && $0.voice == voice }), let st = o.settings else { continue }
                out("| \(phrase) | \(voice) | \(o.attempts) | \(o.ticks) | \(f(st.threshold))\(o.stuck > 0 ? " (standard)" : "") | \(st.learned.count) | \(o.caught)/\(o.enrolled) | \(o.falseHits) | \(o.ta.text) | \(o.taFast.text) | \(o.faAll.text) | \(o.faFastAll.text) |")
            }
        }
    }
    for phrase in E.phrases {
        out()
        out("## Per-confusable false accepts: \"\(phrase)\" (test rates / fast rates)")
        out()
        out("| Confusable | " + E.scenarios.map(\.rawValue).joined(separator: " | ") + " |")
        out("|---|" + String(repeating: "---|", count: E.scenarios.count))
        for text in E.confusables(phrase) {
            out("| \(text) | " + E.scenarios.map { let o = aggregate($0, phrase); return "\(o.fa[text]!.hit) / \(o.faFast[text]!.hit)" }.joined(separator: " | ") + " |")
        }
    }
    out()
    let tvSeconds = Double(tvAudio.count) / 16000
    out("TV stream: \(String(format: "%.1f", tvSeconds)) s of ordinary speech from \(Set(AmbientSpeech.stream.map(\.voice)).count) voices (AmbientSpeech: hey plus other names, dot com, polka dots, tray of cups, supernova), one keyword stream in 1280-sample chunks. Tuned TV wakes are summed over the 8 tuned speakers.")
    out()
    out("Utterances: \(needed.count) (\(fresh) newly synthesized). Cache: \(E.cache.path), \(E.cacheBytes() / 1024) KB.")
    out("Elapsed: synthesis \(count(synthesized - started)), measurement \(count(measured - synthesized)), total \(count(ContinuousClock.now - started)).")
}
