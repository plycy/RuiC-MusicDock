//
//  PhotographerView.swift
//  Doka相机
//
//  AI 摄影师：Romy（人像摄影师）与 Nick（风景摄影师）两个人设，
//  提供构图引导、机位建议与修图风格。
//

import SwiftUI

struct PhotographerView: View {
    @State private var selected: Photographer = .romy
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {

                    // 人设切换
                    HStack(spacing: 12) {
                        ForEach(Photographer.all) { p in
                            personaButton(p)
                        }
                    }

                    // 当前摄影师卡片
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .fill(accentGradient(selected))
                                    .frame(width: 56, height: 56)
                                Text(String(selected.name.prefix(1)))
                                    .font(.system(size: 24, weight: .bold))
                                    .foregroundColor(.white)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(selected.name)
                                    .font(.system(size: 20, weight: .bold))
                                Text(selected.role)
                                    .font(.system(size: 13))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                        }

                        // 问候语
                        Text(selected.greeting)
                            .font(.system(size: 14))
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(accentGradient(selected).opacity(0.15),
                                        in: RoundedRectangle(cornerRadius: 14))

                        // 构图引导
                        tipSection(title: "构图引导", icon: "viewfinder",
                                   tips: selected.compositionTips)
                        // 机位建议
                        tipSection(title: "机位建议", icon: "camera.viewfinder",
                                   tips: selected.cameraPositionTips)
                        // 修图风格
                        VStack(alignment: .leading, spacing: 6) {
                            Label("修图风格", systemImage: "wand.and.stars")
                                .font(.system(size: 15, weight: .semibold))
                            Text(selected.editingStyle)
                                .font(.system(size: 13))
                                .foregroundColor(.secondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(20)
            }
            .navigationTitle("AI 摄影师")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func personaButton(_ p: Photographer) -> some View {
        let active = p.id == selected.id
        return Button {
            selected = p
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(accentGradient(p)).frame(width: 44, height: 44)
                    Text(String(p.name.prefix(1)))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)
                }
                Text("\(p.name)\n\(p.role)")
                    .font(.system(size: 11))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(active ? AnyShapeStyle(accentGradient(p).opacity(0.18))
                               : AnyShapeStyle(AppTheme.card),
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(accentColor(p), lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func tipSection(title: String, icon: String, tips: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.system(size: 15, weight: .semibold))
            ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(accentColor(selected))
                        .font(.system(size: 13))
                    Text(tip)
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func accentGradient(_ p: Photographer) -> LinearGradient {
        let c = accentColor(p)
        return LinearGradient(colors: [c, c.opacity(0.6)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    private func accentColor(_ p: Photographer) -> Color {
        p.id == "romy" ? AppTheme.romyAccent : AppTheme.nickAccent
    }
}