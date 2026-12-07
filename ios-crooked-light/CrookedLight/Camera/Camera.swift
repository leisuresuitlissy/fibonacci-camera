import AVFoundation
import UIKit

/// The camera: AVFoundation in the role CameraX plays on Android 1016. A 4:3 session (photo preset), BGRA frames for
/// the live Look, full-quality JPEG photos. Colour is captured in sRGB, as Android's camera JPEGs are, so the live
/// view, the original and its Look copy all start from the same colours.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "camera-session")
    private let videoQueue = DispatchQueue(label: "camera-frames")
    private let videoOut = AVCaptureVideoDataOutput()
    private let photoOut = AVCapturePhotoOutput()
    private(set) var device: AVCaptureDevice?
    private(set) var front = false
    var onFrame: ((CVPixelBuffer) -> Void)?
    /// Zoom changed (ratio as the UI shows it, 1 = the main camera) or the camera changed (stops rebuilt).
    var onZoom: ((CGFloat) -> Void)?
    var onReady: (() -> Void)?
    private var photoDone: ((Result<Data, Error>) -> Void)?
    /// Average brightness of the latest frame (0..1), for Auto flash.
    private(set) var sceneLuma: Float = 1
    private var frameCount = 0

    static var available: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return AVCaptureDevice.default(for: .video) != nil
        #endif
    }

    func start(front: Bool) {
        self.front = front
        sessionQueue.async { self.configure() }
    }

    func stop() { sessionQueue.async { self.session.stopRunning() } }

    /// The back camera that covers the most lenses (so 0.5× and telephoto are real lenses), or the front one.
    private func pickDevice() -> AVCaptureDevice? {
        if front { return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) }
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
        for t in types { if let d = AVCaptureDevice.default(t, for: .video, position: .back) { return d } }
        return nil
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        for i in session.inputs { session.removeInput(i) }
        guard let dev = pickDevice(), let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else {
            session.commitConfiguration(); return
        }
        session.addInput(input)
        device = dev
        if session.outputs.isEmpty {
            videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOut.alwaysDiscardsLateVideoFrames = true
            videoOut.setSampleBufferDelegate(self, queue: videoQueue)
            if session.canAddOutput(videoOut) { session.addOutput(videoOut) }
            if session.canAddOutput(photoOut) { session.addOutput(photoOut) }
        }
        if let c = videoOut.connection(with: .video) { portrait(c); c.isVideoMirrored = false }
        try? dev.lockForConfiguration()
        if dev.activeFormat.supportedColorSpaces.contains(.sRGB) { dev.activeColorSpace = .sRGB }
        if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
        // 1× is the main (wide) lens: on multi-lens cameras that is the first switch-over factor
        dev.videoZoomFactor = mainZoomFactor
        dev.unlockForConfiguration()
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        DispatchQueue.main.async { self.onReady?(); self.onZoom?(self.zoomRatio) }
    }

    private func portrait(_ c: AVCaptureConnection) {
        if #available(iOS 17.0, *) { if c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 } }
        else if c.isVideoOrientationSupported { c.videoOrientation = .portrait }
    }

    // ---- zoom: ratios as the UI shows them (1× = the main lens; the ultra-wide is 0.5×)
    var mainZoomFactor: CGFloat {
        guard let d = device else { return 1 }
        if d.deviceType == .builtInTripleCamera || d.deviceType == .builtInDualWideCamera {
            return CGFloat(truncating: d.virtualDeviceSwitchOverVideoZoomFactors.first ?? 2)
        }
        return 1
    }
    var zoomRatio: CGFloat { (device?.videoZoomFactor ?? 1) / mainZoomFactor }
    var zoomMin: CGFloat { (device?.minAvailableVideoZoomFactor ?? 1) / mainZoomFactor }
    var zoomMax: CGFloat { min(device?.maxAvailableVideoZoomFactor ?? 1, (device?.activeFormat.videoMaxZoomFactor ?? 1)) / mainZoomFactor }
    /// Ratios where the phone has a real lens, from what the camera reports (Android: measureLenses).
    var lensStops: [CGFloat] {
        guard let d = device else { return [] }
        let m = mainZoomFactor
        return [CGFloat(1)] + d.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) / m }
    }

    func setZoom(_ ratio: CGFloat) {
        sessionQueue.async {
            guard let d = self.device else { return }
            let f = min(max(ratio * self.mainZoomFactor, d.minAvailableVideoZoomFactor), min(d.maxAvailableVideoZoomFactor, d.activeFormat.videoMaxZoomFactor))
            try? d.lockForConfiguration(); d.videoZoomFactor = f; d.unlockForConfiguration()
            DispatchQueue.main.async { self.onZoom?(self.zoomRatio) }
        }
    }

    // ---- focus (focus only: exposure stays with the EV dial, as on Android)
    /// [p]: point in the upright frame's uv (0..1, y down). Calls back whether focus locked (nil: not supported).
    func focus(at p: CGPoint, done: @escaping (Bool?) -> Void) {
        sessionQueue.async {
            guard let d = self.device, d.isFocusPointOfInterestSupported, d.isFocusModeSupported(.autoFocus) else { DispatchQueue.main.async { done(nil) }; return }
            // the device's point of interest is in sensor (landscape-right) coordinates
            var x = p.x
            if self.front { x = 1 - x }
            let poi = CGPoint(x: p.y, y: 1 - x)
            try? d.lockForConfiguration()
            d.focusPointOfInterest = poi
            d.focusMode = .autoFocus
            d.unlockForConfiguration()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { done(!d.isAdjustingFocus) }
        }
    }

    // ---- exposure compensation
    var evRange: (Float, Float) { (device?.minExposureTargetBias ?? 0, device?.maxExposureTargetBias ?? 0) }
    func setEv(_ ev: Float) {
        sessionQueue.async {
            guard let d = self.device else { return }
            try? d.lockForConfiguration(); d.setExposureTargetBias(min(max(ev, d.minExposureTargetBias), d.maxExposureTargetBias)); d.unlockForConfiguration()
        }
    }

    var hasFlash: Bool { device?.hasFlash ?? false }

    func torch(_ on: Bool) {
        sessionQueue.async {
            guard let d = self.device, d.hasTorch else { return }
            try? d.lockForConfiguration(); d.torchMode = on ? .on : .off; d.unlockForConfiguration()
        }
    }

    // ---- photos
    /// A full-quality JPEG of the current frame. [rotation]: device rotation clockwise (0/90/180/270).
    func takePhoto(rotation: Int, mirror: Bool, done: @escaping (Result<Data, Error>) -> Void) {
        sessionQueue.async {
            guard let c = self.photoOut.connection(with: .video) else { DispatchQueue.main.async { done(.failure(NSError(domain: "CrookedLight", code: 10))) }; return }
            if #available(iOS 17.0, *) {
                let a: CGFloat = [0: 90, 90: 180, 180: 270, 270: 0][rotation] ?? 90
                if c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a }
            } else if c.isVideoOrientationSupported {
                c.videoOrientation = [0: .portrait, 90: .landscapeLeft, 180: .portraitUpsideDown, 270: .landscapeRight][rotation] ?? .portrait
            }
            if c.isVideoMirroringSupported { c.isVideoMirrored = mirror }
            let s = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoCompressionPropertiesKey: [AVVideoQualityKey: 0.95]])
            s.flashMode = .off   // flash is the torch, lit around the shot (as on Android)
            if #available(iOS 16.0, *) { s.maxPhotoDimensions = self.photoOut.maxPhotoDimensions }
            self.photoDone = done
            self.photoOut.capturePhoto(with: s, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let cb = photoDone; photoDone = nil
        DispatchQueue.main.async {
            if let e = error { cb?(.failure(e)) }
            else if let d = photo.fileDataRepresentation() { cb?(.success(d)) }
            else { cb?(.failure(NSError(domain: "CrookedLight", code: 11))) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        frameCount += 1
        if frameCount % 10 == 0 { sceneLuma = Camera.luma(pb) }
        onFrame?(pb)
    }

    private static func luma(_ pb: CVPixelBuffer) -> Float {
        CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return 1 }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), rs = CVPixelBufferGetBytesPerRow(pb)
        let p = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0, n = 0
        var y = 0
        while y < h { var x = 0; while x < w { let o = y * rs + x * 4; sum += (Int(p[o]) * 114 + Int(p[o + 1]) * 587 + Int(p[o + 2]) * 299) / 1000; n += 1; x += 16 }; y += 16 }
        return n == 0 ? 1 : Float(sum) / Float(n * 255)
    }
}
