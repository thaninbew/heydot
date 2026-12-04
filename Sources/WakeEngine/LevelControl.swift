import Foundation

/// Streaming automatic gain before the spotter: brings speech that arrives quietly (across the room, an interface
/// with low gain) up to the level the keyword model expects, without raising the room's noise floor past `noiseCap`.
/// Speech level and noise floor are tracked over seconds, so the gain follows the room, not each word.
struct LevelControl: Sendable {
    static let frame = 320
    static let target: Float = pow(10, -18 / 20)
    static let noiseCap: Float = pow(10, -55 / 20)
    static let maxGain: Float = pow(10, 30 / 20)

    private var noise: Float = 1e-3
    private var speech: Float = LevelControl.target
    private(set) var gain: Float = 1
    private var pending: Clip = []

    mutating func process(_ samples: Clip) -> Clip {
        pending.append(contentsOf: samples)
        var out = Clip(); out.reserveCapacity(pending.count)
        var start = 0
        while pending.count - start >= Self.frame {
            let frame = pending[start..<start + Self.frame]
            start += Self.frame
            let rms = (frame.reduce(0) { $0 + $1 * $1 } / Float(Self.frame)).squareRoot()
            noise = rms < noise ? rms : noise * 1.0015
            if rms > max(noise * 4, 1e-4) { speech += 0.05 * (rms - speech) }
            let wanted = min(max(Self.target / max(speech, 1e-6), 1), Self.maxGain, max(1, Self.noiseCap / max(noise, 1e-7)))
            gain += 0.1 * (wanted - gain)
            out.append(contentsOf: frame.map { min(1, max(-1, $0 * gain)) })
        }
        pending.removeFirst(start)
        return out
    }
}
