import AVFoundation

/// Writes the camera frames it is given into a short H.264 .mp4 file.
/// Used only from the monitor queue; the completion runs on an AVFoundation thread.
final class ClipRecorder {
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var startTime = CMTime.zero
    private var seconds = 10.0
    private var url: URL?
    private var completion: ((URL?) -> Void)?

    var isRecording: Bool { writer != nil }

    func start(url: URL, with first: CMSampleBuffer, seconds: Double, completion: @escaping (URL?) -> Void) {
        guard writer == nil, let pb = CMSampleBufferGetImageBuffer(first) else {
            completion(nil)
            return
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: CVPixelBufferGetWidth(pb),
            AVVideoHeightKey: CVPixelBufferGetHeight(pb),
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 2_500_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        do {
            try? FileManager.default.removeItem(at: url)
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                completion(nil)
                return
            }
            writer.add(input)
            guard writer.startWriting() else {
                completion(nil)
                return
            }
            startTime = CMSampleBufferGetPresentationTimeStamp(first)
            writer.startSession(atSourceTime: startTime)
            self.writer = writer
            self.input = input
            self.seconds = seconds
            self.url = url
            self.completion = completion
            append(first)
        } catch {
            completion(nil)
        }
    }

    func append(_ buffer: CMSampleBuffer) {
        guard let writer, let input else { return }
        let elapsed = CMTimeGetSeconds(CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(buffer), startTime))
        if elapsed >= seconds || writer.status == .failed {
            finish()
            return
        }
        if writer.status == .writing, input.isReadyForMoreMediaData {
            input.append(buffer)
        }
    }

    func finish() {
        guard let writer, let input else { return }
        let completion = self.completion
        let url = self.url
        self.writer = nil
        self.input = nil
        self.completion = nil
        if writer.status == .writing {
            input.markAsFinished()
            writer.finishWriting {
                completion?(writer.status == .completed ? url : nil)
            }
        } else {
            writer.cancelWriting()
            completion?(nil)
        }
    }
}
