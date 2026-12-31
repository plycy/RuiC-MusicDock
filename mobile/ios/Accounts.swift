import SwiftUI
import WebKit

struct Accounts: View {
    @EnvironmentObject private var auth: Authorization
    @State private var activeSite: MusicSite?
    @State private var prompt = false
    @State private var clearing = false
    @State private var revision = 0

    private func lastLogin(_ site: MusicSite) -> String {
        if let status = auth.status(site) { return status }
        if (site.id == "qishui" || site.id == "douyin"),
           let date = UserDefaults.standard.object(forKey:"mdPassportCookieAt") as? Date {
            return "登录态已同步 · "+date.formatted(date:.numeric,time:.shortened)
        }
        guard let date = UserDefaults.standard.object(forKey:site.webKey) as? Date else { return "尚未确认登录" }
        return "上次已登录 · "+date.formatted(date:.numeric,time:.shortened)
    }
    private func clear() {
        clearing = true
        WKWebsiteDataStore.default().removeData(ofTypes:WKWebsiteDataStore.allWebsiteDataTypes(),modifiedSince:.distantPast) {
            for site in MusicSite.all { UserDefaults.standard.removeObject(forKey:site.webKey) }
            UserDefaults.standard.removeObject(forKey:"mdPassportCookie")
            UserDefaults.standard.removeObject(forKey:"mdPassportCookieAt")
            clearing = false
            revision += 1
        }
    }
    var body: some View {
        List {
            Section {
                ForEach(MusicSite.all) { site in
                    NavigationLink {
                        SiteOptions(site:site,activeSite:$activeSite)
                    } label: {
                        VStack(alignment:.leading,spacing:5) {
                            Text(site.name).font(.headline)
                            Text(lastLogin(site)).font(.footnote).foregroundStyle(.secondary)
                        }.padding(.vertical,4)
                    }
                }
                .id(revision)
                if MusicSite.all.isEmpty { Text("未能加载平台配置") }
            } footer: {
                Text("在音乐坞内登录，系统会保存官网允许保留的会话。外部登录由对应 App 或浏览器管理。")
            }
            Section {
                Button("清除站内登录",role:.destructive) { prompt = true }
                if clearing { ProgressView() }
            }
        }
        .disabled(clearing).navigationTitle("账号与登录")
        .confirmationDialog("清除各平台在音乐坞内的网页会话和站点数据？外部 App、浏览器、授权令牌和本地音乐均保留。",isPresented:$prompt,titleVisibility:.visible) {
            Button("清除全部站内登录",role:.destructive,action:clear)
        }
        .fullScreenCover(item:$activeSite,onDismiss:{revision += 1}) { site in
            SiteLogin(site:site)
        }
    }
}

private struct SiteOptions: View {
    @EnvironmentObject private var auth: Authorization
    let site: MusicSite
    @Binding var activeSite: MusicSite?
    @State private var remove = false
    // 2.8.0：汽水登录态说明与账号状态查询
    @State private var accountState: String?
    @State private var checking = false
    var body: some View {
        Form {
            if site.registration != nil {
                Section {
                    Button("授权音乐坞") { Task { await auth.begin(site) } }
                    if let state = auth.status(site) {
                        Text(state)
                        Button("移除本机授权",role:.destructive) { remove = true }
                    }
                }
            }
            if site.id == "qishui" || site.id == "douyin" {
                Section {
                    Text(site.id == "qishui"
                         ? "汽水无独立网页版，账号与抖音互通：在「抖音」行用手机号+验证码登录，登录态自动同步，汽水歌曲即按你的账号权益解析。看广告领免费会员在汽水 App「我的→免费听」内完成，权益按账号共享。"
                         : "汽水音乐的账号即抖音账号：在此登录后，登录态自动同步给汽水音源。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(checking ? "正在检查…" : "检查汽水账号状态") {
                        guard !checking else { return }
                        checking = true
                        Task { accountState = await API.qishuiAccountStatus(); checking = false }
                    }.disabled(checking)
                    if let accountState { Text(accountState).font(.footnote) }
                } header: { Text("汽水登录态") }
            }
            Section {
                if let date = UserDefaults.standard.object(forKey:site.webKey) as? Date {
                    Text("上次已登录 · "+date.formatted(date:.numeric,time:.shortened)).font(.footnote).foregroundStyle(.secondary)
                }
                Button("在音乐坞内登录 / 查看") { activeSite = site }
                Button("打开官方 App 或浏览器") {
                    Task {
                        if !(await auth.openOfficial(site.url)) { activeSite = site }
                    }
                }
            } footer: {
                Text("外部登录不会自动把账号授权给音乐坞。站内登录后，可再次进入官网查看个人内容。")
            }
        }
        .navigationTitle(site.name)
        .confirmationDialog("移除本机令牌？要撤销平台授权，请前往该平台的账号设置。",isPresented:$remove,titleVisibility:.visible) {
            Button("移除",role:.destructive) { auth.remove(site) }
        }
    }
}

@MainActor private final class SiteBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    let site: MusicSite
    let view: WKWebView
    @Published var domain: String
    @Published var status = "正在打开官网…"
    private var generation = 0
    private var ready = false
    private static let script: String = {
        guard let url = Bundle.main.url(forResource:"account-ui",withExtension:"js") else { return "" }
        return (try? String(contentsOf:url,encoding:.utf8)) ?? ""
    }()
    init(_ site: MusicSite) {
        self.site = site
        domain = site.url.host ?? ""
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        view = WKWebView(frame:.zero,configuration:config)
        super.init()
        view.navigationDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url:site.url))
        if site.id == "qishui" || site.id == "douyin" { Passport.sync() }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.targetFrame?.isMainFrame == false { decisionHandler(.allow); return }
        guard let url = action.request.url, site.permits(url) else {
            status = "已阻止站外跳转，可返回后改用官方 App"
            decisionHandler(.cancel); return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { webView.load(action.request) }
            return
        }
        ready = false
        generation += 1
        domain = url.host ?? ""
        status = "正在打开官网…"
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let url = webView.url,site.permits(url) else { return }
        domain = url.host ?? ""
        ready = true
        inspect()
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { status = "加载失败，请刷新或改用系统浏览器" }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        status = "页面加载中断，请刷新"
    }
    func inspect(open: Bool = false) {
        guard ready, let url = view.url,site.permits(url), !Self.script.isEmpty else { return }
        if site.id == "qishui" || site.id == "douyin" { Passport.sync() }
        generation += 1
        let expected = generation
        view.evaluateJavaScript(Self.script+"('\(site.id)',\(open))") { [weak self] value,_ in
            guard let self, self.generation == expected else { return }
            let prefs = UserDefaults.standard
            switch (value as? NSNumber)?.intValue {
            case 1:
                if (prefs.object(forKey:self.site.webKey) as? Date ?? .distantPast).timeIntervalSinceNow < -60 {
                    prefs.set(Date(),forKey:self.site.webKey)
                }
                self.status = (self.site.id == "qishui" || self.site.id == "douyin")
                    ? "官网已登录 · 登录态已同步给汽水解析" : "官网已登录 · 有效期由平台决定"
            case -1:
                prefs.removeObject(forKey:self.site.webKey)
                self.status = "请在官网完成登录 · 可双指缩放"
            default: self.status = "请以官网显示为准 · 可双指缩放"
            }
        }
    }
    func close() {
        generation += 1
        view.stopLoading()
        view.navigationDelegate = nil
    }
}

private struct OfficialPage: UIViewRepresentable {
    let view: WKWebView
    func makeUIView(context: Context) -> WKWebView { view }
    func updateUIView(_ view: WKWebView,context: Context) {}
}

private struct SiteLogin: View {
    @StateObject private var model: SiteBrowser
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    init(site: MusicSite) { _model = StateObject(wrappedValue:SiteBrowser(site)) }
    var body: some View {
        VStack(spacing:6) {
            Text(model.site.name+" · "+model.domain).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.65)
            Text(model.status).font(.caption).foregroundStyle(.secondary)
            OfficialPage(view:model.view)
            HStack {
                Button("返回") { if model.view.canGoBack { model.view.goBack() } else { dismiss() } }
                Spacer()
                Button("官网登录") { model.inspect(open:true) }
                Spacer()
                Button("刷新") { model.view.reload() }
                Spacer()
                Button("完成") { dismiss() }
            }.frame(minHeight:44).padding(.horizontal)
        }
        .padding(.top,8).background(Color.ink).tint(.gold)
        .overlay { if phase != .active { Color.ink.ignoresSafeArea() } }
        .task(id:phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                model.inspect()
                do { try await Task.sleep(nanoseconds:3_000_000_000) } catch { break }
            }
        }
        .onDisappear { model.close() }
    }
}

/// 2.8.0：登录态同步——从 WKWebView 共享 Cookie 存储抽取抖音 passport 会话（需 WebKit，故放 UI 层）
extension Passport {
    static func sync() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let joined = header(cookies.map { ($0.name, $0.value, $0.domain) })
            guard !joined.isEmpty else { return }
            let prefs = UserDefaults.standard
            if prefs.string(forKey: "mdPassportCookie") != joined {
                prefs.set(joined, forKey: "mdPassportCookie")
                prefs.set(Date(), forKey: "mdPassportCookieAt")
            }
        }
    }
}
