//
//  FilterEngine.swift
//  Doka相机
//
//  Core Image 引擎：经典胶片滤镜（富士/柯达/Agfa/依尔福）、人像美颜（磨皮美白保留细节）、
//  强度 0-100 与原图实时混合（所见即所得）、AI 滤镜推荐。
//  统一使用 applyingFilter(_:parameters:) —— 跨 Swift 版本最稳妥的 Core Image 调用方式。
//

import CoreImage
import UIKit

struct FilterEngine {
    let ciContext: CIContext

    init(ciContext: CIContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])) {
        self.ciContext = ciContext
    }

    // MARK: - 胶片滤镜链

    /// 对输入图像施加指定胶片滤镜（不含强度混合、不含美颜）。
    func applyFilmLook(_ image: CIImage, preset: FilmPreset) -> CIImage {
        var out = image

        // 饱和度 / 对比度 / 亮度（黑白靠 saturation = 0 实现）
        out = out.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: preset.saturation,
            kCIInputContrastKey: preset.contrast,
            kCIInputBrightnessKey: preset.brightness,
        ])

        // 色温偏移：正=暖（加红减蓝），负=冷（加蓝减红）
        let w = CGFloat(preset.warmth)
        if abs(w) > 0.001 {
            out = out.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 + max(w, 0), y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 + max(-w, 0), w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        }

        // 暗角（CIVignetteEffect：支持 inputCenter，半径为像素单位；CIVignette 无 inputCenter 键，传之即崩）
        if preset.vignette > 0.001 {
            let extent = out.extent
            out = out.applyingFilter("CIVignetteEffect", parameters: [
                "inputCenter": CIVector(x: extent.midX, y: extent.midY),
                "inputRadius": min(min(extent.width, extent.height) * 0.75, 2000),
                kCIInputIntensityKey: min(max(preset.vignette * 3, -1), 1),
            ])
        }

        // 胶片颗粒（纹理近似）
        if preset.grain > 0.001 {
            out = applyGrain(out, grain: preset.grain)
        }

        return out.clampedToExtent()
    }

    /// 颗粒：以轻微模糊+提对比的副本按强度叠加，模拟胶片质感。
    private func applyGrain(_ image: CIImage, grain: Float) -> CIImage {
        let g = CGFloat(grain) * 0.4
        let texture = image.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 0.5])
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.0 + CGFloat(grain) * 2.0])
        let tg = texture.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: g, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: g, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        let og = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 - g, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1 - g, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1 - g, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        let mixed = og.applyingFilter("CIAdditionCompositing", parameters: [
            kCIInputBackgroundImageKey: tg.clampedToExtent()
        ])
        return mixed.clampedToExtent()
    }

    // MARK: - 人像美颜（自然磨皮美白，保留皮肤细节）

    /// 美颜：高斯模糊磨皮后与原图按细节比例混合（保留皮肤纹理），再提亮美白。
    func applyBeauty(_ image: CIImage, extent: CGRect) -> CIImage {
        let blurred = image.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 5.0])
            .cropped(to: extent)
        // 62% 磨皮 + 38% 原图：自然磨皮、保留细节
        var out = blend(processed: blurred, original: image, intensity: 0.62, extent: extent)
        // 美白提亮、轻微降饱和使肤色通透
        out = out.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: 0.05,
            kCIInputSaturationKey: 0.97,
            kCIInputContrastKey: 1.02,
        ])
        return out.cropped(to: extent)
    }

    // MARK: - 强度混合（0-100，所见即所得）

    /// result = original*(1-a) + processed*a，a 为强度（0...1）。
    func blend(processed: CIImage, original: CIImage, intensity: Float, extent: CGRect) -> CIImage {
        let a = CGFloat(min(max(intensity, 0), 1))
        if a >= 0.999 { return processed.cropped(to: extent) }
        if a <= 0.001 { return original.cropped(to: extent) }

        let p = processed.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: a, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: a, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: a, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        let o = original.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1 - a, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1 - a, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1 - a, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        let mixed = p.applyingFilter("CIAdditionCompositing", parameters: [
            kCIInputBackgroundImageKey: o.clampedToExtent()
        ])
        return mixed.cropped(to: extent)
    }

    // MARK: - 完整渲染（滤镜 + 美颜 + 强度）

    /// 渲染最终图像：先胶片滤镜，再（可选）美颜，最后按强度与原图混合。
    func renderFiltered(ciImage: CIImage,
                        preset: FilmPreset,
                        intensity: Float,
                        beauty: Bool) -> CIImage {
        let extent = ciImage.extent
        var filtered = applyFilmLook(ciImage, preset: preset)
        if beauty {
            filtered = applyBeauty(filtered, extent: extent)
        }
        let blended = blend(processed: filtered, original: ciImage, intensity: intensity, extent: extent)
        // Porter-Duff CIAdditionCompositing（颗粒/磨皮/强度三段混合）逐层累加 alpha
        // （1→2→4→5，超出 1.0 规范上限）。出口处合成到不透明黑底上：
        // source-over 配不透明目标把 alpha 重置回 1.0，预乘 RGB 保持不变。
        let opaque = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 1)).cropped(to: extent)
        return blended.composited(over: opaque)
    }

    /// 实时预览用：降分辨率快速渲染（色调与最终一致，所见即所得）。
    func renderPreview(ciImage: CIImage,
                       preset: FilmPreset,
                       intensity: Float,
                       beauty: Bool,
                       scale: CGFloat = 0.5) -> CIImage {
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return renderFiltered(ciImage: scaled, preset: preset, intensity: intensity, beauty: beauty)
    }

    // MARK: - 输出

    func cgImage(from ci: CIImage) -> CGImage? {
        ciContext.createCGImage(ci, from: ci.extent)
    }

    func uiImage(from ci: CIImage) -> UIImage? {
        cgImage(from: ci).map { UIImage(cgImage: $0) }
    }
}

// MARK: - AI 滤镜推荐

enum FilterRecommender {
    /// 根据场景特征推荐最合适的滤镜。
    static func recommend(for feature: SceneFeature) -> FilmPreset {
        FilmPreset.preset(feature.recommendedFilter)
    }

    /// 推荐语（中文）。
    static func note(for feature: SceneFeature) -> String {
        feature.recommendationNote
    }
}