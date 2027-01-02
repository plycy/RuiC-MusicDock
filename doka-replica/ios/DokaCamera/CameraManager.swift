//
//  CameraManager.swift
//  Doka相机
//
//  AVFoundation 相机会话管理：实时取景、拍照输出、触屏对焦、闪光灯切换、变焦、前后摄像头切换。
//  原图与滤镜版同时留存（底片保存）。
//

import AVFoundation
import UIKit
import CoreImage

final class CameraManager: NSObject, ObservableObject {

    // 会话与输出
    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let videoQueue = DispatchQueue(label: "doka.videoQueue")
    let ciContext = CIContext(options: nil)

    // 发布状态（主线程更新）
    @Published var isAuthorized = false
    @Published var isSessionRunning = false
    @Published var flashMode: AVCaptureDevice.FlashMode = .off
    @Published var zoomFactor: CGFloat = 1.0
    @Published var maxZoom: CGFloat = 1.0
    @Published var isBackCamera = true
    @Published var lastCapturedAsset: PhotoAsset?
    @Published var captureErrorMessage: String?

    // 实时滤镜（闭包在视频队列调用，处理结果回主线程由使用方决定）
    /// 输入原始帧，返回施加滤镜后的帧；返回 nil 表示不处理。
    var frameProcessor: ((CIImage) -> CIImage?)?
    /// 处理完成的一帧（已在视频队列）。
    var processedFrameHandler: ((CIImage) -> Void)?

    private let sessionQueue = DispatchQueue(label: "doka.sessionQueue")
    private var currentDevice: AVCaptureDevice?
    private let assetFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss"
        return f
    }()

    // MARK: - 权限与会话

    func checkAuthorization() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            publish { $0.isAuthorized = true }
            configureSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                self?.publish {
                    $0.isAuthorized = granted
                }
                if granted { self?.configureSession() }
            }
        default:
            publish { $0.isAuthorized = false }
        }
    }

    private func publish(_ block: @escaping (CameraManager) -> Void) {
        DispatchQueue.main.async { block(self) }
    }

    func configureSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo

            for input in self.session.inputs { self.session.removeInput(input) }

            let position: AVCaptureDevice.Position = self.isBackCamera ? .back : .front
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
                  let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                return
            }
            self.session.addInput(input)
            self.currentDevice = device
            self.applyFlashMode()
            self.publish { $0.maxZoom = min(device.maxAvailableVideoZoomFactor, 8.0) }

            if self.photoOutput.isHighResolutionCaptureEnabled == false {
                // 保持默认
            }
            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
            }

            self.videoOutput.alwaysDiscardsLateVideoFrames = true
            // 优先原生YUV格式：32BGRA需AVFoundation做YUV→RGB转换，在iPhone 16 Pro/iOS 27的
            // HDR管线上转换帧整体亮度上移（预览过曝发白）。420f/420v为原生捕获格式，
            // CoreImage按附件（矩阵/动态范围）正确完成YUV→RGB。
            let availableFormats = Set(self.videoOutput.availablePixelFormatTypes.map { $0.uint32Value })
            let candidates: [UInt32] = [
                UInt32(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
                UInt32(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                UInt32(kCVPixelFormatType_32BGRA),
            ]
            let chosenFormat = candidates.first { availableFormats.contains($0) } ?? UInt32(kCVPixelFormatType_32BGRA)
            self.videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: chosenFormat
            ]
            self.videoOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
            if self.session.canAddOutput(self.videoOutput) {
                self.session.addOutput(self.videoOutput)
            }

            self.session.commitConfiguration()
        }
    }

    func startSession() {
        sessionQueue.async { [weak self] in
            guard let self, !self.session.isRunning else { return }
            self.session.startRunning()
            self.publish { $0.isSessionRunning = $0.session.isRunning }
        }
    }

    func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
            self.publish { $0.isSessionRunning = $0.session.isRunning }
        }
    }

    // MARK: - 触屏对焦 / 测光

    func focus(at point: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentDevice,
                  device.isFocusPointOfInterestSupported else { return }
            do {
                try device.lockForConfiguration()
                device.focusPointOfInterest = point
                device.focusMode = .autoFocus
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = point
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {
                self.publish { $0.captureErrorMessage = "对焦失败" }
            }
        }
    }

    // MARK: - 变焦

    func setZoom(_ factor: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentDevice else { return }
            let clamped = min(max(factor, 1.0), device.maxAvailableVideoZoomFactor)
            do {
                try device.lockForConfiguration()
                device.videoZoomFactor = clamped
                device.unlockForConfiguration()
                self.publish { $0.zoomFactor = clamped }
            } catch { /* ignore */ }
        }
    }

    // MARK: - 闪光灯

    func cycleFlash() {
        switch flashMode {
        case .auto: flashMode = .on
        case .on: flashMode = .off
        default: flashMode = .auto
        }
        applyFlashMode()
    }

    private func applyFlashMode() {
        let mode = flashMode
        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentDevice else { return }
            var target: AVCaptureDevice.FlashMode = .off
            switch mode {
            case .auto: target = device.isFlashModeSupported(.auto) ? .auto : .off
            case .on: target = device.isFlashModeSupported(.on) ? .on : .off
            default: target = .off
            }
            do {
                try device.lockForConfiguration()
                device.flashMode = target
                device.unlockForConfiguration()
            } catch { /* ignore */ }
        }
    }

    // MARK: - 前后摄像头切换

    func switchCamera() {
        isBackCamera.toggle()
        zoomFactor = 1.0
        configureSession()
    }

    // MARK: - 拍照（原图 + 滤镜版同时留存）

    func capturePhoto(preset: FilmPreset, intensity: CGFloat, beautyOn: Bool) {
        let settings = AVCapturePhotoSettings()
        settings.flashMode = (flashMode == .auto && !isBackCamera) ? .off : flashMode
        let delegate = CaptureDelegate(onComplete: { [weak self] data, ciImage in
            self?.saveAsset(data: data, ciImage: ciImage, preset: preset,
                            intensity: intensity, beautyOn: beautyOn)
        })
        photoOutput.capturePhoto(with: settings, delegate: delegate)
        // 持有 delegate 直至回调完成
        objc_setAssociatedObject(photoOutput, &CameraManager.delegateKey, delegate, .OBJC_ASSOCIATION_RETAIN)
    }

    private static var delegateKey: UInt8 = 0

    private func saveAsset(data: Data?, ciImage: CIImage?, preset: FilmPreset,
                           intensity: CGFloat, beautyOn: Bool) {
        let stamp = assetFormatter.string(from: Date())
        let safeName = preset.name.replacingOccurrences(of: " ", with: "")
        let originalName = "Doka_原图_\(stamp).jpg"
        let filteredName = "Doka_\(safeName)_\(stamp).jpg"

        var filteredData: Data?
        if let ciImage {
            let engine = FilterEngine(ciContext: ciContext)
            let processed = engine.renderFiltered(ciImage: ciImage, preset: preset,
                                                  intensity: Float(intensity), beauty: beautyOn)
            if let out = engine.cgImage(from: processed) {
                filteredData = UIImage.jpegData(from: out, quality: 0.95)
            }
        }
        let asset = PhotoAsset(originalName: originalName, filteredName: filteredName,
                               presetName: preset.name, originalData: data,
                               filteredData: filteredData)
        DispatchQueue.main.async { [weak self] in
            self?.lastCapturedAsset = asset
            ImageStore.save(asset: asset)
        }
    }
}

// MARK: - 拍照回调代理

private final class CaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    let onComplete: (Data?, CIImage?) -> Void
    init(onComplete: @escaping (Data?, CIImage?) -> Void) { self.onComplete = onComplete }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let data = photo.fileDataRepresentation()
        var ciImage: CIImage?
        if let cg = photo.cgImageRepresentation() {
            ciImage = CIImage(cgImage: cg)
        }
        onComplete(data, ciImage)
    }
}

// MARK: - 视频帧代理（实时滤镜预览）

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pb = sampleBuffer.imageBuffer else { return }
        var ci = CIImage(cvPixelBuffer: pb)
        // 按连接变换对齐设备方向（单位阵时为空操作）
        let t = connection.preferredTransform
        if t.a != 1 || t.b != 1 || t.c != 1 || t.d != 1 || t.tx != 0 || t.ty != 0 {
            ci = ci.transformed(by: t)
        }
        if let processor = frameProcessor, let out = processor(ci) {
            processedFrameHandler?(out)
        } else {
            processedFrameHandler?(ci)
        }
    }
}

// MARK: - UIImage JPEG 工具

extension UIImage {
    static func jpegData(from cg: CGImage, quality: CGFloat) -> Data? {
        UIImage(cgImage: cg).jpegData(compressionQuality: quality)
    }
}