import AVFoundation
import UIKit

nonisolated enum CameraState: Equatable, Sendable {
    case idle
    case running
    case denied
    case unavailable
}

/// Real AVFoundation pipeline (also finds the cloud simulator's injected `.external` camera).
@Observable
final class CameraService: NSObject {
    var state: CameraState = .idle
    /// Displayed zoom (1× = the main wide lens, like the Camera app).
    var zoom: CGFloat = 1
    var position: AVCaptureDevice.Position = .back

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    /// 連続スキャン: the frames watched for a page in 文字 mode (`PageTracker`), added the first time they are watched.
    private let frames = AVCaptureVideoDataOutput()
    private var framesAdded = false
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var isConfigured = false
    private let queue = DispatchQueue(label: "catchwords.camera")
    private var photoContinuation: CheckedContinuation<UIImage?, Never>?
    /// The lens the camera opens on (the selfie camera opens on the front one).
    private let preferred: AVCaptureDevice.Position
    /// Keeps the preview, and the photo, the right way up when the screen turns (iPhone Duo open and held sideways,
    /// owner 2026-10-29). A photo takes the preview's angle, so it is what the screen showed: on an iPhone, upright only,
    /// that is the portrait angle it always had.
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationWatch: NSKeyValueObservation?

    init(preferred: AVCaptureDevice.Position = .back) {
        self.preferred = preferred
        super.init()
    }

    func start() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            let ok = await AVCaptureDevice.requestAccess(for: .video)
            if !ok { state = .denied; return }
        default:
            state = .denied
            return
        }
        if !isConfigured {
            guard configure() else { state = .unavailable; return }
        }
        let session = self.session
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async {
                if !session.isRunning { session.startRunning() }
                cont.resume()
            }
        }
        state = .running
    }

    func stop() {
        let session = self.session
        queue.async { if session.isRunning { session.stopRunning() } }
        if state == .running { state = .idle }
    }

    private static func find(_ pos: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = pos == .front
            ? [.builtInTrueDepthCamera, .builtInWideAngleCamera, .external]
            : [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera, .external]
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
        return devices.first { $0.position == pos } ?? (pos == .back ? devices.first : nil)
    }

    private func configure() -> Bool {
        guard let camera = Self.find(preferred) ?? Self.find(preferred == .front ? .back : .front),
              let newInput = try? AVCaptureDeviceInput(device: camera) else { return false }
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(newInput), session.canAddOutput(output) else {
            session.commitConfiguration()
            return false
        }
        session.addInput(newInput)
        session.addOutput(output)
        output.maxPhotoQualityPrioritization = .balanced
        session.commitConfiguration()
        device = camera
        input = newInput
        position = camera.position == .front ? .front : .back
        isConfigured = true
        setZoom(1)
        watchRotation()
        return true
    }

    /// The preview's layer (`CameraPreview`), whose screen's turning the preview and the photos follow.
    func attach(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        watchRotation()
    }

    private func watchRotation() {
        rotationWatch = nil
        guard let device, let layer = previewLayer else { rotation = nil; return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        rotation = coordinator
        rotationWatch = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak layer] c, _ in
            let angle = c.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor in
                guard let connection = layer?.connection, connection.isVideoRotationAngleSupported(angle) else { return }
                connection.videoRotationAngle = angle
            }
        }
    }

    /// Switches lens. When the device has no front camera (e.g. the simulator's external one) this is a no-op.
    func switchTo(_ pos: AVCaptureDevice.Position) {
        guard isConfigured, pos != position, let cam = Self.find(pos), cam != device,
              let newInput = try? AVCaptureDeviceInput(device: cam), let old = input else { return }
        session.beginConfiguration()
        session.removeInput(old)
        if session.canAddInput(newInput) {
            session.addInput(newInput)
            input = newInput
            device = cam
            position = pos
        } else {
            session.addInput(old)
        }
        session.commitConfiguration()
        setZoom(1)
        watchRotation()
    }

    func toggle() {
        Haptics.impact(.light)
        switchTo(position == .back ? .front : .back)
    }

    /// Real optical/digital zoom in displayed units (the web version could only CSS-scale).
    func setZoom(_ display: CGFloat) {
        guard let device else { return }
        let m = max(0.1, device.displayVideoZoomFactorMultiplier)
        let factor = max(device.minAvailableVideoZoomFactor, min(display / m, min(device.maxAvailableVideoZoomFactor, 12)))
        zoom = factor * m
        queue.async {
            guard (try? device.lockForConfiguration()) != nil else { return }
            device.videoZoomFactor = factor
            device.unlockForConfiguration()
        }
    }

    func focus(at devicePoint: CGPoint) {
        guard let device else { return }
        queue.async {
            guard (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = devicePoint
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = devicePoint
                device.exposureMode = .autoExpose
            }
            device.unlockForConfiguration()
        }
    }

    /// 連続スキャン: the camera's frames go to `delegate` on `queue` while 文字 mode watches for a page; nil stops them.
    /// The frames' output is added to the session the first time (late frames are dropped while one is being read).
    func watchFrames(_ delegate: (any AVCaptureVideoDataOutputSampleBufferDelegate)?, queue frameQueue: DispatchQueue?) {
        guard isConfigured else { return }
        let frames = self.frames
        let session = self.session
        let add = delegate != nil && !framesAdded
        if add { framesAdded = true }
        let box = FrameDelegate(delegate: delegate, queue: frameQueue)
        queue.async {
            if add {
                session.beginConfiguration()
                frames.alwaysDiscardsLateVideoFrames = true
                frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
                if session.canAddOutput(frames) { session.addOutput(frames) }
                session.commitConfiguration()
            }
            frames.setSampleBufferDelegate(box.delegate, queue: box.queue)
        }
    }

    /// The frames' reader, handed to the camera's queue.
    nonisolated private struct FrameDelegate: @unchecked Sendable {
        let delegate: (any AVCaptureVideoDataOutputSampleBufferDelegate)?
        let queue: DispatchQueue?
    }

    /// Keeps a page in focus while it is held under the camera: its middle (a camera point, 0–1), focus and exposure
    /// following it as it moves (continuous, not the tap's one-off focus).
    func focusPage(at devicePoint: CGPoint) {
        guard let device else { return }
        queue.async {
            guard (try? device.lockForConfiguration()) != nil else { return }
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusPointOfInterest = devicePoint
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = devicePoint
                device.exposureMode = .continuousAutoExposure
            }
            device.unlockForConfiguration()
        }
    }

    /// A camera point (0–1 of the sensor's frame, as the frames give it) on the preview, in its points (the preview's
    /// layer knows how the picture is turned and filled).
    func viewPoint(fromDevice point: CGPoint) -> CGPoint? {
        previewLayer?.layerPointConverted(fromCaptureDevicePoint: point)
    }

    /// The system plays its shutter sound and it may not be turned off (devices sold where the law asks for it):
    /// the app's own shutter stays silent then, so one sound is heard (owner 2026-10-20: two sounds on a Japanese iPad).
    var systemShutterSound: Bool { !output.isShutterSoundSuppressionSupported }

    func capture() async -> UIImage? {
        // A second tap while a shot is still being processed would replace the first continuation,
        // which then never resumes (that caller waits forever).
        guard state == .running, photoContinuation == nil else { return nil }
        return await withCheckedContinuation { cont in
            photoContinuation = cont
            let settings = AVCapturePhotoSettings()
            settings.photoQualityPrioritization = .balanced
            // The app plays its own shutter where the system lets its click be turned off; where it may not (Japan,
            // Korea) only the system's is heard (`systemShutterSound`).
            if output.isShutterSoundSuppressionSupported { settings.isShutterSoundSuppressionEnabled = true }
            if let angle = rotation?.videoRotationAngleForHorizonLevelPreview, let connection = output.connection(with: .video),
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            output.capturePhoto(with: settings, delegate: self)
        }
    }

    fileprivate func finish(_ image: UIImage?) {
        photoContinuation?.resume(returning: image)
        photoContinuation = nil
    }
}

extension CameraService: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = photo.fileDataRepresentation().flatMap { UIImage(data: $0) }?.normalizedOrientation()
        Task { @MainActor in self.finish(image) }
    }
}
