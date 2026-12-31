import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

typealias Object = [String:Any]

extension Dictionary where Key == String, Value == Any {
    func str(_ keys: String...) -> String {
        for k in keys {
            if let s = self[k] as? String, !s.isEmpty { return s }
            if let n = self[k] as? NSNumber { return n.stringValue }
        }
        return ""
    }
    func obj(_ key: String) -> Object { self[key] as? Object ?? [:] }
    func rows(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
    func names(_ key: String) -> String { rows(key).map { $0.str("name") }.joined(separator: " / ") }
}

func clean(_ s: String) -> String {
    s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#039;", with: "'")
        .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "\\u0026", with: "&")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

func clock(_ sec: Int) -> String { String(format: "%d:%02d", max(0,sec)/60,max(0,sec)%60) }
func seconds(_ s: String) -> Int {
    let v = s.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
    return v.isFinite && v > 0 && v < 10_000_000 ? Int(v) : 0
}
func encoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_.~"))) ?? ""
}

struct Track: Identifiable, Codable, Hashable {
    static let names = ["网易云","酷我","5sing","Audius","ccMixter","维基共享","Jamendo","FMA","互联网档案馆","QQ 音乐","本地","示例","汽水音乐"]
    let source: Int
    let sid: String
    var title: String
    var artist: String
    var duration = 0
    var cover = ""
    var link = ""
    var format = ""
    var file = ""
    var id: String { "\(source)-\(sid)" }
    var label: String { Self.names[source] }
    static let tide = Track(source: 11, sid: "tide", title: "潮汐来信", artist: "MusicDock", duration: 60,
        link: "https://raw.githubusercontent.com/HRuiCcc/RuiC-MusicDock/8d96ec794bc572bf80e8efccb98e344bb28c8be0/web/tide.mp3", format: "MP3")
}

struct Verse: Identifiable {
    var id: Int
    var text: String
    static func parse(_ lrc: String) -> [Verse] {
        let pattern = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
        let offset = lrc.range(of: #"(?i)\[offset:\s*[+-]?\d+\]"#, options: .regularExpression)
            .flatMap { Int(lrc[$0].dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces)) } ?? 0
        var entries: [Int:String] = [:]
        for raw in lrc.components(separatedBy: .newlines) {
            let span = NSRange(raw.startIndex..., in: raw)
            let words = pattern.stringByReplacingMatches(in: raw, range: span, withTemplate: "")
                .trimmingCharacters(in: .whitespaces)
            if words.isEmpty { continue }
            for match in pattern.matches(in: raw, range: span) {
                func part(_ i: Int) -> String { Range(match.range(at: i), in: raw).map { String(raw[$0]) } ?? "0" }
                let ms = (Int(part(1)) ?? 0)*60000 + (Int(part(2)) ?? 0)*1000
                let key = max(0, ms + (Int((part(3)+"000").prefix(3)) ?? 0) - max(-86400000,min(86400000,offset)))
                if let prev = entries[key], prev != words { entries[key] = prev + " / " + words }
                else { entries[key] = words }
            }
        }
        return entries.keys.sorted().map { Verse(id: $0, text: entries[$0]!) }
    }
}

enum API {
    static let net = "https://music.163.com/api/"
    static let five = "http://mobileapi.5sing.kugou.com/song/"
    static let jam = "https://www.jamendo.com/api/"
    static let archive = "https://archive.org/"
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 24
        c.httpMaximumConnectionsPerHost = 3
        c.urlCache = nil
        return URLSession(configuration: c)
    }()
    static func url(_ s: String) throws -> URL {
        let https = s.hasPrefix("http://") ? "https://" + String(s.dropFirst(7)) : s
        guard let u = URL(string: https), u.scheme == "https", u.host != nil, u.user == nil else { throw URLError(.badURL) }
        return u
    }
    static func bytes(_ s: String, _ form: String? = nil) async throws -> Data {
        let address: URL
        if s.hasPrefix(five) || s.hasPrefix("http://search.5sing.kugou.com/") {
            guard let u = URL(string: s) else { throw URLError(.badURL) }
            address = u
        } else { address = try url(s) }
        var r = URLRequest(url: address)
        if address.host == "ccmixter.org" { r.timeoutInterval = 24 }
        r.setValue("MusicDock/2.1 (https://github.com/HRuiCcc/RuiC-MusicDock)", forHTTPHeaderField: "User-Agent")
        if let body = form {
            r.httpMethod = "POST"
            r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(body.utf8)
        }
        let refs = ["music.163.com":"https://music.163.com/","search.kuwo.cn":"https://www.kuwo.cn/",
                    "search.5sing.kugou.com":"http://5sing.kugou.com/","c.y.qq.com":"https://y.qq.com/",
                    "u.y.qq.com":"https://y.qq.com/","ccmixter.org":"https://ccmixter.org/","freemusicarchive.org":"https://freemusicarchive.org/"]
        if let ref = refs[address.host ?? ""] { r.setValue(ref, forHTTPHeaderField: "Referer") }
        if address.host == "mobi.kuwo.cn" || address.host == "nmobi.kuwo.cn" { r.setValue("okhttp/3.10.0", forHTTPHeaderField: "User-Agent") }
        #if canImport(CryptoKit)
        if s.hasPrefix(jam) {
            let nonce = "0.\(UInt64.random(in: 1...UInt64.max))"
            let hash = Insecure.SHA1.hash(data: Data((address.path+nonce).utf8)).map { String(format: "%02x",$0) }.joined()
            r.setValue("$\(hash)*\(nonce)~", forHTTPHeaderField: "x-jam-call")
            r.setValue("4rkl5f", forHTTPHeaderField: "x-jam-version")
            r.setValue("XMLHttpRequest", forHTTPHeaderField: "x-requested-with")
            r.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            r.setValue("https://www.jamendo.com/search", forHTTPHeaderField: "Referer")
        }
        #endif
        let (data,response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4*1024*1024 else { throw URLError(.badServerResponse) }
        return data
    }
    static func json(_ data: Data) throws -> Any {
        if let value = try? JSONSerialization.jsonObject(with: data) { return value }
        // Kuwo also sends single-quoted JSON with escaped apostrophes.
        var out = "", inside = false, escaped = false
        for ch in String(decoding: data, as: UTF8.self) {
            if escaped {
                if ch != "'" && ch != "&" { out.append("\\") }
                out.append(ch); escaped = false
            } else if ch == "\\" && inside { escaped = true }
            else if ch == "'" { out.append("\""); inside.toggle() }
            else if ch == "\"" && inside { out += "\\\"" }
            else { out.append(ch) }
        }
        return try JSONSerialization.jsonObject(with: Data(out.utf8))
    }
    static func get(_ s: String, _ form: String? = nil) async throws -> Object {
        try await json(bytes(s,form)) as? Object ?? [:]
    }
    static func array(_ s: String) async throws -> [Object] {
        try await json(bytes(s)) as? [Object] ?? []
    }
    static func fma(_ data: Data) -> [Object] {
        String(decoding: data, as: UTF8.self).components(separatedBy: "data-track-info='").dropFirst().compactMap { part in
            guard let end = part.firstIndex(of: "'") else { return nil }
            let text = part[..<end].replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#039;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
            return try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? Object
        }
    }
    static func parse(_ source: Int, _ rows: [Object], _ high: Bool) -> [Track] {
        var seen = Set<String>()
        return rows.prefix(300).compactMap { r -> Track? in
            var id = r.str("id"), name = r.str("name","title"), artist = "", cover = "", link = "", format = ""
            var sec = seconds(r.str("duration"))
            switch source {
            case 0:
                artist = r.names(r["ar"] != nil ? "ar" : "artists")
                sec = seconds(r.str("dt","duration")) / 1000
                cover = r.obj(r["al"] != nil ? "al" : "album").str("picUrl")
                if !cover.isEmpty && !cover.contains("?") { cover += "?param=240y240" }
            case 1:
                id = r.str("DC_TARGETID","MUSICRID","rid","musicrid").replacingOccurrences(of: "MUSIC_", with: "")
                name = r.str("SONGNAME","NAME","name"); artist = r.str("ARTIST","artist")
                sec = seconds(r.str("DURATION","duration")); cover = r.str("web_albumpic_short","PICPATH","pic","albumpic")
                if !cover.isEmpty && !cover.hasPrefix("http") { cover = "https://img1.kuwo.cn/star/albumcover/" + cover }
            case 2:
                guard !r.str("songId").isEmpty else { return nil }
                id = r.str("songId")+":"+(r.str("typeEname").isEmpty ? "yc" : r.str("typeEname"))
                name = r.str("songName"); artist = r.str("singer")
            case 3:
                guard r["is_streamable"] as? Bool != false else { return nil }
                artist = r.obj("user").str("name"); cover = r.obj("artwork").str("150x150","480x480")
                link = "https://api.audius.co/v1/tracks/\(encoded(id))/stream?app_name=MusicDock"
            case 4:
                id = r.str("upload_id"); name = r.str("upload_name"); artist = r.str("user_name")
                for f in r.rows("files") {
                    let info = f.obj("file_format_info")
                    let ext = info.str("default-ext").isEmpty ? (f.str("file_name") as NSString).pathExtension : info.str("default-ext")
                    guard ["mp3","flac","m4a","wav"].contains(ext), f.str("download_url").hasPrefix("http") else { continue }
                    format = ext.uppercased(); link = f.str("download_url"); sec = seconds(info.str("ps"))
                    if ext == (high ? "flac" : "mp3") { break }
                }
                if link.isEmpty { return nil }
            case 5:
                guard let info = r.rows("imageinfo").first, info.str("mime").hasPrefix("audio/") else { return nil }
                link = info.str("url"); id = r.str("pageid")
                artist = info.obj("extmetadata").obj("Artist").str("value")
                format = (link as NSString).pathExtension.uppercased()
                guard ["MP3","WAV","FLAC","M4A","AIFF","AAC"].contains(format) else { return nil }
                name = (name as NSString).deletingPathExtension.replacingOccurrences(of: "File:", with: "").replacingOccurrences(of: "_", with: " ")
            case 6:
                artist = r.obj("artist").str("name"); cover = r.obj("cover").obj("small").str("size150","size200")
            case 7:
                artist = r.str("artistName"); link = r.str("url")
                guard link.hasPrefix("https://freemusicarchive.org/") else { return nil }
            case 9:
                id = r.str("songmid"); name = r.str("songname","name"); artist = r.names("singer"); sec = seconds(r.str("interval"))
                if !r.str("albummid").isEmpty { cover = "https://y.gtimg.cn/music/photo_new/T002R300x300M000\(r.str("albummid")).jpg" }
            case 12:
                // 2.7.0：汽水音乐——火山引擎车机通道（item_id/title/author_info.name/cover_url/duration 秒）
                id = r.str("item_id"); name = r.str("title")
                artist = r.obj("author_info").str("name")
                cover = r.str("cover_url"); sec = seconds(r.str("duration"))
            default: return nil
            }
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            return Track(source: source, sid: id, title: clean(name.isEmpty ? "未知曲目" : name),
                         artist: clean(artist.isEmpty ? Track.names[source] : artist), duration: sec, cover: cover, link: link, format: format)
        }
    }

    static func search(_ src: Int, _ keyword: String, _ high: Bool) async throws -> [Track] {
        let q = encoded(keyword)
        let rows: [Object]
        switch src {
        case 0: rows = try await get(net+"cloudsearch/pc","s=\(q)&type=1&limit=20&offset=0").obj("result").rows("songs")
        case 1: rows = try await get("https://search.kuwo.cn/r.s?all=\(q)&ft=music&itemset=web_2013&client=kt&pn=0&rn=20&rformat=json&encoding=utf8").rows("abslist")
        case 2: rows = try await get("http://search.5sing.kugou.com/home/json?keyword=\(q)&sort=1&page=1&filter=0&type=0").rows("list")
        case 3: rows = try await get("https://api.audius.co/v1/tracks/search?query=\(q)&limit=20&app_name=MusicDock").rows("data")
        case 4: rows = try await array("https://ccmixter.org/api/query?f=json&search=\(q)&limit=5")
        case 5:
            let res = try await get("https://commons.wikimedia.org/w/api.php?action=query&format=json&generator=search&gsrsearch=filetype%3Aaudio%20\(q)&gsrnamespace=6&gsrlimit=20&prop=imageinfo&iiprop=url%7Cmime%7Cextmetadata&iiextmetadatafilter=Artist")
            if res["error"] != nil { throw URLError(.badServerResponse) }
            rows = res.obj("query").obj("pages").values.compactMap { $0 as? Object }
        case 6: rows = try await array(jam+"search?query=\(q)&type=track&limit=20&identities=www&offset=0")
        case 7: rows = try await fma(bytes("https://freemusicarchive.org/search?quicksearch=\(q)&pageSize=20&page=1"))
        case 8:
            let word = keyword.filter { $0.isLetter || $0.isNumber || $0 == " " }
            let query = encoded("title:(\(word)) AND mediatype:audio AND collection:(netlabels OR audio_music OR etree OR opensource_audio)")
            let docs = try await get(archive+"advancedsearch.php?q=\(query)&fl%5B%5D=identifier&rows=3&output=json&sort%5B%5D=downloads%20desc").obj("response").rows("docs")
            var items: [Track] = []
            for doc in docs.prefix(3) {
                let key = encoded(doc.str("identifier"))
                let data = try await get(archive+"metadata/"+key)
                var best: [String:Track] = [:]
                for file in data.rows("files") {
                    let name = file.str("name")
                    let ext = (name as NSString).pathExtension.lowercased()
                    let stem = (name as NSString).deletingPathExtension
                    guard ["mp3","flac","wav"].contains(ext), !stem.hasSuffix("_sample"), !stem.hasSuffix("_preview"),
                          best[stem] == nil || ext == (high ? "flac" : "mp3") else { continue }
                    let path = key+"/"+encoded(name).replacingOccurrences(of: "%2F", with: "/")
                    best[stem] = Track(source: 8, sid: path, title: file.str("title").isEmpty ? stem : file.str("title"),
                        artist: data.obj("metadata").str("creator"), duration: seconds(file.str("length")),
                        cover: archive+"services/img/"+key, link: archive+"download/"+path, format: ext.uppercased())
                }
                items += best.keys.sorted().compactMap { best[$0] }
                if items.count >= 20 { break }
            }
            return Array(items.prefix(20))
        case 9: rows = try await get("https://c.y.qq.com/soso/fcgi-bin/client_search_cp?format=json&w=\(q)&p=1&n=20").obj("data").obj("song").rows("list")
        case 12:
            // 2.7.0：汽水音乐——粘贴分享短链/完整链接时跟随重定向取 track_id 直解；关键词走火山引擎车机搜索（匿名）
            let lower = keyword.lowercased()
            if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
                let (_, resp) = try await session.data(for: URLRequest(url: try url(keyword)))
                let final = resp.url?.absoluteString ?? keyword
                var tid = ""
                if let r = final.range(of: "track_id=") { tid = String(final[r.upperBound...].prefix(while: { $0.isNumber })) }
                if tid.isEmpty { tid = String(keyword.filter { $0.isNumber }.prefix(19)) }
                guard !tid.isEmpty else { throw URLError(.badURL) }
                let det = try await get("https://api-vehicle.volcengine.com/v2/custom/contents?sources=qishui&need_author=true&need_ugc=true&item_ids=" + tid)
                let row = det.obj("data").rows("list").first ?? [:]
                guard !row.str("item_id").isEmpty else { throw URLError(.resourceUnavailable) }
                return parse(12, [row], high)
            }
            let res = try await get("https://api-vehicle.volcengine.com/v2/search/type?keyword=\(q)&search_type=music&limit=20&search_source=qishui")
            rows = res.obj("data").rows("list").filter { $0.str("media_type").isEmpty || $0.str("media_type") == "music" }
        default: return try await playlist(keyword)
        }
        return parse(src,rows,high)
    }

    /// 2.4.0：跨源完整版兜底的候选过滤——排除同曲同源；双方时长已知且相差超 10 秒则跳过；任一方时长未知则放行
    static func plausible(_ cand: Track, against t: Track) -> Bool {
        guard cand.source != t.source, cand.id != t.id else { return false }
        if t.duration > 0, cand.duration > 0, abs(cand.duration - t.duration) > 10 { return false }
        return true
    }
    static func detect(_ link: String) throws -> (Int,String) {
        guard let u = URLComponents(string: link), ["http","https"].contains(u.scheme ?? ""),
              u.user == nil, u.port == nil, let host = u.host?.lowercased() else { throw URLError(.badURL) }
        let src: Int, arg: String, path: String
        switch host {
        case "music.163.com","y.music.163.com": (src,arg,path) = (0,"id","playlist")
        case "www.kuwo.cn","kuwo.cn","m.kuwo.cn": (src,arg,path) = (1,"pid","playlist_detail")
        case "y.qq.com": (src,arg,path) = (9,"disstid","playlist")
        default: throw URLError(.badURL)
        }
        let route = u.fragment.flatMap { URLComponents(string: $0) } ?? u
        let parts = route.path.split(separator: "/").map(String.init)
        let index = parts.firstIndex(of: path)
        if src == 0 && index == nil { throw URLError(.badURL) }
        var id = route.queryItems?.first(where: { $0.name == arg })?.value ?? ""
        if id.isEmpty, let i = index, parts.indices.contains(i+1) { id = parts[i+1] }
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw URLError(.badURL) }
        return (src,id)
    }
    static func playlist(_ link: String) async throws -> [Track] {
        let (src,id) = try detect(link)
        if src == 0 {
            let p = try await get(net+"v6/playlist/detail?id=\(id)&n=300&s=0").obj("playlist")
            var rows = p.rows("tracks")
            let ids = p.rows("trackIds").prefix(300).map { $0.str("id") }
            if ids.count > rows.count, let more = try? await get(net+"song/detail","ids="+encoded("["+ids.joined(separator: ",")+"]")).rows("songs"), more.count > rows.count { rows = more }
            return parse(0,rows,false)
        }
        if src == 1 {
            let p = try await get("https://m.kuwo.cn/newh5app/wapi/api/www/playlist/playListInfo?pid=\(id)&pn=1&rn=300").obj("data")
            return parse(1,p.rows(p["musicList"] == nil ? "list" : "musicList"),false)
        }
        let p = try await get("https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&format=json&disstid=\(id)").rows("cdlist")
        return parse(9,p.first?.rows("songlist") ?? [],false)
    }
    static func fiveQuery(_ t: Track) -> String {
        let parts = t.sid.components(separatedBy: ":")
        return "?songid="+encoded(parts[0])+"&songtype="+encoded(parts.last ?? "yc")
    }
    /// 2.5.0：Meting 公共服务——第三方服务器配了网易云 VIP Cookie，可匿名解析被会员锁定的整曲
    static func metingURL(_ sid: String, _ quality: String) -> URL? {
        var c = URLComponents()
        c.scheme = "https"; c.host = "meting.liveling.top"; c.path = "/api"
        c.queryItems = [URLQueryItem(name:"server",value:"netease"),URLQueryItem(name:"type",value:"url"),
                        URLQueryItem(name:"id",value:sid),URLQueryItem(name:"quality",value:quality)]
        return c.url
    }
    /// 2.7.0：汽水音乐 h5 track_v2 网页参数通道——aid=8478 渠道可过风控（aid=386088 应用参数被拒「应用版本有风险」）
    static func qishuiTrackURL(_ host: String) -> URL? {
        var c = URLComponents()
        c.scheme = "https"; c.host = host; c.path = "/luna/h5/track_v2"
        c.queryItems = [URLQueryItem(name:"aid",value:"8478"),URLQueryItem(name:"channel",value:"appstore"),
                        URLQueryItem(name:"device_id",value:"1100210274091033"),URLQueryItem(name:"device_platform",value:"web"),
                        URLQueryItem(name:"os",value:"web"),URLQueryItem(name:"version_name",value:"1.0.0"),
                        URLQueryItem(name:"tz_name",value:"Asia/Shanghai"),URLQueryItem(name:"tz_offset",value:"28800")]
        return c.url
    }
    /// 2.8.0：汽水账号状态查询——/luna/pc/me 需登录态；接口若要求应用级签名则优雅降级为「未能核验」
    static func qishuiAccountStatus() async -> String {
        guard !Passport.cookie.isEmpty else { return "尚未同步登录态：请先在站内登录抖音" }
        guard let u = URL(string: "https://api.qishui.com/luna/pc/me?aid=386088&app_name=luna_pc&channel=pc_web") else { return "未能核验" }
        var r = URLRequest(url: u)
        r.setValue("LunaPC/3.8.0(467160162)", forHTTPHeaderField: "User-Agent")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue(Passport.cookie, forHTTPHeaderField: "Cookie")
        guard let (data, resp) = try? await session.data(for: r),
              (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty,
              let d = (try? json(data)) as? Object else { return "未能核验：接口需要应用签名或登录态已过期" }
        return Passport.parseMe(d)
    }
    /// 2.8.0：cookie 参数——带抖音 passport 登录态时汽水按账号权益解析
    static func postJSON(_ s: String, _ body: String, luna: Bool, cookie: String = "") async throws -> Object {
        var r = URLRequest(url: try url(s))
        r.httpMethod = "POST"
        r.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        if luna {
            r.setValue("com.luna.music/100159040 (Linux; U; Android 11; zh_CN; Cronet/TTNetVersion:dd1b0931 2024-06-28 QuicVersion:d299248d 2024-04-09)", forHTTPHeaderField: "User-Agent")
            r.setValue("=", forHTTPHeaderField: "X-Argus")
            r.setValue("channel=appstore&aid=8478&device_id=1100210274091033", forHTTPHeaderField: "x-common-params-v2")
            if !cookie.isEmpty { r.setValue(cookie, forHTTPHeaderField: "Cookie") }
        } else {
            r.setValue("MusicDock/2.1 (https://github.com/HRuiCcc/RuiC-MusicDock)", forHTTPHeaderField: "User-Agent")
        }
        r.httpBody = Data(body.utf8)
        let (data, response) = try await session.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 4*1024*1024 else { throw URLError(.badServerResponse) }
        return (try? json(data)) as? Object ?? [:]
    }
    /// 2.7.0：汽水响应验收——解析 track_player.video_model（嵌套 JSON 字符串），取 video_list 直链；
    /// 免费曲得整曲流，会员曲匿名只得 30 秒试听（播放端探测时长后跨源兜底整曲）
    static func qishuiStreams(_ d: Object) -> [(link: String, streamDur: Double, metaDur: Double)] {
        let metaDur = (Double(d.obj("track").str("duration")) ?? 0) / 1000
        guard let vmData = d.obj("track_player").str("video_model").data(using: .utf8),
              let vm = (try? json(vmData)) as? Object else { return [] }
        let streamDur = Double(vm.str("video_duration")) ?? 0
        return vm.rows("video_list").compactMap { e -> (String, Double, Double)? in
            let link = e.str("main_url").isEmpty ? e.str("backup_url") : e.str("main_url")
            return link.isEmpty ? nil : (link, streamDur, metaDur)
        }
    }
    /// 2.6.0：gdstudio 公共接口——第三方服务器持有网易云登录态，可匿名解析会员锁定曲的整曲（br: 128/320/740/999）
    static func gdstudioURL(_ id: String, _ br: Int) -> URL? {
        var c = URLComponents(string: "https://music-api.gdstudio.xyz/api.php")
        c?.queryItems = [URLQueryItem(name:"types",value:"url"),URLQueryItem(name:"source",value:"netease"),
                         URLQueryItem(name:"id",value:id),URLQueryItem(name:"br",value:String(br))]
        return c?.url
    }
    /// 2.6.0：落月接口——QQ 音乐会员公共通道（quality: 6=128k、8=320k、10=FLAC、14=臻品母带）
    static func vkeysURL(_ mid: String, _ quality: Int) -> URL? {
        var c = URLComponents(string: "https://api.vkeys.cn/music/tencent/song/link")
        c?.queryItems = [URLQueryItem(name:"mid",value:mid),URLQueryItem(name:"quality",value:String(quality))]
        return c?.url
    }
    /// 2.6.0：酷我响应验收——rid 一致（或为空）；bitrate=1 为试听片段标记；双方时长已知时返回不得短于元数据七成
    static func kuwoAcceptable(_ d: Object, _ t: Track) -> Bool {
        let rid = d.str("rid")
        guard rid.isEmpty || rid == t.sid else { return false }
        guard (Double(d.str("bitrate")) ?? 0) > 1 else { return false }
        if t.duration > 0 {
            let dur = Double(d.str("duration")) ?? 0
            guard dur > 0, dur > Double(t.duration) * 0.7 else { return false }
        }
        return true
    }
    static func resolve(_ t: Track, _ high: Bool) async throws -> URL {
        let id = encoded(t.sid)
        switch t.source {
        case 0:
            // 2.4.0：音质阶梯扩档——无损/极高/较高/标准逐级下探，某档被会员锁定时自动降档取整曲
            for level in high ? ["lossless","exhigh","higher","standard"] : ["exhigh","higher","standard"] {
                let body = "ids=%5B\(id)%5D&level=\(level)&encodeType="+(level == "lossless" ? "flac" : "mp3")
                if let row = try? await get(net+"song/enhance/player/url/v1?"+body,body).rows("data").first,
                   row["freeTrialInfo"] == nil || row["freeTrialInfo"] is NSNull, let target = try? url(row.str("url")) { return target }
                try Task.checkCancellation()
            }
            // 2.6.0：全档被会员锁定——先试 gdstudio 公共接口（响应自带 size/br，按估算时长验真才采用），
            // 再 Meting 公共 VIP 服务，外链兜底；播放端仍有试听探测与跨源兜底双保险
            for br in high ? [740, 320, 128] : [320, 128] {
                if let u = gdstudioURL(id, br), let d = try? await get(u.absoluteString) {
                    let link = d.str("url")
                    let size = Double(d.str("size")) ?? 0, rate = max(Double(d.str("br")) ?? 1, 1)
                    if !link.isEmpty, size > 0, t.duration <= 0 || size * 8 / rate / 1000 > Double(t.duration) * 0.7,
                       let target = try? url(link) { return target }
                }
                try Task.checkCancellation()
            }
            if let u = metingURL(id, high ? "lossless" : "exhigh") { return u }
            return try url("https://music.163.com/song/media/outer/url?id=\(id).mp3")
        case 1:
            // 2.6.0：主通道音质阶梯；bitrate=1 试听片段与别名 rid 由 kuwoAcceptable 统一拒收（原来只拒别名 rid）
            for br in high ? ["2000kflac","320kmp3","128kmp3"] : ["320kmp3","128kmp3"] {
                if let d = try? await get("https://mobi.kuwo.cn/mobi.s?f=web&source=kwplayer_ar_5.1.0.0_B_jiakong_vh.apk&type=convert_url_with_sign&br=\(br)&rid=\(id)"),
                   kuwoAcceptable(d.obj("data"), t), let target = try? url(d.obj("data").str("url")) { return target }
                try Task.checkCancellation()
            }
            // 2.6.0：公共通道变体——主通道被会员锁定时，nmobi 手机版与 jiakong 短通道仍可取整曲；OGG 格式不采（iOS 兼容存疑），留给跨源兜底
            let variants = [("https://nmobi.kuwo.cn/mobi.s?f=web&user=0&source=kwplayerhd_ar_4.3.0.8_tianbao_T1A_qirui.apk&type=convert_url_with_sign&rid=\(id)&br=320kmp3","url"),
                            ("https://mobi.kuwo.cn/mobi.s?f=web&rid=\(id)&br=2000kflac&source=jiakong&type=convert_url_with_sign&surl=1","surl"),
                            ("https://nmobi.kuwo.cn/mobi.s?f=web&user=0&source=kwplayerhd_ar_4.3.0.8_tianbao_T1A_qirui.apk&type=convert_url_with_sign&rid=\(id)&br=2000kflac","url")]
            for (u, key) in variants {
                if let d = try? await get(u) {
                    let data = d.obj("data")
                    if data.str("format") != "ogg", kuwoAcceptable(data, t), let target = try? url(data.str(key)) { return target }
                }
                try Task.checkCancellation()
            }
        case 2: return try await url(get(five+"getSongUrl"+fiveQuery(t)).obj("data").str("squrl","squrl_backup","hqurl","hqurl_backup","lqurl"))
        case 6:
            let d = try await array(jam+"tracks?id%5B%5D="+id).first ?? [:]
            if let mp3 = try? url(d.obj("download").str("mp3")) { return mp3 }
            return try url(d.obj("stream").str("mp32","mp3"))
        case 7:
            let rows = try await fma(bytes(t.link))
            if let row = rows.first(where: { $0.str("id") == t.sid }) { return try url(row.str("fileUrl")) }
        case 9:
            for prefix in ["M800","M500"] {
                let param: Object = ["guid":"10000","songmid":[t.sid],"songtype":[0],"uin":"0","loginflag":1,"platform":"20","filename":[prefix+t.sid+t.sid+".mp3"]]
                let req: Object = ["req_0":["module":"vkey.GetVkeyServer","method":"CgiGetVkey","param":param] as Object]
                let payload = String(decoding: try JSONSerialization.data(withJSONObject:req), as: UTF8.self)
                guard let obj = try? await get("https://u.y.qq.com/cgi-bin/musicu.fcg?format=json&data="+encoded(payload)).obj("req_0").obj("data") else { continue }
                let path = obj.rows("midurlinfo").first?.str("purl") ?? ""
                let root = (obj["sip"] as? [String])?.first ?? ""
                if !path.isEmpty { return try url(path.hasPrefix("http") ? path : root+path) }
            }
            // 2.6.0：官方 vkey 空 purl（会员锁定）——试落月公共接口；文件名含 RS01/RS02 的为 60 秒试听，拒收
            for quality in high ? [10,8,6] : [8,6] {
                guard let u = vkeysURL(t.sid, quality), let d = try? await get(u.absoluteString) else { continue }
                let link = d.str("url").isEmpty ? d.obj("data").str("url","link") : d.str("url")
                guard !link.isEmpty, !link.contains("RS01"), !link.contains("RS02") else { continue }
                if let target = try? url(link) { return target }
                try Task.checkCancellation()
            }
        case 12:
            // 2.7.0：汽水音乐——h5 track_v2 网页通道取流：免费曲整曲直接返回；
            // 会员曲匿名只有 30 秒试听，作为兜底返回，由播放端探测时长后跨源切换完整版
            // 2.8.0：带抖音 passport 登录态（Cookie）时按账号权益解析
            var preview: URL?
            for host in ["api5-lq.qishui.com", "api.qishui.com"] {
                guard let u = qishuiTrackURL(host) else { continue }
                let body = "{\"track_id\":\"\(t.sid)\",\"media_type\":\"track\",\"queue_type\":\"search_one_track\",\"scene_name\":\"search\"}"
                guard let d = try? await postJSON(u.absoluteString, body, luna: true, cookie: Passport.cookie) else { continue }
                for s in qishuiStreams(d) {
                    guard let target = try? url(s.link) else { continue }
                    if s.metaDur <= 0 || s.streamDur > s.metaDur * 0.8 { return target }
                    preview = preview ?? target
                }
                try Task.checkCancellation()
            }
            // vsaa 公共 VIP 通道（当前 404，服务恢复即生效）；ekey 加密流走官方解密代理
            for level in high ? ["lossless","high","standard"] : ["high","standard"] {
                guard let u = URL(string: "https://api.vsaa.cn/api/music.qishui.vip?act=song&id=\(encoded(t.sid))&level=\(level)") else { continue }
                guard let d = try? await get(u.absoluteString) else { continue }
                for row in d.rows("data") {
                    let link = row.str("url"); guard !link.isEmpty else { continue }
                    if row.str("ekey").isEmpty {
                        if let target = try? url(link) { return target }
                    } else {
                        let pb = "{\"url\":\"\(link.replacingOccurrences(of:"\"",with:"\\\""))\",\"key\":\"\(row.str("ekey"))\",\"filename\":\"song\",\"ext\":\"aac\"}"
                        if let d2 = try? await postJSON("https://proxy.qishui.vsaa.cn/qishui/proxy", pb, luna: false),
                           (Double(d2.str("code")) ?? 0) == 200, let target = try? url(d2.str("url")) { return target }
                    }
                }
                try Task.checkCancellation()
            }
            if let preview { return preview }
            throw URLError(.resourceUnavailable)
        default: return try url(t.link)
        }
        throw URLError(.resourceUnavailable)
    }

    static func lyrics(_ t: Track) async throws -> String {
        let id = encoded(t.sid)
        switch t.source {
        case 0: return try await get(net+"song/lyric?id=\(id)&lv=1&kv=1&tv=-1").obj("lrc").str("lyric")
        case 1:
            let lines = try await get("https://m.kuwo.cn/newh5/singles/songinfoandlrc?musicId="+id).obj("data").rows("lrclist")
            return lines.compactMap { row -> String? in
                guard let sec = Double(row.str("time")), sec >= 0,sec < 60000 else { return nil }
                return String(format:"[%02d:%05.2f]",locale:Locale(identifier:"en_US_POSIX"),Int(sec)/60,sec.truncatingRemainder(dividingBy:60))+row.str("line")
            }.joined(separator:"\n")
        case 2: return try await get(five+"newget"+fiveQuery(t)).obj("data").str("dynamicWords")
        case 9: return try await get("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(id)&format=json&nobase64=1&g_tk=5381").str("lyric")
        case 11:
            if let u = Bundle.main.url(forResource:"tide",withExtension:"lrc") { return try String(contentsOf:u,encoding:.utf8) }
            return ""
        case 12:
            // 2.7.0：汽水歌词走火山引擎内容接口（逐字时间轴 LRC，Verse.parse 兼容）
            let d = try await get("https://api-vehicle.volcengine.com/v2/custom/contents?sources=qishui&need_author=true&need_ugc=true&item_ids=" + id)
            return d.obj("data").rows("list").first?.obj("lyric_info").str("lyric_text") ?? ""
        default: return ""
        }
    }
    static func lyricsMatching(_ t: Track) async -> String {
        let primary = (try? await lyrics(t)) ?? ""
        if !Verse.parse(primary).isEmpty || t.source == 0 || t.title.isEmpty { return primary }
        let keyword = [t.title,t.artist].filter { !$0.isEmpty }.joined(separator:" ")
        guard let found = try? await search(0,keyword,false) else { return primary }
        for candidate in found where candidate.source == 0 {
            if t.duration > 0, candidate.duration > 0, abs(candidate.duration-t.duration) > 10 { continue }
            let alt = (try? await lyrics(candidate)) ?? ""
            if !Verse.parse(alt).isEmpty { return alt }
        }
        return primary
    }
}
