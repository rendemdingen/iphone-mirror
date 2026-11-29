// DIY iPhone Mirroring — SwiftUI client for WebDriverAgent (WDA).
// Video: WDA's MJPEG server (port 9100). Input: WDA HTTP API (port 8100).
// Set WDA_HOST=<iphone-ip> to go over Wi-Fi instead of an iproxy USB tunnel.

import SwiftUI
import AppKit
import ScreenCaptureKit
import CoreMedia

// The phone's address. Set once at startup (before any request), then only read.
nonisolated(unsafe) var wdaHost = ProcessInfo.processInfo.environment["WDA_HOST"] ?? "127.0.0.1"
var wdaBase: URL { URL(string: "http://\(wdaHost):8100")! }
var mjpegURL: URL { URL(string: "http://\(wdaHost):9100")! }

/// The project folder (holds start-wda.sh). make-app.sh stores it in the app's Info.plist;
/// otherwise assume the app sits inside it.
let projectDir: String = (Bundle.main.object(forInfoDictionaryKey: "MirrorProjectDir") as? String)
    ?? Bundle.main.bundleURL.deletingLastPathComponent().path

/// WebDriverAgent started by this app (auto mode); stopped again when the app quits.
nonisolated(unsafe) var wdaProcess: Process?

/// Our own AirPlay receiver (UxPlay, built into the project folder by build-uxplay.sh).
/// macOS's built-in receiver shows mirroring as a modal system dialog that locks the whole Mac,
/// so the phone mirrors to this one ("iPhone Mirror") instead.
nonisolated(unsafe) var uxplayProcess: Process?
let uxplayName = "iPhone Mirror"

func startUxPlay() {
    let bin = projectDir + "/uxplay-build/uxplay"
    guard FileManager.default.isExecutableFile(atPath: bin), uxplayProcess == nil else { return }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: bin)
    // -nh: no "@host" suffix; -vsync no: show frames as soon as they arrive (lowest delay);
    // -nohold: a new connection may take over; -fps 60.
    p.arguments = ["-n", uxplayName, "-nh", "-vsync", "no", "-fps", "60", "-nohold"]
    var env = ProcessInfo.processInfo.environment
    // Finder-launched apps get a bare PATH. Homebrew: /opt/homebrew (Apple Silicon) or /usr/local (Intel).
    let brew = FileManager.default.fileExists(atPath: "/opt/homebrew/bin/brew") ? "/opt/homebrew" : "/usr/local"
    env["PATH"] = "\(brew)/bin:/usr/bin:/bin"
    env["GST_PLUGIN_SYSTEM_PATH"] = "\(brew)/lib/gstreamer-1.0"
    p.environment = env
    let log = FileHandle(forWritingAtPath: NSHomeDirectory() + "/Library/Logs/iPhoneMirror-uxplay.log")
        ?? { FileManager.default.createFile(atPath: NSHomeDirectory() + "/Library/Logs/iPhoneMirror-uxplay.log", contents: nil)
             return FileHandle(forWritingAtPath: NSHomeDirectory() + "/Library/Logs/iPhoneMirror-uxplay.log") }()
    log?.seekToEndOfFile()
    p.standardOutput = log
    p.standardError = log
    do { try p.run(); uxplayProcess = p; AirPlayWindow.log("UxPlay started, pid \(p.processIdentifier)") }
    catch { AirPlayWindow.log("UxPlay failed to start: \(error)") }
}

/// Is WDA answering at this host?
func wdaAlive(_ host: String) async -> Bool {
    guard let url = URL(string: "http://\(host):8100/status") else { return false }
    var req = URLRequest(url: url); req.timeoutInterval = 2
    guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
    return (resp as? HTTPURLResponse)?.statusCode == 200
}

// MARK: - WDA HTTP client

struct WDAError: LocalizedError {
    let code: String      // W3C error code, e.g. "invalid session id"
    let message: String
    var errorDescription: String? {
        // WDA's raw errors are huge nested dumps; say what actually matters.
        if message.contains("Locked") || message.contains("could not be, unlocked") {
            return "iPhone is locked: unlock it to control it"
        }
        let short = message.split(separator: "\n").first.map(String.init) ?? ""
        return short.count > 100 ? "\(code): \(short.prefix(100))…" : "\(code): \(short)"
    }
    var isSessionGone: Bool { code == "invalid session id" || code == "no session" }
}

actor WDA {
    private var sessionId: String?

    @discardableResult
    func request(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        var req = URLRequest(url: wdaBase.appendingPathComponent(path))
        req.httpMethod = method
        req.timeoutInterval = 10
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        // WDA reports failures as {"value": {"error": ..., "message": ...}}, usually with a 4xx/5xx.
        if let v = json["value"] as? [String: Any], let code = v["error"] as? String {
            throw WDAError(code: code, message: (v["message"] as? String) ?? "")
        }
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw WDAError(code: "HTTP \(http.statusCode)", message: path)
        }
        return json
    }

    private func sid() throws -> String {
        guard let s = sessionId else { throw WDAError(code: "no session", message: "not connected yet") }
        return s
    }

    var isConnected: Bool { sessionId != nil }
    func forgetSession() { sessionId = nil }

    /// Opens a session, tunes the MJPEG stream, returns the screen size in points.
    func connect() async throws -> CGSize {
        let r = try await request("POST", "session", ["capabilities": [String: Any]()])
        sessionId = (r["sessionId"] as? String)
            ?? ((r["value"] as? [String: Any])?["sessionId"] as? String)
        let s = try sid()

        try await request("POST", "session/\(s)/appium/settings", ["settings": [
            "mjpegServerFramerate": 30,
            "mjpegScalingFactor": 50,          // % of native resolution
            "mjpegServerScreenshotQuality": 60, // JPEG quality
            // Don't make apps wait/settle around every touch. By default WDA polls the app
            // until it is "idle" after each tap/swipe; busy apps like TikTok never are, and the
            // polling (plus reading their huge view tree) froze TikTok until iOS killed it.
            "animationCoolOffTimeout": 0,
            "waitForIdleTimeout": 0,
            "snapshotMaxDepth": 1,
            "shouldUseCompactResponses": true,
            "mjpegFixOrientation": true,          // send frames upright when the phone is on its side
        ]])

        // The physical screen in points. (window/size is the *active app's* window, which
        // apps like TikTok can report differently: taps then landed in the wrong place.)
        if let scr = try? await request("GET", "session/\(s)/wda/screen"),
           let v = (scr["value"] as? [String: Any])?["screenSize"] as? [String: Any],
           let w = (v["width"] as? NSNumber)?.doubleValue,
           let h = (v["height"] as? NSNumber)?.doubleValue, w > 0, h > 0 {
            return CGSize(width: w, height: h)
        }
        let size = try await request("GET", "session/\(s)/window/size")
        if let v = size["value"] as? [String: Any],
           let w = (v["width"] as? NSNumber)?.doubleValue,
           let h = (v["height"] as? NSNumber)?.doubleValue {
            return CGSize(width: w, height: h)
        }
        return CGSize(width: 393, height: 852)
    }

    /// Taps, long presses and swipes all go through W3C touch actions in absolute screen
    /// points ("viewport" origin). /wda/tap measures from the active app's window instead,
    /// which put taps in the wrong spot in some apps.
    private func touch(_ steps: [[String: Any]]) async throws {
        let s = try sid()
        try await request("POST", "session/\(s)/actions", ["actions": [[
            "type": "pointer", "id": "finger1",
            "parameters": ["pointerType": "touch"],
            "actions": steps,
        ] as [String: Any]]])
    }

    func tap(_ p: CGPoint) async throws {
        try await touch([
            ["type": "pointerMove", "duration": 0, "x": p.x, "y": p.y, "origin": "viewport"],
            ["type": "pointerDown", "button": 0],
            ["type": "pause", "duration": 40],
            ["type": "pointerUp", "button": 0],
        ])
    }

    /// A real finger swipe (W3C touch actions): touch down at `a`, move to `b` over `seconds`, lift.
    /// Lifting while still moving gives the swipe its speed, so feeds like TikTok scroll
    /// (the old press-then-drag call moved slowly and stopped dead).
    func swipe(from a: CGPoint, to b: CGPoint, seconds: Double) async throws {
        let ms = Int((min(max(seconds, 0.05), 2.0) * 1000).rounded())
        try await touch([
            ["type": "pointerMove", "duration": 0, "x": a.x, "y": a.y, "origin": "viewport"],
            ["type": "pointerDown", "button": 0],
            ["type": "pointerMove", "duration": ms, "x": b.x, "y": b.y, "origin": "viewport"],
            ["type": "pointerUp", "button": 0],
        ])
    }

    /// Touch and hold without moving (context menus, app-icon menus).
    func longPress(_ p: CGPoint, seconds: Double = 0.8) async throws {
        try await touch([
            ["type": "pointerMove", "duration": 0, "x": p.x, "y": p.y, "origin": "viewport"],
            ["type": "pointerDown", "button": 0],
            ["type": "pause", "duration": Int(seconds * 1000)],
            ["type": "pointerUp", "button": 0],
        ])
    }

    /// The phone's current interface orientation: "PORTRAIT", "LANDSCAPE", "UIA_DEVICE_ORIENTATION_LANDSCAPERIGHT", ...
    func orientation() async throws -> String {
        let s = try sid()
        let r = try await request("GET", "session/\(s)/orientation")
        return (r["value"] as? String) ?? "PORTRAIT"
    }

    func keys(_ text: String) async throws {
        let s = try sid()
        try await request("POST", "session/\(s)/wda/keys", ["value": text.map(String.init)])
    }

    func home() async throws {
        try await request("POST", "wda/homescreen")
    }
}

// MARK: - MJPEG stream (multipart/x-mixed-replace → JPEG frames)

final class MJPEGStream: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    var onFrame: ((NSImage) -> Void)?
    var onDrop: (() -> Void)?
    // Everything below is touched only on `queue` (the URLSession delegate queue), so no data races.
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.name = "mjpeg"
        return q
    }()
    private var buffer = Data()
    private var task: URLSessionDataTask?
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 5          // no bytes for 5 s → treat as dropped
        cfg.timeoutIntervalForResource = .infinity // the stream itself never "finishes"
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg, delegate: self, delegateQueue: queue)
    }()
    private let soiMarker = Data([0xFF, 0xD8])
    private let eoiMarker = Data([0xFF, 0xD9])

    private var paused = false

    func start() {
        queue.addOperation { [self] in
            paused = false
            task?.cancel()
            buffer.removeAll()
            task = session.dataTask(with: mjpegURL)
            task?.resume()
        }
    }

    /// Stop streaming (AirPlay is showing the screen instead), so the phone stops taking screenshots.
    func stop() {
        queue.addOperation { [self] in
            paused = true
            task?.cancel()
            task = nil
            buffer.removeAll()
        }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task else { return }
        buffer.append(data)
        var latest: NSImage?
        while let soi = buffer.range(of: soiMarker),
              let eoi = buffer.range(of: eoiMarker, in: soi.upperBound..<buffer.endIndex) {
            let jpeg = buffer.subdata(in: soi.lowerBound..<eoi.upperBound)
            buffer.removeSubrange(buffer.startIndex..<eoi.upperBound)
            if let img = NSImage(data: jpeg) { latest = img }
        }
        // Only hand the newest frame to the UI; older ones in the same chunk are already stale.
        if let latest { onFrame?(latest) }
        if buffer.count > 8_000_000 { buffer.removeAll() } // resync if garbage piles up
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard t === task, !paused else { return } // an old task we cancelled ourselves
        task = nil
        onDrop?()
        // Stream dropped (phone locked, WDA restarted…) → retry.
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [weak self] in self?.start() }
    }
}

// MARK: - AirPlay video (macOS AirPlay Receiver window → this window, via ScreenCaptureKit)

/// Mirrors the iPhone's AirPlay screen-mirroring window into our own window.
/// AirPlay uses the phone's hardware video encoder, so it has far less delay than WDA's JPEGs.
final class AirPlayCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// Frames are shown by setting this layer's contents to the captured IOSurface (no copies).
    let layer: CALayer = {
        let l = CALayer()
        l.contentsGravity = .resizeAspect
        l.backgroundColor = NSColor.black.cgColor
        return l
    }()
    var onStop: (() -> Void)?
    private(set) var isRunning = false
    private var stream: SCStream?
    private var windowFrame: CGRect = .zero
    private var aspect: CGFloat = 0
    private let queue = DispatchQueue(label: "airplay-frames", qos: .userInteractive)
    private var frames = 0               // touched only on `queue`
    private var lastReport = Date()

    static let agentBundleID = "com.apple.AirPlayUIAgent"
    /// On newer macOS the mirroring view is a Control Center window titled with the phone's name.
    static let controlCenterBundleID = "com.apple.controlcenter"

    static func isMirroringWindow(_ w: SCWindow) -> Bool {
        guard w.frame.width > 150, w.frame.height > 150 else { return false }
        if let ux = uxplayProcess, w.owningApplication?.processID == ux.processIdentifier {
            // UxPlay also keeps a hidden 320×272 helper window; both are titled "OpenGL renderer",
            // so tell them apart by size.
            return w.frame.height > 300 && w.frame.width > 300
        }
        switch w.owningApplication?.bundleIdentifier {
        case agentBundleID: return true
        case controlCenterBundleID:
            let t = w.title ?? ""
            return !t.isEmpty && t != "Control Center"
        default: return false
        }
    }

    /// The AirPlay Receiver's mirroring window, if one is open. (Throws when the app has no
    /// Screen Recording permission yet; the first call makes macOS ask for it.)
    static func findWindow() async throws -> SCWindow? {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        return content.windows
            .filter(isMirroringWindow)
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// The phone picture inside the AirPlay window: AirPlay letterboxes it, centred.
    static func cropRect(window: CGSize, aspect: CGFloat) -> CGRect {
        var w = window.width, h = w / aspect
        if h > window.height { h = window.height; w = h * aspect }
        return CGRect(x: (window.width - w) / 2, y: (window.height - h) / 2, width: w, height: h)
    }

    private func configuration(for window: SCWindow, scale: CGFloat, aspect: CGFloat) -> SCStreamConfiguration {
        // UxPlay's window has a normal title bar ("OpenGL renderer"); leave it out of the crop.
        let titleBar: CGFloat = (uxplayProcess.map { window.owningApplication?.processID == $0.processIdentifier } ?? false) ? 28 : 0
        var crop = Self.cropRect(window: CGSize(width: window.frame.width, height: window.frame.height - titleBar), aspect: aspect)
        crop.origin.y += titleBar
        let cfg = SCStreamConfiguration()
        cfg.sourceRect = crop
        cfg.width = Int(crop.width * scale)
        cfg.height = Int(crop.height * scale)
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        cfg.queueDepth = 3
        cfg.showsCursor = false
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        return cfg
    }

    func start(window: SCWindow, aspect: CGFloat) async throws {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let cfg = configuration(for: window, scale: CGFloat(filter.pointPixelScale), aspect: aspect)
        let s = SCStream(filter: filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
        queue.async { self.frames = 0; self.lastReport = Date() }
        windowFrame = window.frame
        self.aspect = aspect
        isRunning = true
    }

    /// Re-crop when the AirPlay window is resized (e.g. leaves full screen) or the phone rotates.
    func update(window: SCWindow, aspect: CGFloat) async {
        guard let stream, window.frame.size != windowFrame.size || abs(aspect - self.aspect) > 0.01 else { return }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        try? await stream.updateConfiguration(configuration(for: window, scale: CGFloat(filter.pointPixelScale), aspect: aspect))
        windowFrame = window.frame
        self.aspect = aspect
    }

    func stop() async {
        guard let s = stream else { return }
        stream = nil
        isRunning = false
        try? await s.stopCapture()
    }

    func stream(_ s: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false)
                          as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pb = CMSampleBufferGetImageBuffer(sb),
              let surface = CVPixelBufferGetIOSurface(pb)?.takeUnretainedValue() else { return }
        frames += 1
        let now = Date()
        if now.timeIntervalSince(lastReport) > 5 {
            AirPlayWindow.log("AirPlay capture: \(Int(Double(frames) / now.timeIntervalSince(lastReport))) fps")
            frames = 0; lastReport = now
        }
        DispatchQueue.main.async { [layer] in
            CATransaction.begin()
            CATransaction.setDisableActions(true)   // no fade between frames
            layer.contents = surface
            CATransaction.commit()
        }
    }

    func stream(_ s: SCStream, didStopWithError error: Error) {
        stream = nil
        isRunning = false
        onStop?()
    }
}

/// Hosts the AirPlay layer in SwiftUI. The layer is sized in layout() (it stayed 0×0 before,
/// so the window showed only black).
final class AirPlayNSView: NSView {
    let content: CALayer
    init(content: CALayer) {
        self.content = content
        super.init(frame: .zero)
        layer = CALayer()          // layer-hosting: set the layer before wantsLayer
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(content)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        content.frame = bounds
        CATransaction.commit()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the SwiftUI gesture
}

struct AirPlayView: NSViewRepresentable {
    let capture: AirPlayCapture
    func makeNSView(context: Context) -> AirPlayNSView { AirPlayNSView(content: capture.layer) }
    func updateNSView(_ v: AirPlayNSView, context: Context) { v.needsLayout = true }
}

// MARK: - Model

@MainActor
final class Mirror: ObservableObject {
    @Published var frame: NSImage?
    @Published var status = "Starting…"
    /// The screen in points *as it currently faces*: 402×874 upright, 874×402 on its side.
    /// Touch mapping, the AirPlay crop and the view's shape all use this.
    @Published var pointSize = CGSize(width: 402, height: 874)  // iPhone 16 Pro until WDA says otherwise
    /// The same screen, always upright.
    private var portraitSize = CGSize(width: 402, height: 874)
    @Published var landscape = false

    /// Where the phone view sits in the window (top-left origin), for mapping scroll events.
    var viewFrame: CGRect = .zero

    let wda = WDA()
    let stream = MJPEGStream()
    let airplay = AirPlayCapture()
    /// True while the picture comes from AirPlay instead of WDA's JPEG stream.
    @Published var airplayActive = false
    @Published var airplayHint: String?
    private var keyMonitor: Any?

    private var started = false
    private var connecting = false
    /// True once we know the phone's address. Until then input is ignored, so a stray click
    /// can't start a reconnect loop against the wrong host (and bury the real status).
    private var hostKnown = false

    func start() {
        guard !started else { return }   // onAppear can fire more than once
        started = true
        stream.onFrame = { [weak self] img in
            Task { @MainActor in self?.frame = img }
        }
        stream.onDrop = { [weak self] in
            Task { @MainActor in self?.frame = nil }
        }
        installKeyMonitor()
        installScrollMonitor()
        startUxPlay()
        watchAirPlay()
        let env = ProcessInfo.processInfo.environment
        let auto = env["WDA_HOST"] == nil
            && (Bundle.main.bundleURL.pathExtension == "app" || CommandLine.arguments.contains("--auto"))
        if auto {
            Task { await autoStart() }
        } else {
            status = "Connecting to \(wdaHost)…"
            hostKnown = true
            stream.start()
            reconnect()
        }
    }

    // MARK: Auto mode (Desktop app): find WDA, or start it on the phone over Wi-Fi.

    private func autoStart() async {
        let last = UserDefaults.standard.string(forKey: "lastHost")
        for host in [last, "127.0.0.1"].compactMap({ $0 }) {
            status = "Looking for WebDriverAgent at \(host)…"
            if await wdaAlive(host) { return use(host) }
        }
        var resigned = false
        while true {
            status = "Starting WebDriverAgent on your iPhone… (unlock it)"
            let (host, log) = await launchWDA(resign: resigned)
            if let host { return use(host) }
            let text = log.joined(separator: "\n")
            let signingProblem = ["expired", "invalid code signature", "profile", "provisioning"]
                .contains { text.localizedCaseInsensitiveContains($0) }
            if signingProblem && !text.localizedCaseInsensitiveContains("not trusted") && !resigned {
                resigned = true          // free Apple ID signing runs out after 7 days: re-sign once
                status = "Re-signing WebDriverAgent (7-day limit)…"
                continue
            }
            let hint = text.localizedCaseInsensitiveContains("not trusted")
                ? "Trust the developer certificate: Settings → General → VPN & Device Management."
                : text.localizedCaseInsensitiveContains("locked") ? "Unlock your iPhone."
                : "Is the iPhone unlocked and on the same Wi-Fi?"
            status = "Couldn't start WebDriverAgent. \(hint) Retrying…"
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func use(_ host: String) {
        wdaHost = host
        hostKnown = true
        UserDefaults.standard.set(host, forKey: "lastHost")
        status = "Connecting to \(host)…"
        if !airplayActive { stream.start() }
        reconnect()
    }

    /// Runs start-wda.sh and waits for WDA's "ServerURLHere->http://IP:8100" line.
    /// Returns the phone's IP, or nil plus the output lines if it stopped first.
    private func launchWDA(resign: Bool) async -> (String?, [String]) {
        wdaProcess?.terminate()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [projectDir + "/start-wda.sh"] + (resign ? ["--resign"] : [])
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (nil, ["could not run start-wda.sh: \(error)"]) }
        wdaProcess = p
        let last = UserDefaults.standard.string(forKey: "lastHost")
        let onStatus: @Sendable (String) -> Void = { [weak self] msg in
            Task { @MainActor in
                guard let self, !self.hostKnown else { return }
                if msg == "unlock" {
                    self.status = "Unlock your iPhone: WebDriverAgent starts as soon as it's unlocked."
                } else if !self.status.hasPrefix("Unlock") {
                    self.status = "Waiting for the iPhone… (unlocked, same Wi-Fi?)"
                }
            }
        }
        // Race: WDA's "ServerURLHere" line (can arrive late: xcodebuild buffers its output)
        // against polling the phone's last known address.
        return await withTaskGroup(of: (String?, [String]).self) { g in
            g.addTask { await Mirror.readWDAOutput(pipe, onStatus: onStatus) }
            if let last {
                g.addTask {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(2))
                        if await wdaAlive(last) { return (last, []) }
                    }
                    return (nil, [])
                }
            }
            var result: (String?, [String]) = (nil, [])
            for await r in g {
                result = r
                // The script ending without a host is final; a cancelled poll is not.
                if r.0 != nil || !r.1.isEmpty || last == nil { break }
            }
            g.cancelAll()
            return result
        }
    }

    /// Reads start-wda.sh's output until WDA prints its address, or the script ends.
    nonisolated static func readWDAOutput(_ pipe: Pipe, onStatus: @escaping @Sendable (String) -> Void) async -> (String?, [String]) {
        var lines: [String] = []
        do {
            for try await line in pipe.fileHandleForReading.bytes.lines {
                lines.append(line)
                if line.contains("Unlock") || line.contains("device is locked") { onStatus("unlock") }
                else if line.contains("destination is not ready") { onStatus("waiting") }
                if let r = line.range(of: #"ServerURLHere->http://([^:/]+):8100"#, options: .regularExpression) {
                    let url = String(line[r]).replacingOccurrences(of: "ServerURLHere->http://", with: "")
                    return (url.replacingOccurrences(of: ":8100", with: ""), lines)
                }
            }
        } catch {}
        return (nil, lines.isEmpty ? ["start-wda.sh ended"] : lines)   // ended without WDA coming up
    }

    /// Opens a WDA session, retrying every 2 s until WDA answers.
    func reconnect() {
        guard hostKnown, !connecting else { return }
        connecting = true
        Task {
            while true {
                do {
                    let size = try await wda.connect()
                    // /wda/screen follows the orientation; keep an upright copy.
                    portraitSize = size.width > size.height ? CGSize(width: size.height, height: size.width) : size
                    applyOrientation(landscape)
                    watchOrientation()
                    status = "Connected to \(wdaHost)"
                    break
                } catch {
                    status = "Waiting for WDA at \(wdaHost)… (\(error.localizedDescription))"
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            connecting = false
        }
    }

    func send(_ op: @escaping @Sendable (WDA) async throws -> Void) {
        guard hostKnown else { return }   // still finding/starting WDA
        let wda = self.wda
        Task {
            do { try await op(wda) }
            catch let e as WDAError where e.isSessionGone {
                // WDA was restarted (or never connected): get a fresh session.
                await wda.forgetSession()
                status = "Session lost, reconnecting…"
                reconnect()
            }
            catch {
                status = "Error: \(error.localizedDescription)"
                if let e = error as? WDAError {
                    AirPlayWindow.log("WDA error (AirPlay \(airplayActive ? "on" : "off")): \(e.code): \(e.message.prefix(2000))")
                } else {
                    AirPlayWindow.log("request error (AirPlay \(airplayActive ? "on" : "off")): \(error)")
                }
            }
        }
    }

    // MARK: Orientation (phone on its side)

    private var watchingOrientation = false

    /// Every 1.5 s ask WDA which way the phone faces. (One cheap attribute read; unlike the
    /// old idle-waiting it doesn't make apps do heavy work.)
    private func watchOrientation() {
        guard !watchingOrientation else { return }
        watchingOrientation = true
        let wda = self.wda
        Task {
            while true {
                try? await Task.sleep(for: .seconds(1.5))
                guard let o = try? await wda.orientation() else { continue }
                let side = o.uppercased().contains("LANDSCAPE")
                if side != landscape {
                    AirPlayWindow.log("orientation: \(o)")
                    applyOrientation(side)
                }
            }
        }
    }

    private func applyOrientation(_ side: Bool) {
        let changed = side != landscape
        landscape = side
        pointSize = side ? CGSize(width: portraitSize.height, height: portraitSize.width) : portraitSize
        if changed { reshapeWindow() }
    }

    /// Turn our window wide (or tall again) to match the phone, keeping its top-left corner.
    /// The AirPlay window behind it follows on the next check, and the crop is redone then too.
    private func reshapeWindow() {
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.title == "iPhone" }) else { return }
        let content = w.contentRect(forFrameRect: w.frame)
        let wide = content.width > content.height
        guard wide != landscape else { return }
        let bar: CGFloat = 40                         // bottom bar + padding below the picture
        let picture = CGSize(width: content.width, height: content.height - bar)
        var size = CGSize(width: picture.height, height: picture.width + bar)   // swap the picture's sides
        if let vis = w.screen?.visibleFrame {         // keep it on screen
            let k = min(1, vis.width / size.width, vis.height / size.height)
            size = CGSize(width: size.width * k, height: size.height * k)
        }
        var frame = w.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: w.frame.minX, y: w.frame.maxY - frame.height)
        if let vis = w.screen?.visibleFrame {
            frame.origin.x = min(max(frame.origin.x, vis.minX), vis.maxX - frame.width)
            frame.origin.y = min(max(frame.origin.y, vis.minY), vis.maxY - frame.height)
        }
        w.setFrame(frame, display: true, animate: true)
    }

    // MARK: AirPlay watcher

    /// Every 2 s: if the Mac's AirPlay Receiver is showing the phone, switch the picture to it
    /// (and pause WDA's JPEG stream); when AirPlay ends, switch back.
    private func watchAirPlay() {
        airplay.onStop = { [weak self] in
            Task { @MainActor in self?.airplayEnded() }
        }
        Task {
            var asked = false
            var lastSeen = false
            AirPlayWindow.log("app started; accessibility trusted: \(AirPlayWindow.trusted(prompt: false))")
            // Ask up front, so iPhone Mirror shows up in Privacy & Security → Accessibility.
            if !AirPlayWindow.trusted(prompt: false) {
                askedAccessibility = true
                _ = AirPlayWindow.trusted(prompt: true)
            }
            while true {
                do {
                    let window = try await AirPlayCapture.findWindow()
                    if (window != nil) != lastSeen {
                        lastSeen = window != nil
                        AirPlayWindow.log("ScreenCaptureKit: AirPlay window \(window.map { "found \($0.windowID) frame \($0.frame) onScreen \($0.isOnScreen) title \($0.title ?? "-")" } ?? "gone"); accessibility trusted: \(AirPlayWindow.trusted(prompt: false))")
                        if window != nil { AirPlayWindow.dump() }
                    }
                    airplayHint = nil
                    let aspect = pointSize.width / pointSize.height
                    if let window {
                        keepAirPlayWindowHidden(title: window.title ?? "")
                        if airplay.isRunning {
                            await airplay.update(window: window, aspect: aspect)
                        } else {
                            try await airplay.start(window: window, aspect: aspect)
                            airplayActive = true
                            stream.stop()
                        }
                    } else if airplay.isRunning {
                        await airplay.stop()
                        airplayEnded()
                    }
                } catch {
                    // No Screen Recording permission (yet): keep using WDA's video.
                    if !asked { asked = true; AirPlayWindow.log("ScreenCaptureKit error: \(error)") }
                    airplayHint = "For AirPlay video, allow iPhone Mirror under System Settings → Privacy & Security → Screen & System Audio Recording."
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var askedAccessibility = false

    /// macOS opens the AirPlay window full screen, which takes over the Mac. Take it out of
    /// full screen and park it behind our window (needs Accessibility permission).
    private func keepAirPlayWindowHidden(title: String) {
        guard let ours = NSApp.windows.first(where: { $0.isVisible && $0.title == "iPhone" }) else { return }
        switch AirPlayWindow.tame(title: title, behind: ours.frame) {
        case .noPermission:
            if !askedAccessibility {
                askedAccessibility = true
                _ = AirPlayWindow.trusted(prompt: true)
            }
            airplayHint = "Allow iPhone Mirror under Privacy & Security → Accessibility, so it can hide the full-screen AirPlay window."
        case .parked:
            ours.orderFrontRegardless()   // keep the AirPlay window behind us
            NSApp.activate(ignoringOtherApps: true)
        case .leavingFullScreen, .alreadyParked, .noWindow:
            break
        }
    }

    private func airplayEnded() {
        guard airplayActive else { return }
        airplayActive = false
        if hostKnown { stream.start() }
    }

    // MARK: Coordinates

    /// Where the aspect-fit screen image sits inside a view of this size.
    /// Uses the real frame's aspect (it changes on rotation), falling back to the point size.
    func fitRect(in size: CGSize) -> CGRect {
        let src = airplayActive ? pointSize
            : (frame?.size).flatMap { $0.width > 0 && $0.height > 0 ? $0 : nil } ?? pointSize
        let aspect = src.width / src.height
        var w = size.width, h = size.width / aspect
        if h > size.height { h = size.height; w = h * aspect }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    /// View coordinates → iPhone points (clamped so a drag that leaves the image stays on screen).
    func toPhone(_ p: CGPoint, _ r: CGRect) -> CGPoint {
        let x = min(max((p.x - r.minX) / r.width, 0), 1)
        let y = min(max((p.y - r.minY) / r.height, 0), 1)
        return CGPoint(x: x * pointSize.width, y: y * pointSize.height)
    }

    // MARK: Trackpad / mouse-wheel scrolling → one swipe per scroll gesture

    private var scrollMonitor: Any?
    private var scrollSum = CGSize.zero
    private var scrollStart: (time: Date, point: CGPoint)?
    private var scrollIdle: Task<Void, Never>?

    private func installScrollMonitor() {
        guard scrollMonitor == nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, let content = e.window?.contentView else { return e }
            if !e.momentumPhase.isEmpty { return nil }  // swallow trackpad inertia; the phone adds its own
            // Window coords (bottom-left origin) → view coords (top-left origin).
            let w = CGPoint(x: e.locationInWindow.x, y: content.bounds.height - e.locationInWindow.y)
            let local = CGPoint(x: w.x - viewFrame.minX, y: w.y - viewFrame.minY)
            if scrollStart == nil {
                guard fitRect(in: viewFrame.size).contains(local) else { return e }
                scrollStart = (Date(), local)
                scrollSum = .zero
            }
            // Natural scrolling on: deltas already follow the fingers. Off: flip them.
            let sign: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1
            let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12   // wheel "lines" → pixels
            scrollSum.width += e.scrollingDeltaX * sign * k
            scrollSum.height += e.scrollingDeltaY * sign * k
            scrollIdle?.cancel()
            if e.phase == .ended || e.phase == .cancelled {
                finishScroll()
            } else {
                // Mouse wheels have no phases: treat a short pause as the end.
                scrollIdle = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(150))
                    if !Task.isCancelled { self?.finishScroll() }
                }
            }
            return nil
        }
    }

    private func finishScroll() {
        defer { scrollStart = nil; scrollSum = .zero }
        guard let start = scrollStart, hypot(scrollSum.width, scrollSum.height) > 8 else { return }
        let r = fitRect(in: viewFrame.size)
        let a = toPhone(start.point, r)
        // Scale view pixels → phone points, boosted so a normal two-finger flick moves a full page,
        // but never more than ~45% of the screen per swipe.
        let scale = pointSize.height / r.height * 2.5
        let cap = pointSize.height * 0.45
        var d = CGSize(width: scrollSum.width * scale, height: scrollSum.height * scale)
        let len = hypot(d.width, d.height)
        if len > cap { d = CGSize(width: d.width / len * cap, height: d.height / len * cap) }
        // Start from the middle of the screen if the swipe would run off the edge.
        var from = a
        if from.y + d.height < 0 || from.y + d.height > pointSize.height { from.y = pointSize.height / 2 }
        if from.x + d.width < 0 || from.x + d.width > pointSize.width { from.x = pointSize.width / 2 }
        let start0 = from, to = CGPoint(x: from.x + d.width, y: from.y + d.height)
        send { try await $0.swipe(from: start0, to: to, seconds: 0.12) }
    }

    /// Mac keyboard → iPhone keyboard (only when a text field is focused on the phone).
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.modifierFlags.contains(.command) {
                if e.modifierFlags.contains(.shift), e.charactersIgnoringModifiers?.lowercased() == "h" {
                    self.send { try await $0.home() }   // ⇧⌘H = Home
                    return nil
                }
                return e
            }
            if e.modifierFlags.contains(.control) { return e }
            let text: String
            switch e.keyCode {
            case 51: text = "\u{8}"    // backspace (XCUIKeyboardKeyDelete is \b, not DEL)
            case 117: text = "\u{7F}"  // forward delete
            case 36, 76: text = "\n"   // return / keypad enter
            case 48: text = "\t"       // tab
            default:
                // Drop arrows/F-keys (U+F700…U+F8FF) and other control chars like Esc.
                text = String((e.characters ?? "").unicodeScalars.filter {
                    !(0xF700...0xF8FF).contains($0.value) && !CharacterSet.controlCharacters.contains($0)
                }.map(Character.init))
            }
            guard !text.isEmpty else { return e }
            self.send { try await $0.keys(text) }
            return nil
        }
    }
}

// MARK: - UI

struct PhoneView: View {
    @StateObject private var m = Mirror()
    @State private var dragStart: Date?

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack {
                    Color.black
                    if m.airplayActive {
                        AirPlayView(capture: m.airplay)
                            .aspectRatio(m.pointSize.width / m.pointSize.height, contentMode: .fit)
                    } else if let f = m.frame {
                        Image(nsImage: f).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Text(m.status).foregroundStyle(.secondary).lineLimit(4).padding()
                    }
                }
                .contentShape(Rectangle())
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { m.viewFrame = $0 }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in if dragStart == nil { dragStart = g.time } }
                        .onEnded { g in
                            let began = dragStart ?? g.time
                            dragStart = nil
                            let r = m.fitRect(in: geo.size)
                            guard r.contains(g.startLocation) else { return }
                            let a = m.toPhone(g.startLocation, r), b = m.toPhone(g.location, r)
                            let held = g.time.timeIntervalSince(began)
                            if hypot(g.translation.width, g.translation.height) < 4 {
                                if held > 0.5 { m.send { try await $0.longPress(a) } }   // click and hold
                                else { m.send { try await $0.tap(a) } }
                            } else {
                                // Replay the drag at the speed you made it, so flicks stay flicks.
                                m.send { try await $0.swipe(from: a, to: b, seconds: held) }
                            }
                        }
                )
            }
            HStack {
                Button("Home") { m.send { try await $0.home() } }
                if m.airplayActive {
                    Button("Stop AirPlay") { AirPlayWindow.stopMirroring() }
                        .help("Ends screen mirroring (presses the AirPlay window's close button).")
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(m.airplayActive ? "AirPlay · " + m.status : m.status)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if !m.airplayActive || m.airplayHint != nil {
                        // Say plainly how to get the fast video, instead of hiding it in a tooltip.
                        Text(m.airplayHint ?? "Slow video. For AirPlay: iPhone Control Center → Screen Mirroring → \(uxplayProcess != nil ? uxplayName : (Host.current().localizedName ?? "this Mac"))")
                            .font(.caption2).foregroundStyle(.orange).lineLimit(2).multilineTextAlignment(.trailing)
                    }
                }
            }
        }
        .padding(8)
        .frame(minWidth: m.landscape ? 560 : 280, minHeight: m.landscape ? 300 : 560)   // allow a wide window on its side
        .onAppear { m.start() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        // `swift run` starts a bare executable: make it a real foreground app so it gets key events.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationWillTerminate(_ n: Notification) {
        wdaProcess?.terminate()   // stop the WebDriverAgent this app started
        uxplayProcess?.terminate()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}

@main
struct MirrorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        WindowGroup("iPhone") { PhoneView() }
            .defaultSize(width: 420, height: 880)   // phone-shaped instead of a wide black window
            .windowResizability(.contentMinSize)
    }
}
