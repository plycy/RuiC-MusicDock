//
//  Models.swift
//  Doka相机
//
//  全局数据模型：胶片滤镜、场景特征、构图引导、景别、AI摄影师人设、照片资产。
//

import SwiftUI
import CoreImage
import Combine

// MARK: - 经典胶片滤镜

/// 经典胶片滤镜预设（富士 / 柯达 / Agfa / 依尔福系列）。
struct FilmPreset: Identifiable, Equatable {
    let id: String
    /// 显示名称（中文界面）
    let name: String
    /// 所属系列
    let series: String
    /// 饱和度
    let saturation: Float
    /// 对比度
    let contrast: Float
    /// 亮度
    let brightness: Float
    /// 色温偏移（正=暖，负=冷），-1...1
    let warmth: Float
    /// 色调分离：高光着色 (r,g,b) 与阴影着色 (r,g,b)，0...1
    let highlightTint: SIMD3<Float>
    let shadowTint: SIMD3<Float>
    /// 暗角强度 0...1
    let vignette: Float
    /// 颗粒强度 0...1
    let grain: Float
    /// 是否黑白
    let monochrome: Bool

    public static let all: [FilmPreset] = [
        FilmPreset(id: "original", name: "原图", series: "基础",
                   saturation: 1.0, contrast: 1.0, brightness: 0.0, warmth: 0,
                   highlightTint: SIMD3(1, 1, 1), shadowTint: SIMD3(1, 1, 1),
                   vignette: 0, grain: 0, monochrome: false),
        FilmPreset(id: "provia", name: "富士 PROVIA", series: "富士",
                   saturation: 0.92, contrast: 1.04, brightness: 0.02, warmth: 0.04,
                   highlightTint: SIMD3(1.0, 1.0, 0.98), shadowTint: SIMD3(0.96, 0.98, 1.0),
                   vignette: 0.06, grain: 0.10, monochrome: false),
        FilmPreset(id: "velvia", name: "富士 F Velvia", series: "富士",
                   saturation: 1.35, contrast: 1.18, brightness: -0.02, warmth: 0.02,
                   highlightTint: SIMD3(1.02, 1.0, 0.97), shadowTint: SIMD3(0.94, 0.97, 1.02),
                   vignette: 0.12, grain: 0.14, monochrome: false),
        FilmPreset(id: "fcc", name: "富士 F CC", series: "富士",
                   saturation: 1.10, contrast: 1.10, brightness: 0.03, warmth: -0.03,
                   highlightTint: SIMD3(0.99, 1.0, 1.02), shadowTint: SIMD3(0.97, 0.99, 1.02),
                   vignette: 0.08, grain: 0.12, monochrome: false),
        FilmPreset(id: "portra", name: "柯达 Portra 400", series: "柯达",
                   saturation: 0.95, contrast: 1.02, brightness: 0.05, warmth: 0.10,
                   highlightTint: SIMD3(1.03, 1.0, 0.96), shadowTint: SIMD3(1.0, 0.97, 0.94),
                   vignette: 0.07, grain: 0.16, monochrome: false),
        FilmPreset(id: "gold", name: "柯达 Gold 200", series: "柯达",
                   saturation: 1.12, contrast: 1.10, brightness: 0.02, warmth: 0.14,
                   highlightTint: SIMD3(1.04, 1.0, 0.94), shadowTint: SIMD3(0.99, 0.95, 0.90),
                   vignette: 0.10, grain: 0.20, monochrome: false),
        FilmPreset(id: "agfa", name: "Agfa Vista 200", series: "Agfa",
                   saturation: 1.18, contrast: 1.12, brightness: 0.01, warmth: 0.06,
                   highlightTint: SIMD3(1.02, 1.0, 0.98), shadowTint: SIMD3(0.95, 0.97, 1.0),
                   vignette: 0.09, grain: 0.18, monochrome: false),
        FilmPreset(id: "ilford", name: "依尔福 HP5 黑白", series: "依尔福",
                   saturation: 0.0, contrast: 1.22, brightness: 0.0, warmth: 0,
                   highlightTint: SIMD3(1, 1, 1), shadowTint: SIMD3(1, 1, 1),
                   vignette: 0.16, grain: 0.30, monochrome: true),
    ]

    static func preset(_ id: String) -> FilmPreset {
        all.first { $0.id == id } ?? all[0]
    }
}

// MARK: - 场景特征与 AI 滤镜推荐

/// 场景特征类别（AI 滤镜推荐依据）。
enum SceneFeature: String, CaseIterable, Identifiable {
    case portrait = "人像"
    case landscape = "风景"
    case food = "美食"
    case stillLife = "静物"
    case unknown = "未识别"

    var id: String { rawValue }

    /// AI 为该场景推荐的胶片滤镜 id。
    var recommendedFilter: String {
        switch self {
        case .portrait: return "provia"
        case .landscape: return "velvia"
        case .food: return "gold"
        case .stillLife: return "fcc"
        case .unknown: return "provia"
        }
    }

    var recommendationNote: String {
        switch self {
        case .portrait: return "柔和肤色、保留细节 —— 推荐富士 PROVIA"
        case .landscape: return "强化层次与色彩 —— 推荐富士 F Velvia"
        case .food: return "温暖食欲感 —— 推荐柯达 Gold 200"
        case .stillLife: return "干净通透 —— 推荐富士 F CC"
        case .unknown: return "通用记录 —— 推荐富士 PROVIA"
        }
    }
}

// MARK: - 构图引导

/// 构图引导模式。
enum CompositionGuide: String, CaseIterable, Identifiable {
    case thirds = "三分法"
    case symmetry = "对称"
    case golden = "黄金分割"
    case none = "无"

    var id: String { rawValue }
}

/// 推荐景别。
enum ShotType: String {
    case fullBody = "全身"
    case halfBody = "半身"
    case closeUp = "特写"
    case scene = "场景"

    var advice: String {
        switch self {
        case .fullBody: return "退后 2–3 步，纳入全身与环境，交代空间关系。"
        case .halfBody: return "走近一些，取膝盖以上，突出人物表情与姿态。"
        case .closeUp: return "靠近或变焦，取肩部以上，捕捉神态细节。"
        case .scene: return "横平竖直，纳入主体与环境整体关系。"
        }
    }
}

/// AI 场景分析结果。
struct SceneAnalysis {
    var feature: SceneFeature = .unknown
    var guide: CompositionGuide = .thirds
    var shotType: ShotType = .scene
    var subjectRect: CGRect? = nil
    var confidence: Float = 0
}

// MARK: - AI 摄影师人设

/// AI 摄影师人设（Romy 人像 / Nick 风景）。
struct Photographer: Identifiable {
    let id: String
    let name: String
    let role: String
    let accentName: String
    let greeting: String
    let compositionTips: [String]
    let cameraPositionTips: [String]
    let editingStyle: String

    static let romy = Photographer(
        id: "romy", name: "Romy", role: "人像摄影师", accentName: "玫瑰粉",
        greeting: "你好，我是 Romy，专注人像构图。把手机交给我，我帮你找到最好看的位置。",
        compositionTips: [
            "让人物站在三分法交叉点附近，眼睛放在上三分线。",
            "留白放在人物视线方向，画面更有呼吸感。",
            "用前景（花叶、栏杆）虚化做框，突出人物。",
        ],
        cameraPositionTips: [
            "低机位仰拍，人物更修长、气场更强。",
            "与人物眼睛齐平，背景更干净。",
            "侧顺光 45°，面部立体又柔和。",
        ],
        editingStyle: "富士 PROVIA：轻微降饱和、提亮肤色，保留皮肤细节，整体通透自然。"
    )

    static let nick = Photographer(
        id: "nick", name: "Nick", role: "风景摄影师", accentName: "远山青",
        greeting: "你好，我是 Nick，专注风景构图。带我找到最好的机位和光线。",
        compositionTips: [
            "用三分法：天空或地面各占三分之一，地平线放三分线上。",
            "寻找前景引导线（道路、河流）指向主体。",
            "对称构图适合水面倒影与建筑。",
        ],
        cameraPositionTips: [
            "日出日落时低角度侧光，层次最丰富。",
            "蹲下低机位，前景更有冲击力。",
            "蓝调时刻（日落后 20 分钟）天空最蓝。",
        ],
        editingStyle: "富士 F Velvia：提升饱和与对比，强化色彩层次，暗角聚拢视线。"
    )

    static let all: [Photographer] = [.romy, .nick]
}

// MARK: - 水印样式

/// 相册水印样式。
enum WatermarkStyle: String, CaseIterable, Identifiable {
    case none = "无水印"
    case dateLocation = "日期·地点"
    case minimalLogo = "极简标识"
    case classicFrame = "经典边框"
    case verticalText = "竖排文字"

    var id: String { rawValue }
}

// MARK: - 照片资产（底片保存：原图与滤镜版同时留存）

/// 一次拍摄产生的照片资产：原图 + 滤镜版同时保存。
struct PhotoAsset: Identifiable {
    let id = UUID()
    let originalName: String
    let filteredName: String
    let createdAt = Date()
    let presetName: String
    var originalData: Data?
    var filteredData: Data?
}

// MARK: - 主题

enum AppTheme {
    static let accent = Color(red: 0.0, green: 0.478, blue: 1.0) // #007AFF
    static let background = Color(red: 0.06, green: 0.07, blue: 0.10)
    static let card = Color.white.opacity(0.06)
    static let romyAccent = Color(red: 0.95, green: 0.45, blue: 0.55)
    static let nickAccent = Color(red: 0.35, green: 0.70, blue: 0.65)
}

// MARK: - 相机滤镜设置（共享状态）

/// 相机页与滤镜面板共享的滤镜设置；实时预览读取其当前值（所见即所得）。
final class FilterSettings: ObservableObject {
    @Published var preset: FilmPreset = FilmPreset.all[1] // 默认富士 PROVIA
    @Published var intensity: CGFloat = 80
    @Published var beautyOn: Bool = true
}