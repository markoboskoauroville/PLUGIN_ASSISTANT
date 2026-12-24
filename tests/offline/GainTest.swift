// CI only: the real Rack and Store rendered OFFLINE (AVAudioEngine manual rendering, no device). Run by build.yml.
import Foundation
import AVFoundation
import CryptoKit

let VERSION = 4
/// what v3 rendered for the 1 kHz tone through an empty rack (SHA-256 of the raw float samples)
let V3_HASH = "unknown"

@main
struct GainTest {
    static var failed = 0
    static func check(_ ok: Bool, _ what: String) { print("\(ok ? "PASS" : "FAIL") \(what)"); if !ok { failed += 1 } }

    static let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    static func tone() -> AVAudioPCMBuffer {
        let n = 48000
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        for c in 0..<2 { for i in 0..<n { b.floatChannelData![c][i] = 0.25 * sin(Float(2 * Double.pi * 1000 * Double(i) / 48000)) } }
        return b
    }
    /// (rms dB, peak dB) of the second half: any ramp is over by then
    static func level(_ b: AVAudioPCMBuffer) -> (Double, Double) {
        var sum = 0.0, peak = 0.0
        let n = Int(b.frameLength)
        for c in 0..<2 { for i in n / 2..<n { let v = Double(abs(b.floatChannelData![c][i])); sum += v * v; if v > peak { peak = v } } }
        return (10 * log10(max(sum / Double(n), 1e-12)), 20 * log10(max(peak, 1e-6)))
    }
    static func hash(_ b: AVAudioPCMBuffer) -> String {
        var d = Data()
        for c in 0..<2 { d.append(Data(bytes: b.floatChannelData![c], count: Int(b.frameLength) * 4)) }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    static func shell(_ tool: String, _ args: String...) -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        try? p.run(); p.waitUntilExit(); return p.terminationStatus
    }

    @MainActor
    static func call(_ m: String, _ p: String, _ body: [String: Any] = [:]) async -> (Int, [String: Any]) {
        let (code, data) = await Store.shared.route(m, p, (try? JSONSerialization.data(withJSONObject: body)) ?? Data())
        return (code, (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
    }
    @MainActor
    static func gains() async -> (Double, Double) {
        let g = await call("GET", "/status").1["gain"] as? [String: Double]
        return (g?["input"] ?? .nan, g?["output"] ?? .nan)
    }

    @MainActor
    static func main() async throws {
        guard ProcessInfo.processInfo.environment["CI"] != nil else { print("CI only: it writes presets"); exit(2) }
        setvbuf(stdout, nil, _IONBF, 0)
        // a hang is a failure that says where it stopped
        DispatchQueue.global().asyncAfter(deadline: .now() + 90) { print("FAIL hung after the last mark above"); _ = shell("/usr/bin/sample", "\(getpid())", "2"); exit(3) }
        print("mark: start")
        let s = Store.shared
        print("mark: store")
        await s.restoreLast()
        print("mark: restored")
        let t = tone()
        let ref = level(t).0
        func render() throws -> AVAudioPCMBuffer { try s.rack.renderOffline(t) }
        func delta() throws -> Double { level(try render()).0 - ref }

        let zero = hash(try render())
        print("HASH at 0 dB: \(zero) (input itself: \(hash(t)))")
        check(zero == V3_HASH, "0 dB is sample equal to v3")
        check(abs(try delta()) < 0.1, "empty rack is unity")
        check(await gains() == (0, 0), "default gains are 0.0 dB")

        for (i, o) in [(6.0, 0.0), (0.0, -6.0), (6.0, -6.0), (40.0, -40.0), (-40.0, 40.0)] {
            let code = await call("POST", "/gain", ["input": i, "output": o]).0
            let d = try delta()
            check(code == 200 && abs(d - (i + o)) < 0.1, "input \(i) output \(o): level moved \(d) dB, code \(code)")
        }

        _ = await call("POST", "/gain", ["input": 100, "output": -100])
        check(await gains() == (40, -40), "range is -40 to +40 dB")
        _ = await call("POST", "/gain", ["input": 1.26, "output": -0.04])
        check(await gains() == (1.3, 0), "step is 0.1 dB")

        _ = await call("POST", "/gain", ["input": 6, "output": -3])
        _ = await call("POST", "/preset/save", ["name": "gaintest"])
        _ = await call("POST", "/gain", ["input": 0, "output": 0])
        check(hash(try render()) == zero, "back at 0 dB the samples are the same again")
        _ = await call("POST", "/preset/load", ["name": "gaintest"])
        check(await gains() == (6, -3), "a preset keeps both gains")
        check(abs(try delta() - 3) < 0.1, "the loaded preset is heard")
        let last = (try? Data(contentsOf: s.dir.appendingPathComponent("_last.json"))) ?? Data()
        let saved = (try? JSONSerialization.jsonObject(with: last) as? [String: Any])?["gain"] as? [String: Double]
        check(saved?["input"] == 6 && saved?["output"] == -3, "the autosaved state keeps both gains")

        // order: +30 into a limiter is held at full scale, then -6. A gain on the wrong side would come out far louder.
        let added = await call("POST", "/chain", ["action": "add", "plugin": "AUPeakLimiter"]).0
        _ = await call("POST", "/gain", ["input": 30, "output": -6])
        let peak = level(try render()).1
        check(added == 200 && peak > -9 && peak < -4.5, "input gain before the first plug-in, output gain after the last: peak \(peak) dBFS")

        print(failed == 0 ? "GREEN" : "RED: \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
