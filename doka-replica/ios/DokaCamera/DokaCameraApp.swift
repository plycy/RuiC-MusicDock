//
//  DokaCameraApp.swift
//  Doka相机
//
//  应用入口：底部三个标签（相机 / 相册 / 我的），启动直达拍摄界面，中文界面。
//  全功能开放：无需注册、无会员订阅、无广告、无信息流。
//

import SwiftUI

@main
struct DokaCameraApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    /// 启动直达拍摄界面
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            CameraView()
                .tabItem {
                    Label("相机", systemImage: "camera")
                }
                .tag(0)

            AlbumView()
                .tabItem {
                    Label("相册", systemImage: "photo.on.rectangle")
                }
                .tag(1)

            ProfileView()
                .tabItem {
                    Label("我的", systemImage: "person.crop.circle")
                }
                .tag(2)
        }
        .accentColor(AppTheme.accent)
        .onAppear {
            // 中文界面：强制中文本地化（应用内界面文案均为中文）
            UserDefaults.standard.set(true, forKey: "doka.chineseUI")
        }
    }
}