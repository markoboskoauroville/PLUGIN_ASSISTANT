// CI only: the updater against a fake release list (older, equal, newer) and its swap script on a dummy app. No network.
import Foundation

let VERSION = 5

@main
struct UpdaterTest {
    static var failed = 0
    static func check(_ ok: Bool, _ what: String) { print("\(ok ? "PASS" : "FAIL") \(what)"); if !ok { failed += 1 } }

    static func release(_ tag: String, asset: String = "app.zip", url: String = "https://example.invalid/app.zip") -> Data {
        try! JSONSerialization.data(withJSONObject: ["tag_name": tag, "assets": [["name": asset, "browser_download_url": url]]])
    }
    static func app(_ at: URL, _ word: String) {
        let d = at.appendingPathComponent("Contents/MacOS")
        try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try! FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: d.appendingPathComponent("D"))
        try! "<plist version=\"1.0\"><dict><key>CFBundleExecutable</key><string>D</string><key>CFBundleIdentifier</key><string>x.dummy</string></dict></plist>"
            .write(to: at.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)
        let r = at.appendingPathComponent("Contents/Resources")
        try! FileManager.default.createDirectory(at: r, withIntermediateDirectories: true)
        try! word.write(to: r.appendingPathComponent("word"), atomically: true, encoding: .utf8)
    }

    static func main() {
        check(Updater.pick(release("v4")) == nil, "an older Latest: nothing")
        check(Updater.pick(release("v5")) == nil, "the same Latest: nothing")
        check(Updater.pick(release("v6"))?.version == 6, "a newer Latest: update")
        check(Updater.pick(release("v10"))?.version == 10, "v10 is newer than v5")
        check(Updater.pick(release("v6", asset: "other.zip")) == nil, "a newer release without app.zip: nothing")
        check(Updater.pick(Data("{\"message\":\"rate limit\"}".utf8)) == nil, "no release in the answer: nothing")
        check(Updater.repo == "markoboskoauroville/PLUGIN_ASSISTANT", "the repository asked is ours")

        // the swap, as after the app has quit: a dummy old app is replaced by the new one
        let fm = FileManager.default
        let t = fm.temporaryDirectory.appendingPathComponent("pa-up-\(getpid())")
        let old = t.appendingPathComponent("Apps/Dummy.app"), cache = t.appendingPathComponent("cache")
        let new = cache.appendingPathComponent("v6/app/Dummy.app")
        app(old, "old"); app(new, "new")
        let sh = t.appendingPathComponent("install.sh")
        try! Updater.installScript.write(to: sh, atomically: true, encoding: .utf8)
        let ok = Updater.run("/bin/sh", [sh.path, old.path, new.path, "999999", "-", "0", cache.path]) != nil
        let word = try? String(contentsOf: old.appendingPathComponent("Contents/Resources/word"), encoding: .utf8)
        check(ok && word == "new", "the install script puts the new app at the same path")
        check(!fm.fileExists(atPath: old.path + ".old") && !fm.fileExists(atPath: cache.path), "no second copy stays behind")
        try? fm.removeItem(at: t)

        print(failed == 0 ? "GREEN" : "RED: \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
