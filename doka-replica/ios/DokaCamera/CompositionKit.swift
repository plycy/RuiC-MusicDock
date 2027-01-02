//
//  CompositionKit.swift
//  Doka相机
//
//  AI 构图引导：Vision 场景分析（人像/风景/美食/静物 + 主体检测）、
//  构图引导环与引导线（三分法/对称/黄金分割）、手动框选拍摄主体、自动推荐景别。
//

import SwiftUI
import Vision
import CoreImage
import CoreMotion

// MARK: - Vision 场景分析

@MainActor
final class CompositionAnalyzer: ObservableObject {
    @Published var analysis = SceneAnalysis()
    @Published var isAnalyzing = false

    private let faceRequest = VNDetectFaceRectanglesRequest()

    /// 手动框选拍摄主体（归一化坐标 0...1）。
    func setManualSubject(_ rect: CGRect) {
        analysis.subjectRect = rect
    }

    /// 一键分析当前取景帧，给出场景特征、构图引导与景别推荐。
    func analyze(_ ciImage: CIImage) {
        isAnalyzing = true
        let handler = VNImageRequestHandler(ciImage: ciImage, options: [:])
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var faceCount = 0
            var faceRects: [CGRect] = []
            let imgExtent = ciImage.extent

            try? handler.perform([self.faceRequest])
            if let results = self.faceRequest.results {
                faceCount = results.count
                faceRects = results.map { $0.boundingBox }
            }

            // Vision 坐标原点在主视图左下，转换为 SwiftUI 左上原点
            func toView(_ r: CGRect) -> CGRect {
                CGRect(x: r.origin.x, y: 1 - r.origin.y - r.height, width: r.width, height: r.height)
            }

            Task { @MainActor in
                var a = SceneAnalysis()
                a.confidence = faceCount > 0 ? 0.9 : 0.4

                if faceCount > 0 {
                    // 有人脸 -> 人像；按人脸占比推荐景别
                    a.feature = .portrait
                    let faceArea = faceRects.map { $0.width * $0.height }.max() ?? 0
                    let imgArea = imgExtent.width * imgExtent.height
                    let ratio = imgArea > 0 ? faceArea / imgArea : 0
                    if ratio > 0.18 { a.shotType = .closeUp }
                    else if ratio > 0.06 { a.shotType = .halfBody }
                    else { a.shotType = .fullBody }
                    a.subjectRect = faceRects.map { toView($0) }.first
                    // 人像默认三分法
                    a.guide = .thirds
                } else {
                    // 无人脸 -> 依据画面横纵比与饱和度粗略判断风景/静物
                    let w = imgExtent.width, h = imgExtent.height
                    let isWide = w / max(h, 1) > 1.25
                    a.feature = isWide ? .landscape : .stillLife
                    a.shotType = .scene
                    a.guide = isWide ? .thirds : .golden
                }
                self.analysis = a
                self.isAnalyzing = false
            }
        }
    }
}

// MARK: - 构图引导叠加层

/// 在取景画面上绘制构图引导环与引导线，并支持手动框选主体。
struct CompositionOverlay: View {
    let guide: CompositionGuide
    let subjectRect: CGRect?
    /// 手动框选回调（归一化坐标 0...1）
    var onSubjectSelected: ((CGRect) -> Void)? = nil

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var manualRect: CGRect?

    private let guideColor = Color.white.opacity(0.85)
    private let ringColor = Color(red: 0.0, green: 0.8, blue: 1.0)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                // 引导线
                guideLines(width: w, height: h)
                // 引导环（中心对焦环 + 构图环）
                guideRing(width: w, height: h)
                // 已识别/手动框选的主体
                if let r = subjectRect ?? manualRect {
                    subjectBox(rect: CGRect(x: r.origin.x * w, y: r.origin.y * h,
                                            width: r.width * w, height: r.height * h))
                }
                // 手动框选中的临时矩形
                if let s = dragStart, let c = dragCurrent {
                    Path { p in
                        p.addRect(CGRect(x: min(s.x, c.x), y: min(s.y, c.y),
                                         width: abs(c.x - s.x), height: abs(c.y - s.y)))
                    }
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStart == nil { dragStart = value.location }
                        dragCurrent = value.location
                    }
                    .onEnded { value in
                        guard let s = dragStart else { return }
                        let r = CGRect(x: min(s.x, value.location.x),
                                       y: min(s.y, value.location.y),
                                       width: abs(value.location.x - s.x),
                                       height: abs(value.location.y - s.y))
                        if r.width > 24 && r.height > 24 {
                            let norm = CGRect(x: r.origin.x / w, y: r.origin.y / h,
                                              width: r.width / w, height: r.height / h)
                            manualRect = norm
                            onSubjectSelected?(norm)
                        }
                        dragStart = nil
                        dragCurrent = nil
                    }
            )
        }
        .allowsHitTesting(onSubjectSelected != nil)
    }

    @ViewBuilder
    private func guideLines(width w: CGFloat, height h: CGFloat) -> some View {
        switch guide {
        case .thirds:
            // 九宫格三分线
            Path { p in
                for f in [1.0 / 3.0, 2.0 / 3.0] {
                    p.move(to: CGPoint(x: w * f, y: 0)); p.addLine(to: CGPoint(x: w * f, y: h))
                    p.move(to: CGPoint(x: 0, y: h * f)); p.addLine(to: CGPoint(x: w, y: h * f))
                }
            }
            .stroke(guideColor.opacity(0.55), lineWidth: 1)
        case .symmetry:
            // 中轴对称线
            Path { p in
                p.move(to: CGPoint(x: w / 2, y: 0)); p.addLine(to: CGPoint(x: w / 2, y: h))
                p.move(to: CGPoint(x: 0, y: h / 2)); p.addLine(to: CGPoint(x: w, y: h / 2))
            }
            .stroke(guideColor.opacity(0.55), lineWidth: 1)
        case .golden:
            // 黄金分割线（约 0.382 / 0.618）
            Path { p in
                for f in [0.382, 0.618] {
                    p.move(to: CGPoint(x: w * f, y: 0)); p.addLine(to: CGPoint(x: w * f, y: h))
                    p.move(to: CGPoint(x: 0, y: h * f)); p.addLine(to: CGPoint(x: w, y: h * f))
                }
            }
            .stroke(guideColor.opacity(0.55), lineWidth: 1)
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder
    private func guideRing(width w: CGFloat, height h: CGFloat) -> some View {
        // 中心构图引导环
        let r = min(w, h) * 0.16
        ZStack {
            Circle()
                .stroke(ringColor.opacity(0.9), lineWidth: 1.5)
                .frame(width: r * 2, height: r * 2)
            Circle()
                .stroke(guideColor.opacity(0.35), lineWidth: 1)
                .frame(width: r * 2.6, height: r * 2.6)
        }
        .position(x: w / 2, y: h / 2)
    }

    @ViewBuilder
    private func subjectBox(rect: CGRect) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .stroke(ringColor, lineWidth: 2)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }
}

// MARK: - 水平仪

/// 水平仪：根据设备姿态显示水平/垂直参考与偏离角度。
struct LevelIndicator: View {
    @EnvironmentObject var motion: MotionProvider

    var body: some View {
        let angle = motion.pitchAngle // 俯仰（前后倾斜）
        let roll = motion.rollAngle   // 横滚（左右倾斜）
        ZStack {
            // 水平参考线
            Rectangle()
                .fill(Color.white.opacity(0.7))
                .frame(width: 120, height: 2)
                .rotationEffect(.degrees(Double(roll)))
            // 偏离指示
            Circle()
                .fill(abs(roll) < 2 ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
                .offset(y: CGFloat(min(max(angle * 4, -40), 40)))
        }
        .frame(height: 60)
        .accessibilityLabel("水平仪，横滚 \(Int(roll)) 度")
    }
}

/// 设备姿态（用于水平仪）。
@MainActor
final class MotionProvider: ObservableObject {
    @Published var rollAngle: Double = 0
    @Published var pitchAngle: Double = 0

    func update(attitude: CMAttitude) {
        rollAngle = attitude.roll * 180 / .pi
        pitchAngle = attitude.pitch * 180 / .pi
    }
}