// Self-test with synthetic frames: no camera, no Messages, no permissions needed.
// Run: ./tests/run.sh
import AVFoundation
import AppKit
import Network
import CoreImage
import CoreVideo

var failures = 0
func check(_ ok: Bool, _ message: String) {
    print((ok ? "PASS  " : "FAIL  ") + message)
    if !ok { failures += 1 }
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())

func makeFrame(width: Int = 1280, height: Int = 720, luma: (Int, Int) -> Int) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs, &buffer)
    let pb = buffer!
    CVPixelBufferLockBaseAddress(pb, [])
    let y = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
    let yRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
    for r in 0..<height {
        for c in 0..<width { y[r * yRow + c] = UInt8(max(16, min(235, luma(c, r)))) }
    }
    let uv = CVPixelBufferGetBaseAddressOfPlane(pb, 1)!
    let uvRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
    memset(uv, 128, uvRow * height / 2)
    CVPixelBufferUnlockBaseAddress(pb, [])
    return pb
}

/// A room: checkerboard texture plus sensor noise, optional brightness shift and a "person".
func scene(shift: Int = 0, person: (x: Int, y: Int)? = nil) -> CVPixelBuffer {
    makeFrame { c, r in
        var v = 70 + ((c / 80 + r / 80) % 2) * 70 + shift + Int.random(in: -6...6)
        if let p = person, c >= p.x, c < p.x + 180, r >= p.y, r < p.y + 420 { v = 215 + Int.random(in: -6...6) }
        return v
    }
}

// MARK: Motion detector
let detector = MotionDetector()
for _ in 0..<15 { _ = detector.analyze(scene(), fastLearn: true) }
var still = 0.0
for _ in 0..<20 { still = max(still, detector.analyze(scene(), fastLearn: false)!.fraction * 100) }
check(still < 0.2, String(format: "still room with sensor noise stays quiet (max %.2f %%)", still))

var lightShift = 0.0
for _ in 0..<5 { lightShift = max(lightShift, detector.analyze(scene(shift: 30), fastLearn: false)!.fraction * 100) }
check(lightShift < 0.5, String(format: "global light change is ignored (max %.2f %%)", lightShift))

let fresh = MotionDetector()
for _ in 0..<15 { _ = fresh.analyze(scene(), fastLearn: true) }
var walking: [Double] = []
for step in 0..<5 { walking.append(fresh.analyze(scene(person: (300 + step * 40, 200)), fastLearn: false)!.fraction * 100) }
check(walking.allSatisfy { $0 > 3 }, "a person walking in is detected (\(walking.map { String(format: "%.1f", $0) }.joined(separator: ", ")) %)")

// MARK: Snapshot
let jpg = out.appendingPathComponent("test-snapshot.jpg")
let saved = Media.saveJPEG(scene(person: (500, 150)), to: jpg, context: CIContext())
let image = NSImage(contentsOf: jpg)
check(saved && image?.representations.first?.pixelsWide == 1280, "JPEG snapshot saved at 1280x720 (\((try? Data(contentsOf: jpg).count) ?? 0) bytes)")

// MARK: Clip recorder
func sampleBuffer(_ pb: CVPixelBuffer, frame: Int) -> CMSampleBuffer {
    var format: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &format)
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
                                    presentationTimeStamp: CMTime(value: CMTimeValue(frame), timescale: 30),
                                    decodeTimeStamp: .invalid)
    var sb: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: format!,
                                             sampleTiming: &timing, sampleBufferOut: &sb)
    return sb!
}
let clipURL = out.appendingPathComponent("test-clip.mp4")
let recorder = ClipRecorder()
let done = DispatchSemaphore(value: 0)
var written: URL?
let frames = (0..<8).map { scene(person: (200 + $0 * 60, 150)) }
recorder.start(url: clipURL, with: sampleBuffer(frames[0], frame: 0), seconds: 3) { url in
    written = url
    done.signal()
}
var f = 1
while recorder.isRecording && f < 200 {
    recorder.append(sampleBuffer(frames[f % frames.count], frame: f))
    f += 1
    usleep(2000)
}
_ = done.wait(timeout: .now() + 20)
let duration = written.map { CMTimeGetSeconds(AVURLAsset(url: $0).duration) } ?? 0
check(written != nil && abs(duration - 3) < 0.2, String(format: "3-second clip written (%.2f s, %d KB)", duration,
      ((try? Data(contentsOf: clipURL).count) ?? 0) / 1024))

// MARK: Commands
check(CommandListener.command(in: "Photo") == "photo", "\"Photo\" -> photo")
check(CommandListener.command(in: " /status ") == "status", "\" /status \" -> status")
check(CommandListener.command(in: "Disarm.") == "disarm", "\"Disarm.\" -> disarm")
check(CommandListener.command(in: "?") == "help", "\"?\" -> help")
check(CommandListener.command(in: "photo please") == nil, "\"photo please\" is not a command")
check(CommandListener.command(in: "Vigie: motion detected at 10:00:00.") == nil, "Vigie's own alerts are not commands")
check(CommandListener.sameContact("+33612345678", "06 12 34 56 78"), "+33612345678 matches 06 12 34 56 78")
check(CommandListener.sameContact("Me@iCloud.com", "me@icloud.com"), "emails match without case")
check(!CommandListener.sameContact("+33612345678", "+33698765432"), "different numbers do not match")
check(!CommandListener.sameContact("", "+33612345678"), "empty handle does not match")

// attributedBody: Messages stores text as an NSArchiver typedstream of an NSAttributedString.
for text in ["photo", "status", String(repeating: "long message ", count: 20)] {
    let archived = NSArchiver.archivedData(withRootObject: NSAttributedString(string: text))
    check(CommandListener.decodeAttributedBody(archived) == text, "attributedBody decoded (\(text.count) chars)")
}


// MARK: Ignored zones
let zoned = MotionDetector()
for _ in 0..<15 { _ = zoned.analyze(scene(), fastLearn: true) }
// Ignore the right half of the image, then walk a person there: no motion.
var zoneMask = [Bool](repeating: false, count: 64 * 36)
for r in 0..<36 { for c in 32..<64 { zoneMask[r * 64 + c] = true } }
zoned.zones = Zones(cols: 64, rows: 36, mask: zoneMask)
var inZone = 0.0
for step in 0..<4 { inZone = max(inZone, zoned.analyze(scene(person: (800 + step * 30, 200)), fastLearn: false)!.fraction * 100) }
check(inZone < 0.2, String(format: "movement inside an ignored area is ignored (max %.2f %%)", inZone))
let outZone = zoned.analyze(scene(person: (200, 200)), fastLearn: false)!.fraction * 100
check(outZone > 3, String(format: "movement outside the ignored area still counts (%.1f %%)", outZone))

// MARK: Live server
UserDefaults.standard.register(defaults: [Keys.liveToken: "testtoken1234567890abcdefgh"])
let token = Settings.liveToken
check(token == "testtoken1234567890abcdefgh", "live token read from settings")
check(LiveServer.isAllowedIPv4([100, 101, 1, 2]), "Tailscale address 100.101.1.2 allowed")
check(LiveServer.isAllowedIPv4([127, 0, 0, 1]), "this Mac (127.0.0.1) allowed")
check(!LiveServer.isAllowedIPv4([192, 168, 1, 5]), "home Wi-Fi address 192.168.1.5 refused")
check(!LiveServer.isAllowedIPv4([100, 128, 0, 1]), "100.128.0.1 (outside Tailscale range) refused")
check(LiveServer.isAllowed(.hostPort(host: .ipv6(IPv6Address("fd7a:115c:a1e0::1")!), port: 1)), "Tailscale IPv6 allowed")
check(!LiveServer.isAllowed(.hostPort(host: .ipv6(IPv6Address("fe80::1")!), port: 1)), "other IPv6 refused")

let server = LiveServer()
var actions: [String] = []
var viewers: [Int] = []
let serverReady = DispatchSemaphore(value: 0)
server.onStateChanged = { error in if error == nil { serverReady.signal() } }
server.onAction = { actions.append($0) }
server.onViewersChanged = { viewers.append($0) }
server.statusJSON = { Data(#"{"state":"Watching","armed":true}"#.utf8) }
server.start()
check(serverReady.wait(timeout: .now() + 5) == .success, "live server listening on port \(LiveServer.port)")

func curl(_ path: String, seconds: Int = 3) -> (code: String, body: Data) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    let bodyFile = out.appendingPathComponent("curl-body")
    try? FileManager.default.removeItem(at: bodyFile)
    p.arguments = ["-s", "-o", bodyFile.path, "-w", "%{http_code}", "--max-time", "\(seconds)", "http://127.0.0.1:\(LiveServer.port)\(path)"]
    let pipe = Pipe()
    p.standardOutput = pipe
    try? p.run()
    p.waitUntilExit()
    let code = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return (code, (try? Data(contentsOf: bodyFile)) ?? Data())
}

check(curl("/?k=wrong").code == "403", "wrong token refused (403)")
check(curl("/stream").code == "403", "no token refused (403)")
let pageResult = curl("/?k=\(token)")
check(pageResult.code == "200" && String(decoding: pageResult.body, as: UTF8.self).contains("Vigie live"), "live page served")
check(String(decoding: curl("/status?k=\(token)").body, as: UTF8.self).contains("Watching"), "status JSON served")
_ = curl("/action?do=arm&k=\(token)")
_ = curl("/action?do=format-disk&k=\(token)")
Thread.sleep(forTimeInterval: 0.2)
check(actions == ["arm"], "page button reaches the app, unknown actions refused (\(actions))")

// Stream: feed frames while curl reads for 2 seconds.
let jpegData = try! Data(contentsOf: jpg)
let feeder = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "feeder"))
feeder.schedule(deadline: .now(), repeating: 0.1)
feeder.setEventHandler { server.broadcast(jpegData) }
feeder.resume()
let streamResult = curl("/stream?k=\(token)", seconds: 2)
feeder.cancel()
let body = streamResult.body
let frameCount = body.count / max(1, jpegData.count)
let hasJPEG = body.range(of: Data([0xFF, 0xD8, 0xFF])) != nil
check(String(decoding: body.prefix(200), as: UTF8.self).contains("--vigieframe") && hasJPEG && frameCount >= 5,
      "MJPEG stream sends JPEG frames (\(frameCount) frames in 2 s)")
Thread.sleep(forTimeInterval: 0.5)
check(viewers.first == 1 && viewers.last == 0, "viewer count goes up then back to 0 when the viewer leaves (\(viewers))")
server.stop()

print(PowerState.current().description)
print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check(s) failed.")
exit(failures == 0 ? 0 : 1)
