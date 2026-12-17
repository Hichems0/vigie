import AVFoundation
import AppKit
import CoreImage
import ImageIO

struct PreviewFrame {
    let image: CGImage
    let mask: [Bool]
    let cols: Int
    let rows: Int
}

/// The engine: camera on/off, motion events, alerts, remote commands, daily status.
/// Everything below `queue` is only touched on that serial queue; the @Published
/// properties are only set on the main thread, for the UI.
final class Monitor: ObservableObject {
    enum Phase: Equatable {
        case disarmed
        case arming(Date)
        case armed
        case problem(String)
    }

    @Published private(set) var phase: Phase = .disarmed
    @Published private(set) var isArmed = false
    @Published private(set) var level: Double = 0
    @Published private(set) var preview: PreviewFrame?
    @Published private(set) var lastMotion: Date?
    @Published private(set) var eventsToday = 0
    @Published private(set) var lastSendError: String?
    @Published private(set) var lastSendOK: Date?
    @Published private(set) var lastSendResultAt: Date?
    @Published private(set) var cameraProblem: String?
    @Published private(set) var commandAccess: CommandListener.Access = .disabled
    @Published private(set) var cameraName = ""
    @Published private(set) var liveLink: String?
    @Published private(set) var liveViewers = 0
    @Published private(set) var liveError: String?

    let messenger = Messenger()
    private let queue = DispatchQueue(label: "app.vigie.monitor", qos: .userInitiated)
    private let camera: Camera
    private let detector = MotionDetector()
    private let recorder = ClipRecorder()
    private let commands = CommandListener()
    private let live = LiveServer()
    private let ciContext = CIContext()
    private let launchedAt = Date()

    // MARK: state owned by `queue`
    private var armed = false
    private var armingUntil: Date?
    private var previewOpen = false
    private var cameraRunning = false
    private var cameraStarting = false
    private var cameraError: String?
    private var cameraErrorNotified = false
    private var cameraStartedAt = Date.distantPast
    private var lastFrameAt = Date.distantPast
    private var frameIndex = 0
    private var consecutive = 0
    private var lastEvent = Date.distantPast
    private var lastAlert = Date.distantPast
    private var suppressed = 0
    private var photoRequest: String?   // caption; "{time}" is replaced when the photo is taken
    private var videoRequest: String?
    private var dayKey = ""
    private var dayCount = 0
    private var lastMotionQ: Date?
    private var lastOnAC: Bool?
    private var lowBatteryWarned = false
    private var activity: NSObjectProtocol?
    private var timer: DispatchSourceTimer?
    private var lastCleanup = Date.distantPast
    private var liveViewersQ = 0
    private var lastLiveFrame = Date.distantPast
    private var lastHeartbeat = Date.distantPast

    init() {
        camera = Camera(queue: queue)
    }

    // MARK: - Public API (any thread)

    func startup() {
        camera.onFrame = { [weak self] buffer in self?.handleFrame(buffer) }
        camera.onFailure = { [weak self] message in self?.cameraFailed(message) }
        messenger.onResult = { [weak self] error in
            DispatchQueue.main.async {
                self?.lastSendError = error
                if error == nil { self?.lastSendOK = Date() }
                self?.lastSendResultAt = Date()
            }
        }
        commands.onCommand = { [weak self] command in self?.handleCommand(command) }
        commands.onAccess = { [weak self] access in DispatchQueue.main.async { self?.commandAccess = access } }
        commands.start()

        live.onViewersChanged = { [weak self] count in
            guard let self else { return }
            self.queue.async {
                self.liveViewersQ = count
                self.updateCamera()
            }
            DispatchQueue.main.async { self.liveViewers = count }
        }
        live.onAction = { [weak self] action in self?.handleWebAction(action) }
        live.statusJSON = { [weak self] in self?.queue.sync { self?.statusJSONQ() } ?? Data("{}".utf8) }
        live.onStateChanged = { [weak self] error in DispatchQueue.main.async { self?.liveError = error } }
        applyLiveSetting()
        reloadZones()
        refreshLink()

        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 5, repeating: 30)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t

        if Settings.armed && Settings.resumeAfterRestart {
            queue.async {
                self.armQ(delay: 0)
                self.messenger.send(text: "Vigie: \(Settings.computerName) was restarted (or Vigie reopened) at \(Fmt.shortTime(Date())). Watching again.")
            }
        } else {
            Settings.armed = false
        }
    }

    func arm(delay: Int) { queue.async { self.armQ(delay: delay) } }
    func disarm() { queue.async { self.disarmQ() } }

    func setPreview(open: Bool) {
        queue.async {
            self.previewOpen = open
            self.updateCamera()
            self.publish()
        }
    }

    func restartCamera() {
        queue.async {
            guard self.cameraRunning else { return }
            self.camera.stop()
            self.cameraRunning = false
            self.updateCamera()
        }
    }

    func sendTest() {
        queue.async {
            self.photoRequest = "Vigie test from \(Settings.computerName) at {time}. If this reached your phone with a photo, alerts work."
            self.updateCamera()
        }
    }

    func settingsChanged() {
        commands.refresh()
        applyLiveSetting()
        refreshLink()
        queue.async { self.updateActivity() }
    }

    func reloadZones() {
        let zones = Zones.load()
        queue.async { self.detector.zones = zones }
    }

    /// Sends the live view link by iMessage (it only opens on devices signed in to Tailscale).
    func sendLiveLink() {
        queue.async { self.messenger.send(text: self.liveLinkMessage()) }
    }

    private func applyLiveSetting() {
        if Settings.liveEnabled { live.start() } else { live.stop() }
    }

    private func refreshLink() {
        let link = Settings.liveEnabled ? LiveServer.link() : nil
        DispatchQueue.main.async { if self.liveLink != link { self.liveLink = link } }
    }

    private func liveLinkMessage() -> String {
        guard Settings.liveEnabled else {
            return "Vigie: live view is switched off in Settings."
        }
        guard let link = LiveServer.link() else {
            return "Vigie: live view needs Tailscale, and Tailscale is not connected on \(Settings.computerName)."
        }
        return "Vigie live view (open it with Tailscale switched on, on this phone):\n\(link)"
    }

    // MARK: - Arming

    private func armQ(delay: Int) {
        armed = true
        Settings.armed = true
        armingUntil = delay > 0 ? Date().addingTimeInterval(TimeInterval(delay)) : nil
        consecutive = 0
        suppressed = 0
        lastEvent = Date()
        lastAlert = .distantPast
        cameraErrorNotified = false
        lowBatteryWarned = false
        updateCamera()
        publish()
    }

    private func disarmQ() {
        armed = false
        Settings.armed = false
        armingUntil = nil
        consecutive = 0
        if recorder.isRecording { recorder.finish() }
        updateCamera()
        publish()
    }

    // MARK: - Camera lifecycle

    private func updateCamera() {
        let needed = armed || previewOpen || liveViewersQ > 0 || photoRequest != nil || videoRequest != nil
            || recorder.isRecording
        if needed, !cameraRunning, !cameraStarting {
            cameraStarting = true
            camera.start(deviceID: Settings.cameraID) { [weak self] error in
                guard let self else { return }
                self.cameraStarting = false
                if let error {
                    self.cameraFailed(error)
                    return
                }
                self.cameraRunning = true
                self.cameraError = nil
                self.cameraStartedAt = Date()
                self.lastFrameAt = Date()
                self.detector.reset()
                self.consecutive = 0
                if self.cameraErrorNotified {
                    self.cameraErrorNotified = false
                    if self.armed { self.messenger.send(text: "Vigie: the camera works again.") }
                }
                let name = self.camera.deviceName
                DispatchQueue.main.async { self.cameraName = name }
                self.publish()
                self.updateCamera()
            }
        } else if !needed, cameraRunning {
            camera.stop()
            cameraRunning = false
            DispatchQueue.main.async {
                self.preview = nil
                self.level = 0
            }
        }
        updateActivity()
    }

    /// Called on `queue`.
    private func cameraFailed(_ message: String) {
        camera.stop()
        cameraRunning = false
        cameraStarting = false
        cameraError = message
        if recorder.isRecording { recorder.finish() }
        if armed, !cameraErrorNotified {
            cameraErrorNotified = true
            messenger.send(text: "Vigie: camera problem: \(message). Retrying every 30 seconds.")
        }
        if photoRequest != nil {
            photoRequest = nil
            messenger.send(text: "Vigie: could not take a photo: \(message).")
        }
        if videoRequest != nil {
            videoRequest = nil
            messenger.send(text: "Vigie: could not record a video: \(message).")
        }
        publish()
    }

    /// Keeps the Mac awake (no idle sleep, no App Nap) while watching.
    private func updateActivity() {
        let wanted = armed || cameraRunning || Settings.keepAwake
        if wanted, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Vigie is watching for motion")
        } else if !wanted, let current = activity {
            ProcessInfo.processInfo.endActivity(current)
            activity = nil
        }
    }

    // MARK: - Frames

    private func handleFrame(_ buffer: CMSampleBuffer) {
        guard cameraRunning, let pb = CMSampleBufferGetImageBuffer(buffer) else { return }
        let now = Date()
        lastFrameAt = now
        frameIndex &+= 1
        if recorder.isRecording { recorder.append(buffer) }

        // Give auto exposure a moment before taking pictures or judging motion.
        let warm = now.timeIntervalSince(cameraStartedAt) > 2.5

        if warm, let caption = photoRequest {
            photoRequest = nil
            let url = Media.newURL(prefix: "photo", ext: "jpg", date: now)
            let text = caption.replacingOccurrences(of: "{time}", with: Fmt.time(now))
            if Media.saveJPEG(pb, to: url, context: ciContext) {
                messenger.send(text: text, files: [url])
            } else {
                messenger.send(text: "Vigie: could not save the photo.")
            }
            updateCamera()
        }
        if warm, let caption = videoRequest, !recorder.isRecording {
            videoRequest = nil
            startClip(with: buffer, caption: caption)
        }

        if liveViewersQ > 0, now.timeIntervalSince(lastLiveFrame) >= 0.15 {
            lastLiveFrame = now
            let scaled = CIImage(cvPixelBuffer: pb).transformed(by: CGAffineTransform(scaleX: 0.75, y: 0.75))
            let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
            if let space = CGColorSpace(name: CGColorSpace.sRGB),
               let jpeg = ciContext.jpegRepresentation(of: scaled, colorSpace: space, options: [quality: 0.55]) {
                live.broadcast(jpeg)
            }
        }

        // Motion analysis about 10 times a second is plenty.
        guard frameIndex % 3 == 0, let result = detector.analyze(pb, fastLearn: !warm) else { return }
        let percent = result.fraction * 100
        if previewOpen { publishPreview(pb, result, percent) }

        if let until = armingUntil, now >= until {
            armingUntil = nil
            publish()
        }
        guard armed, warm, armingUntil == nil else {
            consecutive = 0
            return
        }
        consecutive = percent >= Settings.threshold ? consecutive + 1 : 0
        // 3 analysed frames in a row (~0.3 s) and at least 10 s since the previous event.
        if consecutive >= 3, now.timeIntervalSince(lastEvent) >= 10 {
            consecutive = 0
            motionEvent(buffer, pb, now)
        }
    }

    private func publishPreview(_ pb: CVPixelBuffer, _ result: MotionResult, _ percent: Double) {
        let image = CIImage(cvPixelBuffer: pb).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        guard let cg = ciContext.createCGImage(image, from: image.extent) else { return }
        let frame = PreviewFrame(image: cg, mask: result.mask, cols: result.cols, rows: result.rows)
        DispatchQueue.main.async {
            self.preview = frame
            self.level = percent
        }
    }

    private func motionEvent(_ buffer: CMSampleBuffer, _ pb: CVPixelBuffer, _ now: Date) {
        lastEvent = now
        countEvent(now)
        let url = Media.newURL(prefix: "motion", ext: "jpg", date: now)
        let saved = Media.saveJPEG(pb, to: url, context: ciContext)

        guard now.timeIntervalSince(lastAlert) >= TimeInterval(Settings.cooldown) else {
            suppressed += 1
            return
        }
        lastAlert = now
        var text = "Vigie: motion detected at \(Fmt.time(now)) on \(Settings.computerName)."
        if suppressed > 0 {
            text += " \(suppressed) more event\(suppressed == 1 ? "" : "s") since the last alert."
        }
        suppressed = 0
        messenger.send(text: text, files: saved ? [url] : [])
        if Settings.sendVideo, !recorder.isRecording {
            startClip(with: buffer, caption: nil)
        }
    }

    private func startClip(with buffer: CMSampleBuffer, caption: String?) {
        let url = Media.newURL(prefix: "clip", ext: "mp4")
        recorder.start(url: url, with: buffer, seconds: Double(Settings.clipSeconds)) { [weak self] file in
            guard let self else { return }
            self.queue.async {
                if let file {
                    self.messenger.send(text: caption, files: [file])
                } else {
                    self.messenger.send(text: "Vigie: the video clip could not be recorded.")
                }
                self.updateCamera()
            }
        }
    }

    private func countEvent(_ now: Date) {
        let today = Fmt.day(now)
        if dayKey != today {
            dayKey = today
            dayCount = 0
        }
        dayCount += 1
        lastMotionQ = now
        let count = dayCount
        DispatchQueue.main.async {
            self.lastMotion = now
            self.eventsToday = count
        }
    }

    // MARK: - Remote commands

    private func handleCommand(_ command: String) {
        queue.async {
            switch command {
            case "status":
                self.messenger.send(text: self.statusText(title: "status"))
            case "photo":
                self.photoRequest = "Vigie: photo at {time}."
                self.updateCamera()
            case "video":
                self.videoRequest = "Vigie: \(Settings.clipSeconds)-second clip."
                self.updateCamera()
            case "arm":
                if self.armed {
                    self.messenger.send(text: "Vigie: already watching.")
                } else {
                    self.armQ(delay: 0)
                    self.messenger.send(text: "Vigie: armed. Watching now.")
                }
            case "live":
                self.messenger.send(text: self.liveLinkMessage())
            case "disarm":
                self.disarmQ()
                self.messenger.send(text: "Vigie: disarmed. The camera is off. Send \"arm\" to watch again.")
            default:
                self.messenger.send(text: """
                    Vigie commands (send one word):
                    status: is it watching, events today, power, disk
                    photo: take a photo now
                    video: record a \(Settings.clipSeconds)-second clip now
                    live: link to watch the camera live (needs Tailscale)
                    arm / disarm: start or stop watching
                    """)
            }
        }
    }

    /// Buttons on the live page: no iMessage reply, the page shows the new state itself.
    private func handleWebAction(_ action: String) {
        queue.async {
            switch action {
            case "arm": if !self.armed { self.armQ(delay: 0) }
            case "disarm": self.disarmQ()
            case "photo":
                self.photoRequest = "Vigie: photo at {time}."
                self.updateCamera()
            default: break
            }
        }
    }

    private func statusJSONQ() -> Data {
        let now = Date()
        let count = dayKey == Fmt.day(now) ? dayCount : 0
        let state: String
        if !armed {
            state = "Not watching"
        } else if armingUntil != nil {
            state = "Arming"
        } else {
            state = cameraRunning ? "Watching" : "Camera problem"
        }
        var lines: [String] = []
        lines.append(count == 0 ? "No motion today."
            : "\(count) motion event\(count == 1 ? "" : "s") today, last at \(lastMotionQ.map { Fmt.shortTime($0) } ?? "?").")
        lines.append(PowerState.current().description)
        lines.append(String(format: "Free disk: %.1f GB.", Media.freeDiskGB()))
        let object: [String: Any] = [
            "state": state,
            "armed": armed,
            "arming": armingUntil != nil,
            "summary": lines.joined(separator: "\n"),
        ]
        return (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
    }

    private func statusText(title: String) -> String {
        let now = Date()
        let count = dayKey == Fmt.day(now) ? dayCount : 0
        let state: String
        if !armed {
            state = "not watching"
        } else if let until = armingUntil {
            state = "arming, watching starts at \(Fmt.shortTime(until))"
        } else if cameraRunning {
            state = "watching"
        } else {
            state = "armed, but the camera has a problem: \(cameraError ?? "unknown")"
        }
        var lines = ["Vigie \(title) for \(Settings.computerName): \(state)."]
        if count == 0 {
            lines.append("No motion today.")
        } else {
            lines.append("\(count) motion event\(count == 1 ? "" : "s") today, last at \(lastMotionQ.map { Fmt.shortTime($0) } ?? "?").")
        }
        lines.append(PowerState.current().description)
        lines.append(String(format: "Free disk: %.1f GB.", Media.freeDiskGB()))
        lines.append("Running since \(Fmt.dateTime(launchedAt)).")
        return lines.joined(separator: "\n")
    }

    // MARK: - Every 30 seconds

    private func tick() {
        let now = Date()
        if cameraRunning, now.timeIntervalSince(lastFrameAt) > 30 {
            cameraFailed("the camera stopped sending images")
        }
        if armed, !cameraRunning, !cameraStarting {
            updateCamera()
        }
        checkPower()
        checkDailyStatus(now)
        refreshLink()
        updateActivity()
        if let url = Settings.heartbeatURL, now.timeIntervalSince(lastHeartbeat) >= 300 {
            lastHeartbeat = now
            URLSession.shared.dataTask(with: url) { _, _, _ in }.resume()
        }
        if now.timeIntervalSince(lastCleanup) > 600 {
            lastCleanup = now
            Media.enforceLimit(megabytes: Settings.storageLimitMB)
        }
    }

    private func checkPower() {
        let power = PowerState.current()
        guard power.hasBattery else { return }
        defer { lastOnAC = power.onAC }
        guard armed, Settings.powerAlerts else { return }
        if lastOnAC == true, !power.onAC {
            lowBatteryWarned = false
            messenger.send(text: "Vigie: power cut. \(Settings.computerName) is running on battery (\(power.percent.map { "\($0)%" } ?? "?")).")
        } else if lastOnAC == false, power.onAC {
            messenger.send(text: "Vigie: power is back.")
        }
        if !power.onAC, let pct = power.percent, pct <= 15, !lowBatteryWarned {
            lowBatteryWarned = true
            messenger.send(text: "Vigie: battery at \(pct)%. The Mac will shut down soon.")
        }
    }

    private func checkDailyStatus(_ now: Date) {
        guard armed, Settings.dailyStatus else { return }
        let today = Fmt.day(now)
        guard Calendar.current.component(.hour, from: now) == Settings.dailyStatusHour,
              Settings.lastDailyStatus != today
        else { return }
        Settings.lastDailyStatus = today
        messenger.send(text: statusText(title: "daily check"))
    }

    // MARK: - UI state

    private func publish() {
        let phase: Phase
        if let error = cameraError, armed || previewOpen {
            phase = .problem(error)
        } else if !armed {
            phase = .disarmed
        } else if let until = armingUntil {
            phase = .arming(until)
        } else {
            phase = .armed
        }
        let isArmed = armed
        let problem = cameraError
        DispatchQueue.main.async {
            self.phase = phase
            self.isArmed = isArmed
            self.cameraProblem = problem
        }
    }
}
