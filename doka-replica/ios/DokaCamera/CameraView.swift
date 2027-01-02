//
//  CameraView.swift
//  Doka相机
//
//  拍照主界面：AVFoundation 实时取景（施加胶片滤镜，所见即所得）、九宫格辅助线、
//  水平仪、闪光灯切换、触屏对焦与快门、AI 构图引导开关、AI 摄影师入口。
//

import SwiftUI
import AVFoundation
import CoreImage
import CoreMotion

// MARK: - 实时预览视图（Core Image 渲染）

final class PreviewUIView: UIView {
    private let ciContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    private let renderQueue = DispatchQueue(label: "doka.preview.render")
    private var lastRender: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        layer.contentsGravity = .resizeAspectFill
        isUserInteractionEnabled = true
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }

    func render(_ ci: CIImage, throttle: CFTimeInterval = 0.07) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastRender >= throttle else { return }
        lastRender = now
        renderQueue.async { [weak self] in
            guard let self else { return }
            // 输入已由 renderPreview 降采样(0.5)，此处按原尺寸渲染，避免二次缩小发糊
            guard let cg = self.ciContext.createCGImage(ci, from: ci.extent) else { return }
            DispatchQueue.main.async {
                self.layer.contents = cg
            }
        }
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let feed: PreviewFeed
    func makeUIView(context: Context) -> PreviewUIView {
        let v = PreviewUIView()
        feed.attach(v)
        return v
    }
    func updateUIView(_ uiView: PreviewUIView, context: Context) {}
}

final class PreviewFeed {
    weak var view: PreviewUIView?
    func attach(_ v: PreviewUIView) { view = v }
    func render(_ ci: CIImage) { view?.render(ci) }
}

/// 保存最近一帧，供 AI 场景分析使用。
final class FrameHolder {
    var image: CIImage?
}

// MARK: - 拍照主界面

struct CameraView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var analyzer = CompositionAnalyzer()
    @StateObject private var motion = MotionProvider()
    @StateObject private var settings = FilterSettings()

    @State private var feed = PreviewFeed()
    @State private var frameHolder = FrameHolder()
    @State private var gridOn = true
    @State private var guideOn = false
    @State private var showFilterPanel = false
    @State private var showPhotographer = false
    @State private var focusPoint: CGPoint?
    @State private var motionManager: CMMotionManager?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // 实时取景（已施加滤镜，所见即所得）
            CameraPreviewView(feed: feed)
                .ignoresSafeArea()
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in showFocus(at: value.location, in: UIScreen.main.bounds.size) }
                )

            // 九宫格辅助线
            if gridOn {
                NineGridOverlay().allowsHitTesting(false)
            }

            // AI 构图引导叠加层（引导环 + 引导线 + 主体框；可手动框选主体）
            if guideOn {
                CompositionOverlay(guide: analyzer.analysis.guide,
                                   subjectRect: analyzer.analysis.subjectRect,
                                   onSubjectSelected: { rect in analyzer.setManualSubject(rect) })
            }

            // 水平仪
            VStack {
                LevelIndicator()
                    .environmentObject(motion)
                    .opacity(0.9)
                    .padding(.top, 4)
                Spacer()
            }

            controlsOverlay
        }
        .onAppear(perform: setUp)
        .onDisappear { camera.stopSession() }
        .sheet(isPresented: $showFilterPanel) {
            FilterPanelView(settings: settings, analysis: analyzer.analysis)
        }
        .sheet(isPresented: $showPhotographer) {
            PhotographerView()
        }
        .alert(
            "提示",
            isPresented: Binding(
                get: { camera.captureErrorMessage != nil },
                set: { if !$0 { camera.captureErrorMessage = nil } }
            ),
            presenting: camera.captureErrorMessage
        ) { _ in
            Button("好") { camera.captureErrorMessage = nil }
        } message: { msg in
            Text(msg)
        }
    }

    // MARK: 控制层

    private var controlsOverlay: some View {
        VStack {
            // 顶部工具条
            HStack(spacing: 18) {
                Button { camera.cycleFlash() } label: { iconLabel(flashIcon, text: flashText) }
                Spacer()
                Button { gridOn.toggle() } label: {
                    iconLabel(I.grid, text: gridOn ? "网格·开" : "网格·关")
                }
                Spacer()
                Button { toggleGuide() } label: {
                    iconLabel(I.composition, text: "构图引导")
                        .foregroundColor(guideOn ? AppTheme.accent : .white)
                }
                Spacer()
                Button { analyzeScene() } label: {
                    iconLabel(I.sparkles, text: analyzer.isAnalyzing ? "分析中…" : "AI 分析")
                }
                Spacer()
                Button { showPhotographer = true } label: {
                    iconLabel(I.person, text: "AI 摄影师")
                }
            }
            .font(.system(size: 11))
            .foregroundColor(.white)
            .padding(.horizontal, 22)
            .padding(.top, 6)

            Spacer()

            // 分析结果提示（场景 + 推荐景别 + 推荐滤镜）
            if analyzer.analysis.confidence > 0 {
                analysisBanner
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }

            bottomControls
        }
    }

    private var analysisBanner: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("场景：\(analyzer.analysis.feature.rawValue) · 推荐景别：\(analyzer.analysis.shotType.rawValue)")
                    .font(.system(size: 12, weight: .semibold))
                Text(FilterRecommender.note(for: analyzer.analysis.feature))
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.8))
            }
            Spacer()
            Button {
                settings.preset = FilterRecommender.recommend(for: analyzer.analysis.feature)
            } label: {
                Text("应用推荐")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(AppTheme.accent, in: Capsule())
            }
        }
        .foregroundColor(.white)
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var bottomControls: some View {
        VStack(spacing: 14) {
            // 变焦
            HStack(spacing: 8) {
                Image(systemName: "minus.magnifyingglass")
                Slider(value: Binding(
                    get: { camera.zoomFactor },
                    set: { camera.setZoom($0) }
                ), in: 1...max(camera.maxZoom, 2))
                .tint(.white)
                Text(String(format: "%.1f×", camera.zoomFactor))
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 42)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 30)

            HStack {
                // 滤镜入口
                Button { showFilterPanel = true } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "camera.filters")
                        Text(settings.preset.name)
                            .font(.system(size: 9))
                            .lineLimit(1)
                    }
                }
                Spacer()
                // 快门
                Button(action: shutter) {
                    ZStack {
                        Circle().stroke(.white, lineWidth: 4)
                            .frame(width: 74, height: 74)
                        Circle().fill(.white)
                            .frame(width: 60, height: 60)
                    }
                }
                Spacer()
                // 前后摄像头切换
                Button { camera.switchCamera() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.system(size: 24))
                }
            }
            .foregroundColor(.white)
            .padding(.horizontal, 34)
            .padding(.bottom, 10)
        }
        .padding(.bottom, 6)
    }

    // MARK: 动作

    private func setUp() {
        camera.checkAuthorization()
        camera.startSession()

        let engine = FilterEngine()
        // 实时滤镜：读取共享设置的当前值（所见即所得）
        camera.frameProcessor = { [settings] ci in
            engine.renderPreview(ciImage: ci, preset: settings.preset,
                                 intensity: Float(settings.intensity / 100.0),
                                 beauty: settings.beautyOn, scale: 0.5)
        }
        camera.processedFrameHandler = { [feed, frameHolder] ci in
            frameHolder.image = ci
            feed.render(ci)
        }

        startMotion()
    }

    private func shutter() {
        // 拍照：原图与滤镜版同时留存（底片保存）
        camera.capturePhoto(preset: settings.preset,
                            intensity: settings.intensity / 100.0,
                            beautyOn: settings.beautyOn)
    }

    private func toggleGuide() {
        guideOn.toggle()
        if guideOn && analyzer.analysis.confidence == 0 {
            analyzeScene()
        }
    }

    private func analyzeScene() {
        // 用最近一帧做 Vision 场景分析；无帧时用占位图
        let ci = frameHolder.image ?? CIImage(
            color: CIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1.0)
        ).cropped(to: CGRect(x: 0, y: 0, width: 1080, height: 1440))
        analyzer.analyze(ci)
    }

    private func showFocus(at point: CGPoint, in size: CGSize) {
        // 视图坐标 -> AVCaptureDevice 坐标（原点左下，0...1）
        let nx = point.x / size.width
        let ny = 1 - point.y / size.height
        camera.focus(at: CGPoint(x: nx, y: ny))
        focusPoint = point
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if focusPoint == point { focusPoint = nil }
        }
    }

    private func startMotion() {
        let m = CMMotionManager()
        motionManager = m
        guard m.isDeviceMotionAvailable else { return }
        m.deviceMotionUpdateInterval = 1.0 / 30.0
        m.startDeviceMotionUpdates(to: .main) { [weak motion] motionData, _ in
            guard let motion, let attitude = motionData?.attitude else { return }
            motion.update(attitude: attitude)
        }
    }

    // MARK: 小部件

    private func iconLabel(_ name: String, text: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: name)
                .font(.system(size: 18))
            Text(text)
        }
    }

    private var flashIcon: String {
        switch camera.flashMode {
        case .on: return "bolt.fill"
        case .off: return "bolt.slash"
        default: return "bolt.fill"
        }
    }
    private var flashText: String {
        switch camera.flashMode {
        case .on: return "闪光灯·开"
        case .off: return "闪光灯·关"
        default: return "闪光灯·自动"
        }
    }
}

// MARK: - 九宫格

struct NineGridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            Path { p in
                for f in [1.0 / 3.0, 2.0 / 3.0] {
                    p.move(to: CGPoint(x: w * f, y: 0)); p.addLine(to: CGPoint(x: w * f, y: h))
                    p.move(to: CGPoint(x: 0, y: h * f)); p.addLine(to: CGPoint(x: w, y: h * f))
                }
            }
            .stroke(Color.white.opacity(0.4), lineWidth: 1)
        }
        .ignoresSafeArea()
    }
}

// MARK: - 图标常量

enum I {
    static let grid = "square.grid.3x3"
    static let composition = "viewfinder"
    static let sparkles = "sparkles"
    static let person = "person.crop.circle"
}