//
//  FilterPanelView.swift
//  Doka相机
//
//  滤镜面板：经典胶片滤镜选择、强度 0-100 滑杆、AI 滤镜推荐、人像美颜开关。
//  实时预览所见即所得（面板打开时取景画面同步变化）。
//

import SwiftUI

struct FilterPanelView: View {
    @ObservedObject var settings: FilterSettings
    let analysis: SceneAnalysis

    @Environment(\.dismiss) private var dismiss

    private var recommended: FilmPreset {
        FilterRecommender.recommend(for: analysis.feature)
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {

                    // AI 滤镜推荐
                    aiRecommendationCard

                    // 滤镜选择
                    VStack(alignment: .leading, spacing: 10) {
                        Text("经典胶片滤镜")
                            .font(.system(size: 15, weight: .semibold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(FilmPreset.all) { preset in
                                    filterChip(preset)
                                }
                            }
                            .padding(.horizontal, 2)
                        }
                    }

                    // 强度滑杆
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("滤镜强度")
                                .font(.system(size: 15, weight: .semibold))
                            Spacer()
                            Text("\(Int(settings.intensity))")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(AppTheme.accent)
                        }
                        Slider(value: $settings.intensity, in: 0...100, step: 1)
                            .tint(AppTheme.accent)
                        Text("0 为原图，100 为完全施加滤镜效果，实时预览所见即所得。")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }

                    // 人像美颜
                    Toggle(isOn: $settings.beautyOn) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("人像美颜")
                                .font(.system(size: 15, weight: .semibold))
                            Text("自然磨皮美白，保留皮肤细节")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    .tint(AppTheme.accent)

                    // 底片保存说明
                    VStack(alignment: .leading, spacing: 4) {
                        Label("底片保存", systemImage: "square.stack.3d.up")
                            .font(.system(size: 13, weight: .semibold))
                        Text("每次拍摄会同时将原图与当前滤镜版保存到你的相册。")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(20)
            }
            .navigationTitle("滤镜")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var aiRecommendationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "sparkles")
                    .foregroundColor(AppTheme.accent)
                Text("AI 滤镜推荐")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("场景：\(analysis.feature.rawValue)")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
            Text(FilterRecommender.note(for: analysis.feature))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
            Button {
                settings.preset = recommended
            } label: {
                Text("应用推荐：\(recommended.name)")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundColor(.white)
            }
        }
        .padding(14)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func filterChip(_ preset: FilmPreset) -> some View {
        let selected = preset.id == settings.preset.id
        return Button {
            settings.preset = preset
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(presetSwatch(preset))
                    .frame(width: 64, height: 64)
                    .overlay {
                        if preset.monochrome {
                            Image(systemName: "circle.lefthalf.filled")
                                .foregroundColor(.white.opacity(0.8))
                        }
                    }
                Text(preset.name)
                    .font(.system(size: 10))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 68)
            }
        }
        .buttonStyle(.plain)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(AppTheme.accent, lineWidth: 2)
                    .frame(width: 72, height: 96)
                    .offset(y: -2)
            }
        }
    }

    private func presetSwatch(_ p: FilmPreset) -> LinearGradient {
        if p.monochrome {
            return LinearGradient(colors: [Color(white: 0.85), Color(white: 0.25)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        let base: [Color]
        switch p.id {
        case "velvia":
            base = [Color(red: 0.85, green: 0.35, blue: 0.25), Color(red: 0.2, green: 0.45, blue: 0.5)]
        case "portra", "gold":
            base = [Color(red: 0.95, green: 0.75, blue: 0.5), Color(red: 0.6, green: 0.4, blue: 0.3)]
        case "agfa":
            base = [Color(red: 0.9, green: 0.6, blue: 0.3), Color(red: 0.3, green: 0.5, blue: 0.6)]
        default:
            base = [Color(red: 0.8, green: 0.8, blue: 0.85), Color(red: 0.4, green: 0.45, blue: 0.55)]
        }
        return LinearGradient(colors: base, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}