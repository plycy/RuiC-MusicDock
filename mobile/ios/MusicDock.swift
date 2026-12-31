import SwiftUI
import UniformTypeIdentifiers

@main
struct MusicDock: App {
    @StateObject private var player = Player()
    @StateObject private var auth = Authorization()
    var body: some Scene {
        WindowGroup {
            Home(p:player)
                .environmentObject(auth)
                .onOpenURL { url in Task { await auth.receive(url) } }
                .preferredColorScheme(.dark)
                .tint(.gold)
        }
    }
}

extension Color {
    static let gold = Color(red:1,green:0.84,blue:0.65)
    static let ice = Color(red:0.66,green:0.82,blue:1)
    static let ink = Color(red:0.03,green:0.035,blue:0.055)
}
extension View {
    func glass(_ r: CGFloat = 24) -> some View {
        background(LinearGradient(colors:[Color(white:0.18),Color(red:0.08,green:0.11,blue:0.17)],startPoint:.topLeading,endPoint:.bottomTrailing),
                   in:RoundedRectangle(cornerRadius:r,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:r,style:.continuous).stroke(.white.opacity(0.16),lineWidth:1))
    }
}

struct Artwork: View {
    let song: Track
    @State private var cover: UIImage?
    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let cover { Image(uiImage:cover).resizable().scaledToFill() }
            else { Image(systemName:"waveform").foregroundColor(.gold) }
        }
        .frame(width:48,height:48).clipShape(RoundedRectangle(cornerRadius:11))
        .task(id:song.id) {
            cover = nil
            let image = await Library.cover(song)
            if !Task.isCancelled { cover = image }
        }
    }
}

private enum Panel: String, Identifiable {
    case settings = "设置", sources = "搜索音源", lyrics = "同步歌词", queue = "播放列表", files = "文件管理", playlist = "导入歌单", folders = "我的歌单"
    var id: String { rawValue }
}
struct Home: View {
    @ObservedObject var p: Player
    @EnvironmentObject private var auth: Authorization
    @Environment(\.scenePhase) private var phase
    @AppStorage("sources") private var sources = 255
    @AppStorage("motion") private var motion = true
    @AppStorage("lossless") private var high = true
    @State private var query = ""
    @State private var link = ""
    @State private var filter = ""
    @State private var sourceFilter = -1
    @State private var dragging: Double?
    @State private var panel: Panel?
    @State private var file: Track?
    @State private var deleting = false
    @State private var picking = false
    @State private var batch = false
    @State private var selected = Set<String>()
    //—— 2.3.0 改进：我的歌单 ——//
    @State private var folderPick = false
    @State private var folderAdd = [Track]()
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var renameFolder: Folder?
    @State private var renameText = ""
    @State private var deleteFolder: Folder?
    //—— 2.7.0：曲库页直接显示歌单胶囊，点开即详情 ——//
    @State private var viewedFolder: Folder?
    @FocusState private var keyboard: Bool

    private var shown: [Track] {
        if p.tab == 1 { return sourceFilter < 0 ? p.results : p.results.filter { $0.source == sourceFilter } }
        if p.tab == 2 { return p.library.filter { filter.isEmpty || ($0.title+" "+$0.artist).localizedCaseInsensitiveContains(filter) } }
        return p.jobs.map(\.item)
    }
    private func symbol(_ name: String, _ label: String, size: CGFloat = 18, _ action: @escaping () -> Void) -> some View {
        Button(action:action) {
            Image(systemName:name).font(.system(size:size,weight:.medium)).frame(width:44,height:44).contentShape(Rectangle())
        }.accessibilityLabel(label)
    }
    func change(_ tab: Int) {
        p.tab = tab; batch = false; selected.removeAll(); keyboard = false
    }
    private func runSearch() { sourceFilter = -1; change(1); p.search(query,mask:sources) }
    private func save(_ song: Track) {
        if let local = p.saved(song) { file = local; panel = .files }
        else { p.enqueue([song]); change(3) }
    }
    private func select(_ song: Track) {
        if selected.contains(song.id) { selected.remove(song.id) } else { selected.insert(song.id) }
    }
    /// 2.3.0 改进：打开歌单面板进入「选择模式」，点歌单即把给定歌曲加入
    private func pick(_ list: [Track]) {
        guard !list.isEmpty else { return }
        folderAdd = list
        folderPick = true
        panel = .folders
    }
    /// 2.3.0 改进：歌单详情——播放全部/单曲播放/移出歌单；已下载歌曲标「已下载」
    @ViewBuilder private func folderDetail(_ folder: Folder, onClose: (() -> Void)? = nil) -> some View {
        let tracks = p.folders.first { $0.id == folder.id }?.tracks ?? folder.tracks
        VStack(spacing:0) {
            HStack(spacing:10) {
                Button {
                    guard !tracks.isEmpty else { return }
                    p.play(tracks,0); panel = nil; onClose?(); change(0)
                } label: {
                    Label("播放全部",systemImage:"play.fill")
                        .font(.subheadline.bold())
                        .foregroundColor(tracks.isEmpty ? .secondary : .ink)
                        .padding(.horizontal,14).padding(.vertical,7)
                        .background(Capsule().fill(tracks.isEmpty ? Color.white.opacity(0.08) : Color.gold))
                }
                .disabled(tracks.isEmpty)
                Spacer()
                Text("\(tracks.count) 首").font(.caption).foregroundColor(.secondary)
                if let onClose {
                    symbol("xmark.circle.fill","关闭",size:20) { onClose() }
                }
            }.padding(.horizontal,16).padding(.vertical,8)
            List {
                ForEach(tracks) { t in
                    HStack(spacing:10) {
                        Button {
                            p.play(tracks,tracks.firstIndex { $0.id == t.id } ?? 0); panel = nil; onClose?(); change(0)
                        } label: {
                            HStack(spacing:10) {
                                Artwork(song:t)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(t.title).font(.subheadline).foregroundColor(.white).lineLimit(1)
                                    Text(t.artist).font(.caption).foregroundColor(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if p.saved(t) != nil {
                                    Text("已下载").font(.caption2.bold()).foregroundColor(.gold)
                                        .padding(.horizontal,6).padding(.vertical,2)
                                        .background(Capsule().fill(Color.gold.opacity(0.15)))
                                } else {
                                    Text(t.label).font(.caption2).foregroundColor(.secondary)
                                }
                            }
                        }
                        symbol("xmark.circle","移出歌单",size:16) { p.removeFromFolder(folder.id,t.id) }
                    }
                }
            }
            .overlay {
                if tracks.isEmpty {
                    Text("歌单是空的——去「搜索」里多选歌曲后点「加入歌单」，长按任意歌曲选「加入歌单」，或在播放页点「收藏到歌单」收藏正在播放的歌")
                        .font(.caption).foregroundColor(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal,24)
                }
            }
        }
    }

    var body: some View {
        VStack(spacing:0) {
            header.padding(.horizontal,16).padding(.vertical,6)
            if p.tab == 0 {
                now
            } else {
                browser
                HStack(spacing:6) {
                    Button { change(0) } label: {
                        HStack {
                            Image(systemName:"waveform").foregroundColor(.gold)
                            Text(p.current.title).foregroundColor(.white).font(.subheadline.bold()).lineLimit(1)
                            Spacer()
                        }.contentShape(Rectangle())
                    }
                    symbol(playIcon,playLabel,p.toggle)
                    symbol("forward.end.fill","下一首") { p.step(1) }
                }.padding(.horizontal,16).background(.white.opacity(0.07))
            }
            bottom
        }
        .foregroundColor(.white)
        .background(Color.ink.ignoresSafeArea())
        .buttonStyle(.plain)
        .sheet(item:$panel) { page in
            NavigationStack {
                panelBody(page).navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { panel = nil } } }
            }.presentationDetents([.medium,.large]).preferredColorScheme(.dark)
                .alert("音乐坞",isPresented:Binding(get:{auth.message != nil},set:{ if !$0 { auth.message = nil } })) {
                    Button("知道了",role:.cancel) {}
                } message: { Text(auth.message ?? "") }
        }
        .sheet(item:$viewedFolder) { folder in
            NavigationStack {
                folderDetail(folder) { viewedFolder = nil }
                    .navigationTitle(folder.name).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement:.confirmationAction) { Button("完成") { viewedFolder = nil } } }
            }.presentationDetents([.medium,.large]).preferredColorScheme(.dark)
        }
        .onAppear {
            // 2.7.0：老用户自动勾选汽水音乐音源（一次性迁移，新用户默认即含）
            if !UserDefaults.standard.bool(forKey:"md270qishui") {
                sources |= 1 << 12
                UserDefaults.standard.set(true,forKey:"md270qishui")
            }
            // 2.8.0：同步抖音 passport 登录态（站内登录过即可被汽水解析继承）
            Passport.sync()
        }
        .onChange(of:auth.message) { value in
            if panel == nil, let value { p.message = value; auth.message = nil }
        }
        .onChange(of:phase) { value in
            if value == .background { p.saveSession() }
        }
        .alert("音乐坞",isPresented:Binding(get:{p.message != nil},set:{ if !$0 { p.message = nil } })) {
            Button("知道了",role:.cancel) {}
        } message: { Text(p.message ?? "") }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.audio,UTType(filenameExtension:"lrc") ?? .plainText],allowsMultipleSelection:true) { result in
            switch result {
            case .success(let urls): p.importFiles(urls); change(3)
            case .failure: p.message = "无法打开文件"
            }
        }
    }
    private var header: some View {
        HStack(spacing:10) {
            Image(systemName:"waveform").font(.headline.bold()).foregroundColor(.ink)
                .frame(width:34,height:34).background(LinearGradient(colors:[.white,.gold],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
            VStack(alignment:.leading,spacing:2) {
                Text("音乐坞").font(.headline).tracking(2)
                Text("MUSICDOCK").font(.system(size:9,weight:.medium)).tracking(1.3).foregroundColor(.secondary)
            }
            Spacer()
            HStack(spacing:0) {
                symbol("slider.horizontal.3","设置") { panel = .settings }
                symbol("text.badge.plus","导入歌单") { panel = .playlist }
                symbol("arrow.down.to.line","下载队列") { change(3) }
            }.glass()
        }
    }
    private var bottom: some View {
        HStack(spacing:0) {
            ForEach(0..<3,id:\.self) { i in
                Button { change(i) } label: {
                    HStack(spacing:6) {
                        Image(systemName:["waveform","magnifyingglass","music.note.list"][i]).foregroundColor(p.tab == i ? .gold : .secondary)
                        Text(["正在播放","搜索","曲库"][i]).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .font(.subheadline.bold()).frame(maxWidth:.infinity,minHeight:44)
                    .background(p.tab == i ? Color.white.opacity(0.15) : .clear,in:Capsule()).contentShape(Capsule())
                }
            }
        }.padding(4).glass(29).padding(.horizontal,16).padding(.vertical,10)
    }
    private var playIcon: String { p.loading ? "stop.fill" : p.playing ? "pause.fill" : "play.fill" }
    private var playLabel: String { p.loading ? "取消加载" : p.playing ? "暂停" : "播放" }
    private var currentLine: Int {
        var low = 0, high = p.verses.count
        let position = Int((p.elapsed+p.lyricShift) * 1000) + 45
        while low < high {
            let mid = (low + high) / 2
            if p.verses[mid].id <= position { low = mid + 1 } else { high = mid }
        }
        return max(0,low-1)
    }
    private var now: some View {
        VStack(spacing:6) {
            Orb(image:p.image,moving:motion && p.playing && phase == .active)
                .frame(maxWidth:.infinity,maxHeight:.infinity).clipped().contentShape(Rectangle())
                .onTapGesture { panel = .lyrics }
            VStack(spacing:5) {
                ForEach(-1...1,id:\.self) { offset in
                    let i = currentLine+offset
                    let line = p.verses.indices.contains(i) ? p.verses[i] : nil
                    Button {
                        if let line { p.seek(Double(line.id)/1000) } else { panel = .lyrics }
                    } label: {
                        Text(offset == 0 && p.loading ? "正在加载…" : line?.text ?? (offset == 0 ? "暂无同步歌词" : " "))
                            .font(offset == 0 ? .title3.bold() : .subheadline)
                            .foregroundColor(offset == 0 ? .white : .secondary)
                            .lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth:.infinity,minHeight:26)
                    }
                }
            }.padding(.horizontal)
            VStack(spacing:4) {
                HStack(spacing:0) {
                    VStack(alignment:.leading,spacing:4) {
                        Text(p.current.title).font(.title3.bold()).lineLimit(1)
                        Text(p.current.artist+"  ·  "+(p.saved(p.current) == nil ? p.current.label : "已下载"))
                            .font(.footnote).foregroundColor(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if p.rate != 1 {
                        Button { p.cycleRate() } label: {
                            Text(String(format:"%.4g×",p.rate)).font(.caption.bold())
                                .padding(.horizontal,7).padding(.vertical,3)
                                .background(Capsule().fill(Color.gold.opacity(0.18)))
                                .foregroundColor(.gold)
                        }.accessibilityLabel("播放倍速，点按切换")
                    }
                    symbol(p.saved(p.current) == nil ? "arrow.down.to.line" : "checkmark","下载或管理") { save(p.current) }.foregroundColor(.gold)
                    Button { pick([p.current]) } label: {
                        HStack(spacing:3) {
                            Image(systemName:"list.badge.plus").font(.system(size:13,weight:.semibold))
                            Text("收藏到歌单").font(.caption.bold())
                        }.padding(.horizontal,9).padding(.vertical,6)
                         .background(Capsule().fill(Color.gold.opacity(0.22)))
                         .foregroundColor(.gold)
                    }.accessibilityLabel("收藏到歌单")
                    symbol("list.bullet","播放列表") { panel = .queue }
                }
                HStack {
                    Text(clock(Int(dragging ?? p.elapsed)))
                    Slider(value:Binding(get:{ min(dragging ?? p.elapsed,max(1,p.duration)) },set:{ dragging = $0 }),
                           in:0...max(1,p.duration),onEditingChanged:{ active in
                        if !active, let value = dragging { p.seek(value); dragging = nil }
                    }).disabled(p.duration <= 0 || p.loading)
                    Text(clock(Int(p.duration)))
                }.font(.caption.monospacedDigit()).foregroundColor(.secondary)
                if p.sleepRemaining > 0 {
                    HStack(spacing:4) {
                        Image(systemName:"moon.zzz.fill").font(.system(size:10))
                        Text(String(format:"定时关闭 %d:%02d",p.sleepRemaining/60,p.sleepRemaining%60)).font(.caption2.monospacedDigit())
                    }.foregroundColor(.gold)
                }
                HStack {
                    symbol(["repeat","repeat.1","shuffle"][p.mode],"播放模式",size:16) { p.mode = (p.mode+1)%3 }.foregroundColor(.gold)
                    Spacer()
                    symbol("backward.end.fill","上一首",size:20) { p.step(-1) }
                    Spacer()
                    symbol(playIcon,playLabel,size:22,p.toggle)
                        .foregroundColor(.ink).padding(6).background(LinearGradient(colors:[.white,.ice],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                    Spacer()
                    symbol("forward.end.fill","下一首",size:20) { p.step(1) }
                    Spacer()
                    symbol("quote.bubble","同步歌词",size:17) { panel = .lyrics }
                }
            }.padding(14).glass(27).padding(.horizontal,16)
        }
    }
    private var browser: some View {
        let tracks = shown
        return VStack(alignment:.leading,spacing:12) {
            Text(["","搜索音乐","本地曲库","下载队列"][p.tab]).font(.title2.bold())
            if p.tab == 1 {
                HStack {
                    Image(systemName:"magnifyingglass").foregroundColor(.ice)
                    TextField("歌曲、歌手或歌单链接",text:$query).focused($keyboard).onSubmit(runSearch).submitLabel(.search)
                    // 2.7.0：一键清除搜索框全部内容
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName:"xmark.circle.fill").font(.system(size:18)).foregroundColor(.secondary)
                                .frame(width:34,height:34).contentShape(Rectangle())
                        }.accessibilityLabel("一键清除")
                    }
                    Button("搜索",action:runSearch).font(.subheadline.bold()).foregroundColor(.ink)
                        .padding(.horizontal,16).frame(height:40).background(Color.gold,in:Capsule())
                }.padding(.leading,14).padding(7).glass(20)
                HStack {
                    Button("音源 \(sources.nonzeroBitCount) ⌄") { panel = .sources }.foregroundColor(.ice)
                    Button(high ? "无损优先" : "标准音质") { high.toggle() }.foregroundColor(.gold)
                    Spacer()
                    Button("导入歌单") { panel = .playlist }
                }.font(.subheadline).padding(.vertical,5)
            }
            if p.tab == 2 {
                HStack(spacing:8) {
                    TextField("筛选曲库",text:$filter).focused($keyboard)
                    // 2.7.0：一键清除筛选内容
                    if !filter.isEmpty {
                        Button { filter = "" } label: {
                            Image(systemName:"xmark.circle.fill").font(.system(size:17)).foregroundColor(.secondary)
                        }.accessibilityLabel("一键清除")
                    }
                }.padding(.horizontal,12).padding(.vertical,11).glass(16)
                // 2.7.0：曲库页直接列出全部歌单，点开即详情
                if !p.folders.isEmpty {
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:8) {
                            ForEach(p.folders) { folder in
                                Button { viewedFolder = folder } label: {
                                    HStack(spacing:5) {
                                        Image(systemName:"music.note.list").font(.caption2)
                                        Text(folder.name).font(.caption.bold()).lineLimit(1)
                                        Text("\(folder.tracks.count)").font(.caption2).opacity(0.7)
                                    }.foregroundColor(.white)
                                     .padding(.horizontal,10).padding(.vertical,7)
                                     .background(Capsule().fill(Color.white.opacity(0.09)))
                                }
                            }
                        }.padding(.vertical,2)
                    }
                }
            }
            HStack {
                if p.tab == 1 && !p.results.isEmpty && !batch {
                    Menu {
                        Button("全部") { sourceFilter = -1 }
                        ForEach(Set(p.results.map(\.source)).sorted(),id:\.self) { i in
                            Button(Track.names[i]) { sourceFilter = i }
                        }
                    } label: {
                        Text((sourceFilter < 0 ? "全部" : Track.names[sourceFilter])+" ▾").font(.caption.bold()).foregroundColor(.ice)
                    }
                }
                Text(summary(tracks.count)).font(.caption).foregroundColor(.secondary).lineLimit(2)
                Spacer()
                if p.tab == 1 && !tracks.isEmpty {
                    if batch {
                        HStack(spacing:12) {
                            Button(selected.isEmpty ? "取消" : "下载所选") {
                                if !selected.isEmpty { p.enqueue(tracks.filter { selected.contains($0.id) }); change(3) }
                                else { batch.toggle() }
                            }
                            if !selected.isEmpty { Button("加入歌单") { pick(Array(tracks.filter { selected.contains($0.id) })) } }
                        }
                    } else {
                        Button("多选") { batch.toggle() }
                    }
                } else if p.tab == 2 {
                    Button("☆ 我的歌单") { folderPick = false; panel = .folders }
                    Button("＋ 导入音频") { picking = true }
                }
                else if p.tab == 3 { Button("清除已结束") { p.clearJobs() } }
            }.font(.subheadline.bold()).foregroundColor(.gold).frame(minHeight:34)
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(tracks.indices,id:\.self) { i in
                        let t = tracks[i]
                        trackRow(t,i,tracks).id(t.id)
                        Divider()
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
        }.padding(.horizontal,16).padding(.top,8).frame(maxHeight:.infinity,alignment:.top)
    }
    private func summary(_ count: Int) -> String {
        if p.tab == 3 { return "\(count) 个任务" }
        if p.tab == 2 { return "\(count) 首 · 离线可听" }
        if batch { return "已选 \(selected.count) 首" }
        if p.pending > 0 { return "\(count) 首 · 还有 \(p.pending) 个源搜索中" }
        if p.errors > 0 { return "\(count) 首 · \(p.errors) 个源未响应" }
        return count == 0 ? "搜索后点歌曲试听" : "\(count) 首"
    }
    private func trackRow(_ t: Track,_ i: Int,_ list: [Track]) -> some View {
        let job = p.jobs.first { $0.id == t.id }
        let saved = p.saved(t) != nil
        let busy = job?.finished == false
        let text = [t.label,t.duration > 0 ? clock(t.duration) : "",t.format,t.artist].filter { !$0.isEmpty }.joined(separator:"  ·  ")
        return HStack(spacing:6) {
            Button {
                if batch { select(t) }
                else if p.tab != 3 || saved {
                    if p.tab == 3 { p.play([t],0) } else { p.play(list,i) }
                    change(0)
                }
            } label: {
                HStack(spacing:12) {
                    Artwork(song:t)
                    VStack(alignment:.leading,spacing:6) {
                        Text(t.title).font(.headline).foregroundColor(p.current.id == t.id || selected.contains(t.id) ? .gold : .white)
                        Text(p.tab == 3 ? job?.message ?? "" : text).font(.caption).foregroundColor(.secondary)
                    }.lineLimit(1)
                    Spacer()
                }.contentShape(Rectangle())
            }
            if batch { symbol(selected.contains(t.id) ? "checkmark.circle.fill" : "circle","选择") { select(t) } }
            else if busy { symbol("stop.fill","取消下载") { p.cancel(t.id) } }
            else { symbol(saved ? "ellipsis" : "arrow.down.to.line",saved ? "文件管理" : "下载") { save(t) }.foregroundColor(.gold) }
        }.padding(.vertical,11)
            .contextMenu { Button { pick([t]) } label: { Label("加入歌单", systemImage: "list.badge.plus") } }
    }
    @ViewBuilder private func panelBody(_ page: Panel) -> some View {
        switch page {
        case .settings:
            Form {
                Toggle("播放时液态球流动",isOn:$motion)
                Toggle("无损优先",isOn:$high)
                Picker("播放倍速",selection:Binding(get:{ p.rate },set:{ p.rate = $0 })) {
                    ForEach(Player.rates,id:\.self) { value in Text(String(format:"%.4g×",value)).tag(value) }
                }
                Picker("定时关闭",selection:Binding(get:{ p.sleepChoice },set:{ p.setSleep(minutes:$0) })) {
                    Text("关").tag(0)
                    Text("15 分钟").tag(15)
                    Text("30 分钟").tag(30)
                    Text("45 分钟").tag(45)
                    Text("60 分钟").tag(60)
                    Text("90 分钟").tag(90)
                }
                Button("搜索音源") { panel = .sources }
                NavigationLink { Accounts() } label: { Label("账号与登录",systemImage:"person.crop.circle") }
                Text("音乐坞 2.8.0\n新增：账号与登录加入「汽水音乐」「抖音」——汽水账号即抖音账号，站内登录抖音后登录态自动同步，汽水歌曲按你的账号权益解析；汽水/抖音页可一键检查账号会员状态。看广告领免费会员在汽水 App「我的→免费听」内完成，权益按账号互通。\n上一版：汽水音乐音源——免费曲匿名播整曲、会员曲自动跨音源切完整版，歌词同步，粘贴汽水分享链接可直解；「曲库」页直接列出全部歌单；搜索框与筛选框一键清除。\n示例曲目首次播放从项目仓库读取。导入和下载的歌曲仅保存在应用内，卸载前请先导出。仅保存有权下载的内容。5sing 使用 HTTP，可在音源设置关闭。").font(.footnote).foregroundColor(.secondary)
            }
        case .sources:
            List([0,1,2,3,4,5,6,7,8,9,12],id:\.self) { i in
                Toggle(Track.names[i],isOn:Binding(get:{ sources & (1<<i) != 0 },set:{ on in
                    let next = on ? sources | (1<<i) : sources & ~(1<<i)
                    if next != 0 { sources = next }
                }))
            }
        case .lyrics:
            VStack(spacing:0) {
                HStack(spacing:12) {
                    Button { p.nudgeLyrics(-1) } label: { Image(systemName:"minus.circle.fill") }
                    Text(String(format:"歌词偏移 %+.1f 秒",p.lyricShift)).font(.caption.monospacedDigit())
                    Button { p.nudgeLyrics(1) } label: { Image(systemName:"plus.circle.fill") }
                    Spacer()
                    Button("归零") { p.lyricShift = 0 }.font(.caption)
                }.foregroundColor(.gold).padding(.horizontal,18).padding(.top,10).padding(.bottom,4)
                Text("歌词出得早按 −，出得晚按 ＋").font(.caption2).foregroundColor(.secondary).padding(.horizontal,18).padding(.bottom,6)
                List(p.verses) { line in
                    Button { p.seek(Double(line.id)/1000); panel = nil } label: {
                        HStack { Text(clock(line.id/1000)).font(.caption.monospacedDigit()); Text(line.text) }
                    }
                }.overlay { if p.verses.isEmpty { Text("暂无同步歌词") } }
            }
        case .queue:
            List(p.queue.indices,id:\.self) { i in
                HStack {
                    Button { p.play(p.queue,i); panel = nil } label: {
                        Text(p.queue[i].title+" · "+p.queue[i].artist).foregroundColor(i == p.index ? .gold : .white)
                    }
                    Spacer()
                    symbol("list.badge.plus","加入歌单",size:16) { pick([p.queue[i]]) }
                }
            }
        case .playlist:
            Form {
                Text("支持网易云、酷我和 QQ 音乐的公开歌单，最多 300 首。")
                TextField("公开歌单链接",text:$link).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("导入") { query = link; panel = nil; runSearch() }.disabled((try? API.detect(link.trimmingCharacters(in:.whitespacesAndNewlines))) == nil)
            }
        case .folders:
            List {
                if folderPick {
                    Section {
                        Text(folderAdd.count == 1
                             ? "把《\(folderAdd[0].title)》· \(folderAdd[0].artist) 加入歌单：点一个歌单名称"
                             : "把 \(folderAdd.count) 首加入歌单：点一个歌单名称")
                            .font(.caption).foregroundColor(.secondary)
                    }
                    Section {
                        ForEach(p.folders) { folder in
                            Button {
                                let added = p.addToFolder(folder.id, folderAdd)
                                let name = folder.name
                                let what = folderAdd.count == 1 ? "《\(folderAdd[0].title)》" : "\(folderAdd.count) 首"
                                folderPick = false; panel = nil
                                let msg = added > 0 ? "已将\(what)加入《\(name)》" : "《\(name)》里已有\(what)"
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { p.message = msg }
                            } label: {
                                HStack {
                                    Text(folder.name).foregroundColor(.white)
                                    Spacer()
                                    Text("\(folder.tracks.count) 首").font(.caption).foregroundColor(.secondary)
                                    Image(systemName:"plus.circle.fill").foregroundColor(.gold)
                                }
                            }
                        }
                        if p.folders.isEmpty {
                            Text("还没有歌单，点下方「＋ 新建歌单并加入」").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    Section {
                        Button("＋ 新建歌单并加入") { newFolderName = ""; showNewFolder = true }
                    }
                } else {
                    Section {
                        ForEach(p.folders) { folder in
                            NavigationLink { folderDetail(folder) } label: {
                                HStack(spacing:10) {
                                    Image(systemName:"music.note.list").foregroundColor(.gold).frame(width:30)
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(folder.name).foregroundColor(.white)
                                        Text("\(folder.tracks.count) 首 · 已下载 \(folder.tracks.filter { p.saved($0) != nil }.count) 首")
                                            .font(.caption2).foregroundColor(.secondary)
                                    }
                                }
                            }
                            .contextMenu {
                                Button("重命名") { renameFolder = folder; renameText = folder.name }
                                Button("删除",role:.destructive) { deleteFolder = folder }
                            }
                        }
                        if p.folders.isEmpty {
                            Text("还没有歌单。点上方「＋ 新建歌单」，建一个自己场景的收藏夹，比如「开车听」「睡前轻音乐」。歌单里的歌曲不用下载：播放时已下载的优先播本地文件，没下载的在线解析。")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    } header: {
                        HStack {
                            Spacer()
                            Button("＋ 新建歌单") { newFolderName = ""; showNewFolder = true }.font(.caption)
                        }
                    }
                }
            }
            .alert("新建歌单",isPresented:$showNewFolder) {
                TextField("歌单名称，如：开车听",text:$newFolderName)
                Button("创建") {
                    if let folder = p.createFolder(newFolderName), folderPick {
                        p.addToFolder(folder.id, folderAdd)
                        let what = folderAdd.count == 1 ? "《\(folderAdd[0].title)》" : "\(folderAdd.count) 首"
                        folderPick = false; panel = nil
                        let msg = "已将\(what)加入《\(folder.name)》"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { p.message = msg }
                    }
                }
                Button("取消",role:.cancel) {}
            }
            .alert("重命名歌单",isPresented:Binding(get:{ renameFolder != nil },set:{ if !$0 { renameFolder = nil } })) {
                TextField("歌单名称",text:$renameText)
                Button("保存") {
                    if let folder = renameFolder { p.renameFolder(folder.id, renameText) }
                    renameFolder = nil
                }
                Button("取消",role:.cancel) { renameFolder = nil }
            }
            .confirmationDialog("删除歌单「\(deleteFolder?.name ?? "")」？只移除歌单里的歌曲引用，已下载的音频文件保留。",
                               isPresented:Binding(get:{ deleteFolder != nil },set:{ if !$0 { deleteFolder = nil } }),
                               titleVisibility:.visible) {
                Button("删除",role:.destructive) {
                    if let folder = deleteFolder { p.deleteFolder(folder.id) }
                    deleteFolder = nil
                }
                Button("取消",role:.cancel) { deleteFolder = nil }
            }
        case .files:
            if let file {
                Form {
                    Section(file.title) {
                        ShareLink(item:Library.file(file)) { Label("导出音频",systemImage:"square.and.arrow.up") }
                        if Library.fm.fileExists(atPath:Library.file(file,"lrc").path) { ShareLink("导出歌词",item:Library.file(file,"lrc")) }
                        if Library.fm.fileExists(atPath:Library.file(file,"jpg").path) { ShareLink("导出封面",item:Library.file(file,"jpg")) }
                    }
                    Button("从曲库删除",role:.destructive) { deleting = true }
                }.confirmationDialog("删除应用内的歌曲和关联文件？",isPresented:$deleting,titleVisibility:.visible) {
                    Button("删除",role:.destructive) { p.remove(file); panel = nil }
                }
            }
        }
    }
}
