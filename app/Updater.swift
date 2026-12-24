// Updater.swift: the app replaces itself from its own GitHub releases, no question (Marko, 24.12.2026). Copied from
// MANTRA_SOUND_RECORDER app/Updater.swift; "never quit with unsaved takes" is here "never quit while ON" (sound runs).
//
// At start (and on a click on the version): the Latest release of the public repo through the unauthenticated GitHub API
// (curl). A tag vN with N > VERSION: app.zip is downloaded to ~/Library/Caches/<bundle id>/update and unpacked. While
// OFF, a detached script waits for this app to quit, signs the new copy "Mantra Apps" (the Microphone permission
// stays), swaps it in at the same path and opens it. While ON nothing is quit: it installs at OFF (checked every 20 s)
// or when the app is quit. Nothing newer, no network: silent at start.
import AppKit
import SwiftUI

final class Updater: ObservableObject {
    static let shared = Updater()
    static let repo = "markoboskoauroville/PLUGIN_ASSISTANT"
    static let asset = "app.zip"
    static let sign = "Mantra Apps"

    /// set by the app: false while a restart would cut running sound
    var idle: () -> Bool = { true }
    /// the dim words beside vN; empty = nothing to say
    @Published private(set) var status = ""
    private var ready: URL?
    private var readyVersion = 0
    private var busy = false
    private var installing = false
    private var timer: Timer?

    private var cache: URL {
        let id = Bundle.main.bundleIdentifier ?? "community.auroville.pluginassistant"
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/\(id)/update")
    }

    func checkAtStart(delay: Double = 5, manual: Bool = false) {
        guard !busy else { return }
        busy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.status = "checking for an update" }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) {
            let found = self.findAndDownload()
            DispatchQueue.main.async {
                self.busy = false
                if let (v, app) = found { self.ready = app; self.readyVersion = v; self.tryInstall() }
                else { self.status = manual ? "v\(VERSION) is the newest, or GitHub did not answer" : "" }
            }
        }
    }

    private func findAndDownload() -> (Int, URL)? {
        guard let out = Self.run("/usr/bin/curl", ["-sL", "-m", "20", "-H", "Accept: application/vnd.github+json",
                                                   "https://api.github.com/repos/\(Self.repo)/releases/latest"]),
              let r = Self.pick(Data(out.utf8)) else { Self.log("v\(VERSION): nothing newer, or no answer"); return nil }
        let (v, tag, url) = (r.version, "v\(r.version)", r.url)
        let fm = FileManager.default
        let dir = cache.appendingPathComponent(tag)
        let zip = dir.appendingPathComponent(Self.asset)
        let unpacked = dir.appendingPathComponent("app")
        let appName = (Bundle.main.bundlePath as NSString).lastPathComponent
        let newApp = unpacked.appendingPathComponent(appName)
        if !fm.fileExists(atPath: newApp.path) {          // never the same version twice
            DispatchQueue.main.async { self.status = "downloading v\(v)" }
            try? fm.removeItem(at: cache)
            try? fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
            guard Self.run("/usr/bin/curl", ["-sfL", "-m", "600", "-o", zip.path, url]) != nil,
                  Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path]) != nil,
                  fm.fileExists(atPath: newApp.path) else { Self.log("download of \(tag) failed"); try? fm.removeItem(at: dir); return nil }
        }
        Self.log("v\(v) downloaded")
        return (v, newApp)
    }

    /// the answer of releases/latest; non-nil only for a newer version that has its app.zip
    static func pick(_ release: Data) -> (version: Int, url: String)? {
        guard let j = try? JSONSerialization.jsonObject(with: release) as? [String: Any],
              let tag = j["tag_name"] as? String, let v = Int(tag.filter(\.isNumber)), v > VERSION,
              let assets = j["assets"] as? [[String: Any]],
              let a = assets.first(where: { ($0["name"] as? String) == asset }),
              let url = a["browser_download_url"] as? String else { return nil }
        return (v, url)
    }

    /// installs now when OFF; otherwise waits for the quit or for OFF
    private func tryInstall() {
        guard let app = ready, !installing else { return }
        if idle() {
            timer?.invalidate(); timer = nil
            status = "updating to v\(readyVersion)"
            launch(app, reopen: true)
            installing = true
            // a moment for the status to show, then the app quits and the script swaps it in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { NSApp.terminate(nil) }
        } else {
            status = "v\(readyVersion) ready: installs at OFF"
            if timer == nil {
                timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.tryInstall() }
            }
        }
    }

    /// called from applicationWillTerminate: a ready update is swapped in after the quit (not reopened)
    func installOnQuit() {
        guard let app = ready, !installing else { return }
        installing = true
        launch(app, reopen: false)
    }

    /// the swap, run after this app has quit (CI runs it on a dummy app)
    static let installScript = """
        #!/bin/sh
        T="$1"; N="$2"; P="$3"; S="$4"; O="$5"; C="$6"
        while kill -0 "$P" 2>/dev/null; do sleep 0.2; done
        xattr -dr com.apple.quarantine "$N" 2>/dev/null
        L="$HOME/Library/Logs/PluginAssistant-update.log"; mkdir -p "$HOME/Library/Logs"
        echo "$(date) installing over $T" >> "$L"
        codesign --force -s "$S" "$N" >> "$L" 2>&1 || { echo "codesign with $S FAILED: update not installed" >> "$L"; [ "$O" = "1" ] && open "$T"; exit 1; }
        codesign -dr - "$N" >> "$L" 2>&1
        rm -rf "$T.old"; mv "$T" "$T.old" || { [ "$O" = "1" ] && open "$T"; exit 1; }
        if ditto "$N" "$T"; then rm -rf "$T.old"; else rm -rf "$T"; mv "$T.old" "$T"; fi
        rm -rf "$C"
        [ "$O" = "1" ] && open "$T"
        exit 0
        """

    private func launch(_ newApp: URL, reopen: Bool) {
        let target = Bundle.main.bundlePath
        let script = cache.appendingPathComponent("install.sh")
        do { try Self.installScript.write(to: script, atomically: true, encoding: .utf8) } catch { Self.log("script failed: \(error)"); installing = false; return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [script.path, target, newApp.path, String(getpid()), Self.sign, reopen ? "1" : "0", cache.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { Self.log("install failed: \(error)"); installing = false; return }
        Self.log("installing \(newApp.path) over \(target)")
    }

    @discardableResult
    static func run(_ exe: String, _ args: [String]) -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    static func log(_ s: String) { NSLog("[Updater] %@", s) }
}
