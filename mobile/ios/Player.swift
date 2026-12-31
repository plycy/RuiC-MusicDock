import SwiftUI
import AVFoundation
import MediaPlayer

@MainActor
final class Player: ObservableObject {
    @Published var tab = 0
    @Published var results = [Track]()
    @Published var library = Library.load()
    @Published var jobs = [Job]()
    @Published var pending = 0
    @Published var errors = 0
    @Published var message: String?
    @Published var current = Track.tide
    @Published var queue = [Track.tide]
    @Published var index = 0
    @Published var playing = false
    @Published var loading = false
    @Published var elapsed = 0.0
    @Published var duration = 60.0
    @Published var verses = [Verse]()
    @Published var image: UIImage?
    @Published var mode = 0
    //—— 2.2.0 改进：倍速 / 定时关闭 / 歌词偏移 / 断点续播 ——//
    static let rates: [Double] = [0.5,0.75,1,1.25,1.5,2]
    @Published var rate = 1.0 {
        didSet {
            UserDefaults.standard.set(rate,forKey:"playback.rate")
            if playing { audio.rate = Float(rate) }
        }
    }
    @Published var sleepChoice = 0
    @Published var sleepRemaining = 0
    @Published var lyricShift = UserDefaults.standard.double(forKey:"playback.lyricShift") {
        didSet { UserDefaults.standard.set(lyricShift,forKey:"playback.lyricShift") }
    }
    private struct SessionState: Codable {
        var tracks: [Track]
        var index: Int
        var elapsed: Double
        var mode: Int
    }
    private var sleepTick: Timer?
    private var resumeSeek: Double?
    private var resumeTrackID = ""
    private var saves = 0
    private var interrupted = false
    private let audio = AVPlayer()
    private var requests = [String:Task<Void,Never>]()
    private var searches: Task<Void,Never>?
    private var resolving: Task<Void,Never>?
    private var visuals: Task<Void,Never>?
    private var observer: Any?
    private var end, failure, interruption, route: NSObjectProtocol?
    private var status: NSKeyValueObservation?
    private var generation = 0
    private var active = 0
    private var imports = [String:(URL,URL?)]()
    private var high: Bool { UserDefaults.standard.object(forKey:"lossless") as? Bool ?? true }

    init() {
        let storedRate = UserDefaults.standard.double(forKey:"playback.rate")
        if storedRate >= 0.5, storedRate <= 2 { rate = storedRate }
        if let data = UserDefaults.standard.data(forKey:"playback.resume"),
           let saved = try? JSONDecoder().decode(SessionState.self,from:data),
           saved.tracks.indices.contains(saved.index), saved.elapsed > 3 {
            queue = saved.tracks; index = saved.index; current = saved.tracks[saved.index]
            let length = Double(current.duration)
            elapsed = length > 0 ? min(saved.elapsed,length) : saved.elapsed
            mode = min(2,max(0,saved.mode))
            resumeSeek = elapsed; resumeTrackID = current.id
        }
        updateArt(current)
        observer = audio.addPeriodicTimeObserver(forInterval:CMTime(seconds:0.4,preferredTimescale:600),queue:.main) { [weak self] time in
            Task { @MainActor in
                guard let self, self.playing, time.seconds.isFinite else { return }
                self.elapsed = max(0,time.seconds)
                if self.tab == 0, let d = self.audio.currentItem?.duration.seconds, d.isFinite && d > 0 { self.duration = d }
                self.saves += 1
                if self.saves >= 25 { self.saves = 0; self.saveSession() }
            }
        }
        let center = MPRemoteCommandCenter.shared()
        for (command,action) in [(center.playCommand,0),(center.pauseCommand,1),(center.nextTrackCommand,2),(center.previousTrackCommand,3),(center.togglePlayPauseCommand,4)] {
            command.isEnabled = true
            command.addTarget { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    switch action {
                    case 0: if !self.playing && !self.loading { self.toggle() }
                    case 1: self.pause()
                    case 2: self.step(1)
                    case 3: self.step(-1)
                    default: self.toggle()
                    }
                }
                return .success
            }
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let seconds = e.positionTime
            Task { @MainActor in self?.seek(seconds) }
            return .success
        }
        let nc = NotificationCenter.default
        interruption = nc.addObserver(forName:AVAudioSession.interruptionNotification,object:nil,queue:.main) { [weak self] note in
            Task { @MainActor in
                guard let self, let info = note.userInfo else { return }
                if (info[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                    self.interrupted = self.playing
                    self.pause()
                } else if (info[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue,
                          (info[AVAudioSessionInterruptionOptionKey] as? UInt) == 1,
                          self.interrupted {
                    self.interrupted = false
                    self.start()
                }
            }
        }
        route = nc.addObserver(forName:AVAudioSession.routeChangeNotification,object:nil,queue:.main) { [weak self] note in
            if (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                Task { @MainActor in self?.pause() }
            }
        }
    }
    /// 2.2.0 改进：同一首歌已下载过，播放和下载都走本地文件，不重复下载
    /// 2.3.0 增强：精确 id 匹配之外，按「歌名+歌手」兜底——同一首歌在其他音源下载过也优先播本地
    func saved(_ t: Track) -> Track? { Folders.match(t, in: library) }

    //—— 2.3.0 改进：我的歌单（自建收藏文件夹，歌曲免下载、已下载优先播放）——//
    @Published var folders = Folders.load()
    @discardableResult
    func createFolder(_ name: String) -> Folder? {
        guard let folder = Folders.create(&folders, name) else { message = "请输入歌单名称"; return nil }
        Folders.save(folders)
        message = "已创建歌单《\(folder.name)》"
        return folder
    }
    func renameFolder(_ id: String, _ name: String) {
        Folders.rename(&folders, id, name)
        Folders.save(folders)
    }
    func deleteFolder(_ id: String) {
        Folders.delete(&folders, id)
        Folders.save(folders)
    }
    @discardableResult
    func addToFolder(_ id: String, _ tracks: [Track]) -> Int {
        let added = Folders.add(&folders, id, tracks)
        Folders.save(folders)
        return added
    }
    func removeFromFolder(_ folderID: String, _ trackID: String) {
        Folders.remove(&folders, folderID, trackID)
        Folders.save(folders)
    }

    //—— 2.4.0 改进：会员试听突破——自动跨音源切换完整版 ——//
    /// 探测音频流实际时长（只取媒体头，最长等 8 秒）；探测不出返回 nil，按原样播放
    static func probeDuration(_ url: URL, limit: UInt64 = 8_000_000_000) async -> Double? {
        let asset = AVURLAsset(url: url)
        return await withTaskGroup(of: Double?.self) { group in
            group.addTask { try? await asset.load(.duration).seconds }
            group.addTask { try? await Task.sleep(nanoseconds: limit); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? nil
        }
    }
    /// 到酷我/QQ/网易/5sing 搜同名歌，逐个解析并探测时长，返回第一个完整版（Track+URL）
    func fullVersion(of t: Track, _ high: Bool) async -> (Track, URL)? {
        let keyword = [t.title, t.artist].filter { !$0.isEmpty }.joined(separator: " ")
        guard !keyword.isEmpty else { return nil }
        for src in [1, 9, 0, 12, 2].filter({ $0 != t.source }) {
            guard let found = try? await API.search(src, keyword, high) else { continue }
            for cand in found.prefix(8) where API.plausible(cand, against: t) {
                if Task.isCancelled { return nil }
                guard let url = try? await API.resolve(cand, high) else { continue }
                if t.duration >= 30, let dur = await Self.probeDuration(url), dur > 5, dur < Double(t.duration) * 0.8 { continue }
                return (cand, url)
            }
        }
        return nil
    }

    func search(_ text: String, mask: Int) {
        let word = text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !word.isEmpty else { message = "请输入歌曲、歌手或公开歌单链接"; return }
        let lower = word.lowercased()
        let ids: [Int]
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            // 2.7.0：汽水分享链接（短链/完整链）路由到汽水音源直解
            ids = (lower.contains("qishui.douyin.com") || lower.contains("music.douyin.com/qishui")) ? [12] : [9]
        } else {
            ids = (0..<13).filter { mask & (1 << $0) != 0 }
        }
        guard !ids.isEmpty else { message = "至少选择一个音源"; return }
        searches?.cancel()
        results = []; pending = ids.count; errors = 0; tab = 1
        let lossless = high
        searches = Task {
            await withTaskGroup(of: [Track]?.self) { group in
                var remaining = ids.makeIterator()

                for _ in 0..<min(4,ids.count) {
                    if let id = remaining.next() { group.addTask { try? await API.search(id,word,lossless) } }
                }
                for await tracks in group {
                    if Task.isCancelled { group.cancelAll(); return }
                    if let tracks { results += tracks } else { errors += 1 }
                    pending -= 1
                    if let id = remaining.next() { group.addTask { try? await API.search(id,word,lossless) } }
                }
            }
        }
    }
    func enqueue(_ tracks: [Track]) {
        for item in tracks where saved(item) == nil {
            if let i = jobs.firstIndex(where: { $0.id == item.id }) {
                if !jobs[i].finished { continue }
                jobs.remove(at:i)
            }
            jobs.append(Job(item:item))
        }
        pump()
    }
    func importFiles(_ urls: [URL]) {
        var tracks = [Track]()
        for u in urls where u.pathExtension.lowercased() != "lrc" {
            let name = u.deletingPathExtension().lastPathComponent
            let sibling = urls.first { $0.pathExtension.lowercased() == "lrc" && $0.deletingPathExtension().lastPathComponent == name }
            let item = Track(source:10,sid:UUID().uuidString,title:name,artist:"本地音乐")
            imports[item.id] = (u,sibling)
            tracks.append(item)
        }
        if tracks.isEmpty { message = "请选择音频文件，可同时选同名 LRC"; return }
        enqueue(tracks)
    }
    func cancel(_ id: String) {
        if let task = requests[id] { task.cancel() }
        else if let i = jobs.firstIndex(where: { $0.id == id }) {
            jobs[i].finished = true; jobs[i].message = "已取消"
        }
    }
    func clearJobs() {
        for job in jobs where job.finished { imports[job.id] = nil }
        jobs.removeAll { $0.finished }
    }
    /// 2.4.0：下载遇到会员试听片段（时长不足元数据八成被丢弃）时，自动到其他音源搜同名歌重下完整版
    private func storeWithFallback(_ item: Track, high: Bool, local: URL?, lrc: URL?,
                                   progress: @escaping @Sendable (String) -> Void) async throws -> Track {
        do {
            return try await Library.store(item, high: high, source: local, lrc: lrc, progress: progress)
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            guard local == nil, let alt = await fullVersion(of: item, high) else { throw error }
            progress("主源仅试听，改从\(alt.0.label)下载完整版")
            return try await Library.store(alt.0, high: high, source: nil, lrc: lrc, progress: progress)
        }
    }
    private func pump() {
        for job in jobs where !job.finished && requests[job.id] == nil {
            if active >= 2 { break }
            let id = job.id, local = imports[id], lossless = high
            active += 1
            requests[id] = Task {
                var note = "已存入曲库"
                do {
                    let track = try await storeWithFallback(job.item, high: lossless, local: local?.0, lrc: local?.1) { [weak self] text in
                        Task { @MainActor in
                            guard let self, let i = self.jobs.firstIndex(where: { $0.id == id && !$0.finished }) else { return }
                            self.jobs[i].message = text
                        }
                    }
                    library.insert(track,at:0)
                    imports[id] = nil
                } catch {
                    note = Task.isCancelled ? "已取消" : (error as? URLError)?.code == .dataLengthExceedsMaximum ? "仅试听片段，已丢弃" : "保存失败，请检查音源和格式"
                }
                if let i = jobs.firstIndex(where: { $0.id == id }) {
                    jobs[i].message = note
                    jobs[i].finished = true
                }
                active -= 1
                requests[id] = nil
                pump()
            }
        }
    }
    func remove(_ t: Track) {
        guard let local = saved(t) else { return }
        if local.id == current.id {
            pause(); reset()
            current = .tide; index = 0; queue = [.tide]; elapsed = 0; duration = 60
            updateArt(current)
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        } else {
            queue.removeAll { $0.id == local.id }
            index = queue.firstIndex(where: { $0.id == current.id }) ?? 0
        }
        library.removeAll { $0.id == local.id }
        jobs.removeAll { $0.id == local.id }
        Library.remove(local)
    }
    private func reset() {
        generation += 1
        resolving?.cancel()
        status = nil
        if let end { NotificationCenter.default.removeObserver(end) }
        if let failure { NotificationCenter.default.removeObserver(failure) }
        audio.pause(); audio.replaceCurrentItem(with:nil)
        playing = false; loading = false
    }
    private func updateArt(_ t: Track) {
        visuals?.cancel()
        image = nil; verses = []
        visuals = Task {
            async let words = Library.lyrics(t)
            let cover = await Library.cover(t)
            guard !Task.isCancelled else { return }
            image = cover
            let lines = await words
            if !Task.isCancelled { verses = Verse.parse(lines) }
        }
    }
    func play(_ list: [Track], _ i: Int) {
        guard list.indices.contains(i) else { return }
        reset()
        queue = list; index = i; elapsed = 0; loading = true
        let ticket = generation, item = saved(list[i]) ?? list[i], lossless = high
        current = item; duration = Double(item.duration); updateArt(item)
        if resumeTrackID != item.id { resumeSeek = nil }
        resolving = Task {
            do {
                let location: URL
                if item.file.isEmpty {
                    var picked: URL
                    do { picked = try await API.resolve(item, lossless) }
                    catch {
                        // 2.6.0：主源解析失败（如 QQ 会员锁定空 purl、酷我全通道拒收）——同样跨源找完整版
                        guard [0, 1, 2, 9, 12].contains(item.source), let alt = await fullVersion(of: item, lossless) else { throw error }
                        picked = alt.1
                        message = "主源不可用，已从\(alt.0.label)切换完整版"
                    }
                    // 2.4.0：主源给出会员试听片段（实际时长不足元数据八成）时，自动切其他音源的完整版
                    if [0, 1, 2, 9, 12].contains(item.source), item.duration >= 30,
                       let dur = await Self.probeDuration(picked), dur > 5, dur < Double(item.duration) * 0.8,
                       let alt = await fullVersion(of: item, lossless) {
                        picked = alt.1
                        message = "会员试听受限，已从\(alt.0.label)切换完整版"
                    }
                    location = picked
                } else { location = Library.file(item) }
                guard !Task.isCancelled, ticket == generation else { return }
                let media = AVPlayerItem(url:location)
                let nc = NotificationCenter.default
                end = nc.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:media,queue:.main) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.generation == ticket else { return }
                        if self.mode == 1 { self.seek(0); self.start() }
                        else { self.step(1) }
                    }
                }
                failure = nc.addObserver(forName:.AVPlayerItemFailedToPlayToEndTime,object:media,queue:.main) { [weak self] _ in
                    Task { @MainActor in self?.failed(ticket) }
                }
                status = media.observe(\.status,options:[.new,.initial]) { [weak self] item,_ in
                    let value = item.status
                    Task { @MainActor in
                        guard let self, ticket == self.generation else { return }
                        if value == .readyToPlay && self.loading { self.start() }
                        if value == .failed { self.failed(ticket) }
                    }
                }
                audio.replaceCurrentItem(with:media)
            } catch { failed(ticket) }
        }
    }
    private func failed(_ ticket: Int) {
        guard generation == ticket else { return }
        reset(); message = "暂时无法播放，请检查网络或更换音源"
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
    func step(_ delta: Int) {
        guard !queue.isEmpty else { return }
        let offset = mode == 2 && queue.count > 1 ? Int.random(in:1..<queue.count) : delta
        play(queue,(index+offset+queue.count)%queue.count)
        saveSession()
    }
    func pause() {
        if loading { reset() }
        else { audio.pause(); playing = false }
        saveSession()
        publish()
    }
    private func start() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback,mode:.default)
            try session.setActive(true)
            if let d = audio.currentItem?.duration.seconds, d.isFinite && d>0 { duration = d }
            if let position = resumeSeek, resumeTrackID == current.id, position > 1, audio.currentItem != nil {
                resumeSeek = nil
                loading = false
                elapsed = position
                audio.currentItem?.seek(to:CMTime(seconds:position,preferredTimescale:600)) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.audio.play(); self.audio.rate = Float(self.rate)
                        self.playing = true; self.publish()
                    }
                }
                return
            }
            audio.play(); audio.rate = Float(rate); playing = true; loading = false
            publish()
        } catch { failed(generation) }
    }
    func toggle() {
        if loading || playing { pause() }
        else if audio.currentItem != nil { start() }
        else { play(queue,index) }
    }
    func seek(_ seconds: Double) {
        guard audio.currentItem != nil else { message = "请先播放歌曲"; return }
        elapsed = min(max(0,seconds),max(duration,0))
        audio.seek(to:CMTime(seconds:elapsed,preferredTimescale:600))
        publish()
    }
    func saveSession() {
        guard !queue.isEmpty, queue.indices.contains(index) else { return }
        let state = SessionState(tracks:queue,index:index,elapsed:elapsed,mode:mode)
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data,forKey:"playback.resume") }
    }
    func setSleep(minutes: Int) {
        sleepChoice = minutes
        sleepTick?.invalidate(); sleepTick = nil
        sleepRemaining = max(0,minutes)*60
        guard minutes > 0 else { return }
        let tick = Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                self.sleepRemaining = max(0,self.sleepRemaining-1)
                guard self.sleepRemaining == 0 else { return }
                timer.invalidate(); self.sleepTick = nil; self.sleepChoice = 0
                self.pause()
            }
        }
        RunLoop.main.add(tick,forMode:.common)
        sleepTick = tick
    }
    func nudgeLyrics(_ tenths: Int) {
        lyricShift = min(5,max(-5,((lyricShift*10)+Double(tenths)).rounded()/10))
    }
    func cycleRate() {
        rate = Self.rates.first { $0 > rate+0.001 } ?? Self.rates[0]
    }
    private func publish() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle:current.title,MPMediaItemPropertyArtist:current.artist,
            MPMediaItemPropertyPlaybackDuration:duration,MPNowPlayingInfoPropertyElapsedPlaybackTime:elapsed,
            MPNowPlayingInfoPropertyPlaybackRate:playing ? rate : 0.0
        ]
    }
}
