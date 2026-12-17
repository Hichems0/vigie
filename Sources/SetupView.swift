import AppKit
import SwiftUI

/// First-run assistant: phone number + test, optional remote commands, start watching.
struct SetupView: View {
    @ObservedObject var monitor: Monitor
    var onShowCamera: () -> Void
    var onRestart: () -> Void
    var onDone: () -> Void

    @AppStorage(Keys.recipient) private var recipient = ""
    @AppStorage(Keys.armDelay) private var armDelay = 60
    @AppStorage(Keys.setupTestOK) private var testOK = false
    @State private var testSentAt: Date?
    @State private var accessRequested = false

    private var hasRecipient: Bool { !recipient.trimmingCharacters(in: .whitespaces).isEmpty }

    private var waitingForTest: Bool {
        guard let sent = testSentAt else { return false }
        guard let result = monitor.lastSendResultAt else { return true }
        return result < sent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Set up Vigie").font(.title2.weight(.semibold))
                Text("Four short steps. Steps 2 and 3 are optional.").foregroundStyle(.secondary)
            }

            stepOne
            Divider()
            stepTwo
            Divider()
            stepLive
            Divider()
            stepThree
        }
        .padding(24)
        .frame(width: 540)
        .onChange(of: monitor.lastSendResultAt) { _ in
            guard let sent = testSentAt, let at = monitor.lastSendResultAt, at >= sent else { return }
            testOK = monitor.lastSendError == nil
        }
    }

    // MARK: Step 1

    private var stepOne: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(1, "Where should alerts go?", done: testOK)
            HStack {
                TextField("Your iPhone number", text: $recipient, prompt: Text("Your iPhone number, e.g. +33 6 12 34 56 78"))
                    .textFieldStyle(.roundedBorder)
                    .onChange(of: recipient) { _ in testOK = false }
                Button("Send Test") {
                    testSentAt = Date()
                    monitor.settingsChanged()
                    monitor.sendTest()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!hasRecipient || waitingForTest)
            }
            if waitingForTest {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Sending… If macOS asks to use the camera or to control Messages, click Allow / OK.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else if let error = monitor.lastSendError, testSentAt != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Button("Open Privacy Settings") { openSettings("Privacy_Automation") }
                }
                .font(.callout)
            } else if testOK {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Sent. Your iPhone should buzz with a text and a photo.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Arrived without a sound? On the iPhone, open that conversation, tap the name at the top and turn off Hide Alerts.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .font(.callout)
            } else {
                Text("Your own number works. macOS will ask to use the camera and to control Messages: click Allow / OK.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let problem = monitor.cameraProblem {
                HStack {
                    Label("Camera: \(problem)", systemImage: "video.slash.fill").foregroundStyle(.orange)
                    Spacer()
                    Button("Open Camera Settings") { openSettings("Privacy_Camera") }
                }
                .font(.callout)
            }
        }
    }

    // MARK: Step 2

    private var stepTwo: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(2, "Commands from your phone", done: monitor.commandAccess == .ok, optional: true)
            Text("Lets you text photo, video, status, arm or disarm to this Mac from anywhere.")
                .font(.callout).foregroundStyle(.secondary)
            if monitor.commandAccess == .ok {
                Label("Done. Vigie reads the commands you send.", systemImage: "checkmark.circle.fill")
                    .font(.callout).foregroundStyle(.green)
            } else {
                HStack {
                    Button("Allow…") {
                        accessRequested = true
                        openSettings("Privacy_AllFiles")
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .disabled(!hasRecipient)
                    if accessRequested {
                        Button("Restart Vigie") { onRestart() }
                    }
                }
                if accessRequested {
                    Text("Drag Vigie from the Finder window into the Full Disk Access list and switch it on. If this step is not ticked a few seconds later, click Restart Vigie.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Step 3 (live video)

    private var stepLive: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(3, "Live video on your phone", done: monitor.liveLink != nil, optional: true)
            if monitor.liveLink != nil {
                Text("Tailscale is connected. Text live to this Mac at any time to get the link, or send it now.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button("Send the Live Link to My Phone") { monitor.sendLiveLink() }
                        .disabled(!hasRecipient)
                }
            } else {
                Text("Uses Tailscale, a free private network between your devices. Click the Tailscale icon in the menu bar at the top of the screen and sign in. On your iPhone, install Tailscale from the App Store and sign in with the same account.")
                    .font(.callout).foregroundStyle(.secondary)
                Button(FileManager.default.fileExists(atPath: "/Applications/Tailscale.app") ? "Open Tailscale" : "Get Tailscale") {
                    if FileManager.default.fileExists(atPath: "/Applications/Tailscale.app") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Tailscale.app"))
                    } else if let url = URL(string: "https://tailscale.com/download/mac") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    // MARK: Step 4

    private var stepThree: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(4, "Place the Mac and start", done: false)
            VStack(alignment: .leading, spacing: 6) {
                Label("Plugged in", systemImage: "powerplug")
                Label("Lid open (the screen can be dark)", systemImage: "laptopcomputer")
                Label("Camera pointing at the room", systemImage: "camera.viewfinder")
            }
            .font(.callout)
            HStack {
                Button("Check the Camera View") { onShowCamera() }
                Spacer()
                Button {
                    UserDefaults.standard.set(true, forKey: Keys.setupDone)
                    monitor.arm(delay: armDelay)
                    onDone()
                } label: {
                    Text(armDelay > 0 ? "Start Watching in \(delayText)" : "Start Watching").frame(minWidth: 190)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!hasRecipient)
            }
            Text("You get \(delayText) to leave the room. To stop: text disarm, or use the camera icon in the menu bar.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Helpers

    private var delayText: String {
        armDelay >= 60 && armDelay % 60 == 0 ? "\(armDelay / 60) min" : "\(armDelay) s"
    }

    private func header(_ number: Int, _ title: String, done: Bool, optional: Bool = false) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(done ? Color.green : Color.accentColor).frame(width: 24, height: 24)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
            }
            Text(title).font(.headline)
            if optional {
                Text("Optional")
                    .font(.caption)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
            }
        }
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
