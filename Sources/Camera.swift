import AVFoundation

/// Wraps one AVCaptureSession. Every callback (frames, start result, failures) runs on `queue`.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    let queue: DispatchQueue
    var onFrame: ((CMSampleBuffer) -> Void)?
    var onFailure: ((String) -> Void)?
    private(set) var deviceName = ""

    private let output = AVCaptureVideoDataOutput()
    private var input: AVCaptureDeviceInput?
    private var outputAdded = false

    init(queue: DispatchQueue) {
        self.queue = queue
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(runtimeError(_:)), name: .AVCaptureSessionRuntimeError, object: session)
        nc.addObserver(self, selector: #selector(deviceDisconnected(_:)), name: .AVCaptureDeviceWasDisconnected, object: nil)
    }

    static func availableDevices() -> [AVCaptureDevice] {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) {
            types += [.external, .continuityCamera]
        } else {
            types.append(.externalUnknown)
        }
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
    }

    /// The chosen camera, else the built-in one, else whatever is plugged in.
    static func preferredDevice(id: String) -> AVCaptureDevice? {
        let all = availableDevices()
        if !id.isEmpty, let chosen = all.first(where: { $0.uniqueID == id }) { return chosen }
        return all.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? all.first
    }

    /// Starts capturing. `completion` gets nil on success, else a readable error.
    func start(deviceID: String, completion: @escaping (String?) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            queue.async { completion(self.startOnQueue(deviceID)) }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                self.queue.async {
                    completion(granted ? self.startOnQueue(deviceID) : "camera access was refused")
                }
            }
        default:
            queue.async {
                completion("camera access is off. Allow Vigie in System Settings > Privacy & Security > Camera")
            }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func startOnQueue(_ deviceID: String) -> String? {
        guard let device = Camera.preferredDevice(id: deviceID) else { return "no camera found" }
        session.beginConfiguration()
        if let input {
            session.removeInput(input)
            self.input = nil
        }
        do {
            let newInput = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(newInput) else {
                session.commitConfiguration()
                return "cannot use the camera \(device.localizedName)"
            }
            session.addInput(newInput)
            input = newInput
        } catch {
            session.commitConfiguration()
            return "cannot open the camera: \(error.localizedDescription)"
        }
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        if !outputAdded {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) {
                session.addOutput(output)
                outputAdded = true
            }
        }
        session.commitConfiguration()
        deviceName = device.localizedName
        if !session.isRunning { session.startRunning() }
        return session.isRunning ? nil : "the camera did not start"
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        onFrame?(sampleBuffer)
    }

    @objc private func runtimeError(_ note: Notification) {
        let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
        queue.async { self.onFailure?("camera error: \(error?.localizedDescription ?? "unknown")") }
    }

    @objc private func deviceDisconnected(_ note: Notification) {
        guard let device = note.object as? AVCaptureDevice, device.uniqueID == input?.device.uniqueID else { return }
        queue.async { self.onFailure?("the camera \(device.localizedName) was disconnected") }
    }
}
