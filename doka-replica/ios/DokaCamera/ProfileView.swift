//
//  ProfileView.swift
//  Doka相机
//
//  「我的」：应用信息、功能说明、关于。全功能开放——无需注册、无会员订阅、无广告、无信息流。
//

import SwiftUI

struct ProfileView: View {
    @State private var showAbout = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 16)
                                .fill(LinearGradient(colors: [AppTheme.accent, Color.purple],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 56, height: 56)
                            Image(systemName: "camera.aperture")
                                .font(.system(size: 26))
                                .foregroundColor(.white)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Doka相机")
                                .font(.system(size: 18, weight: .bold))
                            Text("AI构图与人像拍照摄影师")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }

                Section("全功能开放") {
                    featureRow("checkmark.seal", "无需注册", "打开即拍，不创建账号")
                    featureRow("crown", "无会员订阅", "全部功能免费使用")
                    featureRow("megaphone", "无广告", "拍照过程零打扰")
                    featureRow("text.rectangle", "无信息流", "专注拍摄本身")
                }

                Section("功能") {
                    navRow("viewfinder", "AI 构图引导", "三分法 / 对称 / 黄金分割")
                    navRow("camera.filters", "经典胶片滤镜", "富士 · 柯达 · Agfa · 依尔福")
                    navRow("sparkles", "AI 滤镜推荐", "按场景自动推荐")
                    navRow("person.2", "AI 摄影师", "Romy 人像 · Nick 风景")
                    navRow("photo", "相册与水印", "导入、水印、二次构图")
                    navRow("square.stack.3d.up", "底片保存", "原图与滤镜版同时留存")
                }

                Section("关于") {
                    Button { showAbout = true } label: {
                        HStack {
                            Text("关于 Doka相机")
                                .foregroundColor(.primary)
                            Spacer()
                            Image(systemName: "info.circle")
                                .foregroundColor(.secondary)
                        }
                    }
                    HStack {
                        Text("版本")
                        Spacer()
                        Text("2.2.37").foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showAbout) { aboutSheet }
        }
    }

    private func featureRow(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundColor(AppTheme.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15))
                Text(subtitle).font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func navRow(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundColor(.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15))
                Text(subtitle).font(.system(size: 11)).foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var aboutSheet: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Doka相机")
                        .font(.system(size: 24, weight: .bold))
                    Text("一款把 AI 构图引导、经典胶片滤镜与 AI 摄影师装进口袋的拍照应用。全功能开放，无需注册、无会员订阅、无广告、无信息流。")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                    Group {
                        label("构图", "三分法、对称、黄金分割引导线，手动框选主体，自动推荐景别。")
                        label("滤镜", "富士 PROVIA / F Velvia / F CC，柯达 Portra / Gold，Agfa，依尔福黑白，强度 0-100 实时调节。")
                        label("摄影师", "Romy 与人像、Nick 与风景，提供构图、机位与修图建议。")
                        label("底片", "每次拍摄同时保存原图与滤镜版。")
                    }
                }
                .padding(20)
            }
            .navigationTitle("关于")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showAbout = false }
                }
            }
        }
    }

    private func label(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(body).font(.system(size: 13)).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(AppTheme.card, in: RoundedRectangle(cornerRadius: 12))
    }
}