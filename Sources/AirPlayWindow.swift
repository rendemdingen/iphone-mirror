// Keeps macOS's AirPlay Receiver window out of the way.
// By default it opens full screen in its own Space and takes over the Mac. With Accessibility
// permission we take it out of full screen and park it right behind our own window, where it
// stays hidden while ScreenCaptureKit still captures it.

import AppKit
import ApplicationServices

enum AirPlayWindow {
    nonisolated(unsafe) static var loggedNoAXWindow = false
    nonisolated(unsafe) static var lastWanted: CGRect?
    nonisolated(unsafe) static var lastGot: CGRect?

    private static func isWindow(_ w: AXUIElement, ofPID pid: pid_t) -> Bool {
        var wp: pid_t = 0
        return AXUIElementGetPid(w, &wp) == .success && wp == pid
    }
    /// Debug log: ~/Library/Logs/iPhoneMirror.log
    static func log(_ msg: String) {
        let url = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/iPhoneMirror.log")
        let line = "\(Date()) \(msg)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Accessibility permission; asks once (macOS shows its own prompt).
    static func trusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    private static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    private static func point(_ el: AXUIElement, _ name: String) -> CGPoint? {
        guard let v: AXValue = attr(el, name) else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v, .cgPoint, &p) ? p : nil
    }

    private static func size(_ el: AXUIElement, _ name: String) -> CGSize? {
        guard let v: AXValue = attr(el, name) else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v, .cgSize, &s) ? s : nil
    }

    /// Candidate mirroring windows (Accessibility elements): the AirPlay Receiver's windows, and
    /// Control Center's window titled `title` (newer macOS shows mirroring there).
    private static func windows(title: String? = nil) -> [AXUIElement] {
        var result: [AXUIElement] = []
        if let ux = uxplayProcess {   // our own receiver: its video window
            let ax = AXUIElementCreateApplication(ux.processIdentifier)
            result += (attr(ax, kAXWindowsAttribute) as [AXUIElement]?) ?? []
        }
        for id in [AirPlayCapture.agentBundleID, AirPlayCapture.controlCenterBundleID] {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
                let ax = AXUIElementCreateApplication(app.processIdentifier)
                let wins = (attr(ax, kAXWindowsAttribute) as [AXUIElement]?) ?? []
                if id == AirPlayCapture.agentBundleID {
                    result += wins
                } else {
                    result += wins.filter { w in
                        let t: String = attr(w, kAXTitleAttribute) ?? ""
                        return title.map { !$0.isEmpty && t == $0 } ?? (!t.isEmpty && t != "Control Center")
                    }
                }
            }
        }
        return result
    }

    /// Logs every AirPlay window Accessibility can see, with its attributes.
    static func dump() {
        for id in [AirPlayCapture.agentBundleID, AirPlayCapture.controlCenterBundleID] {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) {
                let ax = AXUIElementCreateApplication(app.processIdentifier)
                let wins = (attr(ax, kAXWindowsAttribute) as [AXUIElement]?) ?? []
                log("\(id) pid \(app.processIdentifier): \(wins.count) AX windows: \(wins.map { (attr($0, kAXTitleAttribute) as String?) ?? "-" })")
            }
        }
        for (i, w) in windows().enumerated() {
            var names: CFArray?
            AXUIElementCopyAttributeNames(w, &names)
            let full: Bool? = attr(w, "AXFullScreen")
            log("  AX window \(i): role \((attr(w, kAXRoleAttribute) as String?) ?? "?") subrole \((attr(w, kAXSubroleAttribute) as String?) ?? "?") pos \(point(w, kAXPositionAttribute).map { "\($0)" } ?? "?") size \(size(w, kAXSizeAttribute).map { "\($0)" } ?? "?") fullScreen \(full.map { "\($0)" } ?? "?") attrs \((names as? [String]) ?? [])")
        }
    }

    /// Control Center's full-screen black backdrop (untitled, screen-sized) shown behind mirroring.
    private static func backdrops() -> [AXUIElement] {
        let screen = NSScreen.screens.first?.frame.size ?? .zero
        var out: [AXUIElement] = []
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: AirPlayCapture.controlCenterBundleID) {
            let ax = AXUIElementCreateApplication(app.processIdentifier)
            for w in (attr(ax, kAXWindowsAttribute) as [AXUIElement]?) ?? [] {
                let t: String = attr(w, kAXTitleAttribute) ?? ""
                if t.isEmpty, let sz = size(w, kAXSizeAttribute),
                   sz.width >= screen.width * 0.9, sz.height >= screen.height * 0.9 { out.append(w) }
            }
        }
        return out
    }

    private static func move(_ w: AXUIElement, to p: CGPoint) -> AXError {
        var p = p
        guard let v = AXValueCreate(.cgPoint, &p) else { return .failure }
        return AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, v)
    }

    /// Ends mirroring by pressing the mirroring window's close button.
    @MainActor
    static func stopMirroring() {
        if let ux = uxplayProcess {
            // Our own receiver: restarting it drops the phone's connection.
            ux.terminate()
            ux.waitUntilExit()
            uxplayProcess = nil
            log("Stop AirPlay: restarted UxPlay")
            startUxPlay()
            return
        }
        for w in windows() {
            if let close: AXUIElement = attr(w, kAXCloseButtonAttribute) {
                let err = AXUIElementPerformAction(close, kAXPressAction as CFString)
                log("Stop AirPlay: pressed close button → \(err.rawValue)")
            } else {
                log("Stop AirPlay: no close button on window")
            }
        }
    }

    enum Result { case noPermission, noWindow, leavingFullScreen, parked, alreadyParked }

    /// Takes the AirPlay window out of full screen and moves it behind `target`
    /// (our window's frame, AppKit coordinates). Call repeatedly; it only acts when needed.
    @MainActor
    static func tame(title: String, behind target: NSRect) -> Result {
        guard trusted(prompt: false) else { return .noPermission }
        // The largest AirPlay window is the mirroring one.
        let wins = windows(title: title).compactMap { w -> (AXUIElement, CGSize)? in
            guard let s = size(w, kAXSizeAttribute), s.width > 150, s.height > 150 else { return nil }
            return (w, s)
        }
        guard let (win, _) = wins.max(by: { $0.1.width * $0.1.height < $1.1.width * $1.1.height }) else {
            if !loggedNoAXWindow { loggedNoAXWindow = true; log("Accessibility sees no AirPlay window"); dump() }
            return .noWindow
        }
        if let full: Bool = attr(win, "AXFullScreen"), full {
            let err = AXUIElementSetAttributeValue(win, "AXFullScreen" as CFString, kCFBooleanFalse)
            log("AirPlay window is full screen; leaving full screen → AX error \(err.rawValue)")
            return .leavingFullScreen   // the animation takes a moment; park it on the next pass
        }
        // UxPlay's window is an ordinary window: put it exactly behind ours (macOS won't let a
        // normal window go fully off-screen). Remember where it ended up so we don't loop.
        if let ux = uxplayProcess, isWindow(win, ofPID: ux.processIdentifier) {
            let mainHeight = NSScreen.screens.first?.frame.height ?? target.maxY
            var pos = CGPoint(x: target.minX, y: mainHeight - target.maxY)
            var sz = target.size
            let p = point(win, kAXPositionAttribute) ?? .zero, s = size(win, kAXSizeAttribute) ?? .zero
            let wanted = CGRect(origin: pos, size: sz)
            if lastWanted == wanted, let got = lastGot, abs(got.minX - p.x) < 2, abs(got.minY - p.y) < 2,
               abs(got.width - s.width) < 2, abs(got.height - s.height) < 2 {
                return .alreadyParked
            }
            if abs(p.x - pos.x) < 2, abs(p.y - pos.y) < 2, abs(s.width - sz.width) < 2, abs(s.height - sz.height) < 2 {
                return .alreadyParked
            }
            _ = AXValueCreate(.cgSize, &sz).map { AXUIElementSetAttributeValue(win, kAXSizeAttribute as CFString, $0) }
            _ = AXValueCreate(.cgPoint, &pos).map { AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, $0) }
            let np = point(win, kAXPositionAttribute) ?? .zero, ns = size(win, kAXSizeAttribute) ?? .zero
            lastWanted = wanted
            lastGot = CGRect(origin: np, size: ns)
            log("parked UxPlay window behind ours: wanted \(wanted), got \(lastGot!)")
            return .parked
        }
        // It can be moved but not resized, so park it just past the right edge of all screens,
        // where it covers nothing. (ScreenCaptureKit still captures off-screen windows.)
        _ = target
        let rightEdge = NSScreen.screens.map(\.frame.maxX).max() ?? 1470
        var pos = CGPoint(x: rightEdge + 50, y: 0)
        // Park the black full-screen backdrop too (it's what covered the screen).
        for b in backdrops() {
            if let p = point(b, kAXPositionAttribute), abs(p.x - pos.x) < 2 { continue }
            let e = move(b, to: pos)
            log("parked Control Center backdrop off-screen (err \(e.rawValue)); now \(point(b, kAXPositionAttribute).map { "\($0)" } ?? "?")")
        }
        if let p = point(win, kAXPositionAttribute), abs(p.x - pos.x) < 2, abs(p.y - pos.y) < 2 {
            return .alreadyParked
        }
        let posErr = AXValueCreate(.cgPoint, &pos).map {
            AXUIElementSetAttributeValue(win, kAXPositionAttribute as CFString, $0) }
        log("parked AirPlay window off-screen at \(pos) (pos err \(posErr?.rawValue ?? -1)); now \(point(win, kAXPositionAttribute).map { "\($0)" } ?? "?") \(size(win, kAXSizeAttribute).map { "\($0)" } ?? "?")")
        return .parked
    }
}
