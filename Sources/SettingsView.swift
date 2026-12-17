import AVFoundation
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var monitor: Monitor

    @AppStorage(Keys.recipient) private var recipient = ""
    @AppStorage(Keys.cameraID) private var cameraID = ""
    @AppStorage(Keys.threshold) private var threshold = 1.0
    @AppStorage(Keys.armDelay) private var armDelay = 60
    @AppStorage(Keys.clipSeconds) private var clipSeconds = 10
    @AppStorage(Keys.sendVideo) private var sendVideo = true
    @AppStorage(Keys.cooldown) private var cooldown = 120
    @AppStorage(Keys.dailyStatus) private var dailyStatus = true
    @AppStorage(Keys.dailyStatusHour) private var dailyStatusHour = 20
    @AppStorage(Keys.powerAlerts) private var powerAlerts = true
    @AppStorage(Keys.remoteCommands) private var remoteCommands = true
    @AppStorage(Keys.resumeAfterRestart) private var resumeAfterRestart = true
    @AppStorage(Keys.storageLimitMB) private var storageLimit = 2000
    @AppStorage(Keys.liveEnabled) private var liveEnabled = true
    @AppStorage(Keys.keepAwake) private var keepAwake = true
    @AppStorage(Keys.heartbeatURL) private var heartbeatURL = ""

    @State private var cameras: [(id: String, name: String)] = []
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                TextField("Send alerts to", text: $recipient, prompt: Text("+33 6 12 34 56 78 or name@icloud.com"))
                    .onSubmit { monitor.settingsChanged() }
                Text("Your own iPhone number works: this Mac sends the alerts from your Apple account to your phone.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Send Test Message") {
                        monitor.settingsChanged()
                        monitor.sendTest()
                    }
                    .disabled(recipient.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                    if let error = monitor.lastSendError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red).lineLimit(3)
                    } else if let ok = monitor.lastSendOK {
                        Label("Sent at \(Fmt.shortTime(ok))", systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(.green)
                    }
                }
                Toggle("Send a video clip after each alert", isOn: $sendVideo)
                Picker("Clip length", selection: $clipSeconds) {
                    ForEach([5, 10, 15, 20, 30], id: \.self) { Text("\($0) seconds").tag($0) }
                }
                .disabled(!sendVideo)
                Picker("At most one alert every", selection: $cooldown) {
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("2 minutes").tag(120)
                    Text("5 minutes").tag(300)
                    Text("10 minutes").tag(600)
                    Text("30 minutes").tag(1800)
                }
                Toggle("Daily status message while armed", isOn: $dailyStatus)
                Picker("Daily status at", selection: $dailyStatusHour) {
                    ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                }
                .disabled(!dailyStatus)
                Toggle("Alert on power cut and low battery", isOn: $powerAlerts)
            } header: {
                Text("Alerts by iMessage")
            }

            Section {
                Picker("Camera", selection: $cameraID) {
                    Text("Automatic (built-in camera)").tag("")
                    ForEach(cameras, id: \.id) { Text($0.name).tag($0.id) }
                }
                .onChange(of: cameraID) { _ in monitor.restartCamera() }
                VStack(alignment: .leading, spacing: 4) {
                    Slider(value: $threshold, in: 0.2...10, step: 0.1) {
                        Text("Motion threshold")
                    }
                    Text("Alert when \(threshold, specifier: "%.1f") % of the image changes. Lower is more sensitive. Use Show Camera in the menu to tune it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Picker("Start watching after arming", selection: $armDelay) {
                    Text("Immediately").tag(0)
                    Text("30 seconds").tag(30)
                    Text("1 minute").tag(60)
                    Text("2 minutes").tag(120)
                    Text("5 minutes").tag(300)
                }
            } header: {
                Text("Detection")
            }

            Section {
                Toggle("Accept commands sent by iMessage", isOn: $remoteCommands)
                    .onChange(of: remoteCommands) { _ in monitor.settingsChanged() }
                Text("From your phone, send one word in the conversation where the alerts arrive: status, photo, video, arm, disarm or help.")
                    .font(.caption).foregroundStyle(.secondary)
                accessRow
            } header: {
                Text("Remote commands")
            }

            Section {
                Toggle("Live video in your phone's browser", isOn: $liveEnabled)
                    .onChange(of: liveEnabled) { _ in monitor.settingsChanged() }
                if liveEnabled {
                    LiveLinkRow(monitor: monitor)
                }
                Toggle("Keep this Mac awake (needed to reach it remotely)", isOn: $keepAwake)
                    .onChange(of: keepAwake) { _ in monitor.settingsChanged() }
                TextField("Offline alert address", text: $heartbeatURL, prompt: Text("Optional, e.g. https://hc-ping.com/…"))
                Text("Vigie calls this address every 5 minutes. A free service such as healthchecks.io then warns you if the calls stop (Mac off or no internet).")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Live view and remote access")
            }

            Section {
                Toggle("Open Vigie at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { enabled in setLaunchAtLogin(enabled) }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Toggle("Resume watching after a restart", isOn: $resumeAfterRestart)
                Picker("Keep recordings up to", selection: $storageLimit) {
                    Text("500 MB").tag(500)
                    Text("1 GB").tag(1000)
                    Text("2 GB").tag(2000)
                    Text("5 GB").tag(5000)
                    Text("10 GB").tag(10000)
                }
                HStack {
                    Text("Recordings are in Pictures > Vigie")
                    Spacer()
                    Button("Open Folder") {
                        try? FileManager.default.createDirectory(at: Media.folder, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(Media.folder)
                    }
                }
            } header: {
                Text("This Mac")
            }
        }
        .formStyle(.grouped)
        .frame(width: 540)
        .frame(minHeight: 560)
        .onAppear {
            cameras = Camera.availableDevices().map { ($0.uniqueID, $0.localizedName) }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            monitor.settingsChanged()
        }
    }

    @ViewBuilder private var accessRow: some View {
        switch monitor.commandAccess {
        case .ok:
            Label("Reading Messages: OK", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .needsFullDiskAccess:
            VStack(alignment: .leading, spacing: 6) {
                Label("Vigie needs Full Disk Access to read the commands you send.", systemImage: "lock.fill")
                    .foregroundStyle(.orange)
                Text("Open the settings, click +, choose Vigie in Applications, then quit and reopen Vigie.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Open Full Disk Access Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        case .noRecipient:
            Text("Set who receives the alerts first.").font(.caption).foregroundStyle(.secondary)
        case .disabled:
            EmptyView()
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        let actual = SMAppService.mainApp.status == .enabled
        if actual != enabled { launchAtLogin = actual }
    }
}

/// Live link status: the link with Copy / Send buttons, or how to get Tailscale running.
struct LiveLinkRow: View {
    @ObservedObject var monitor: Monitor
    @State private var copied = false

    private var tailscaleInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Applications/Tailscale.app")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let link = monitor.liveLink {
                Label("Tailscale connected. Viewers now: \(monitor.liveViewers)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(link)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack {
                    Button("Send Link to My Phone") { monitor.sendLiveLink() }
                    Button(copied ? "Copied" : "Copy Link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link, forType: .string)
                        copied = true
                    }
                    Button("Open") {
                        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
                    }
                }
            } else {
                Label("Tailscale is not connected on this Mac.", systemImage: "network")
                    .foregroundStyle(.orange)
                Text(tailscaleInstalled
                     ? "Click the Tailscale icon in the menu bar and sign in. Do the same on your iPhone with the Tailscale app, same account."
                     : "Tailscale makes this Mac reachable from your phone, privately. Install it, sign in, and do the same on your iPhone.")
                    .font(.caption).foregroundStyle(.secondary)
                if tailscaleInstalled {
                    Button("Open Tailscale") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/Tailscale.app"))
                    }
                } else {
                    Button("Get Tailscale") {
                        if let url = URL(string: "https://tailscale.com/download/mac") { NSWorkspace.shared.open(url) }
                    }
                }
            }
            if let error = monitor.liveError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
