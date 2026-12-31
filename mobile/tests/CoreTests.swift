import Foundation

@main struct CoreTests {
    static func main() throws {
        let text = "[offset:120]\n[00:01.2][00:03:50]海风\n[00:01.20]Wind"
        let lines = Verse.parse(text)
        precondition(lines.map(\.id) == [1080,3380] && lines[0].text == "海风 / Wind")
        let good = ["https://music.163.com/#/my/m/music/playlist?id=123&foo=private",
                    "https://www.kuwo.cn/playlist_detail/123","https://y.qq.com/n/ryqq_v2/playlist/123"]
        for link in good { let result = try API.detect(link); precondition(result.1 == "123") }
        for link in ["https://music.163.com/#/song?id=123","https://y.qq.com.evil/playlist/2","https://x@y.qq.com/playlist/5"] {
            precondition((try? API.detect(link)) == nil)
        }
        let kuw = try API.json(Data(#"{'abslist':[{'SONGNAME':'Don\'t','MUSICRID':'MUSIC_96','ARTIST':'歌手'}]}"#.utf8)) as! Object
        let k = API.parse(1,kuw.rows("abslist"),false)
        precondition(k.first?.title == "Don't" && k.first?.sid == "96")
        let net: Object = ["id":58,"name":"潮汐","artists":[["name":"甲"],["name":"乙"]],"duration":61200]
        let n = API.parse(0,[net,net],false)
        precondition(n.count == 1 && n[0].duration == 61 && n[0].artist == "甲 / 乙")
        let cc: Object = ["upload_id":1,"files":[["file_name":"a.mp3","download_url":"https://example.org/1"],["file_name":"b.flac","download_url":"https://example.org/2"]]]
        precondition(API.parse(4,[cc],true)[0].format == "FLAC")
        precondition(API.parse(4,[cc],false)[0].format == "MP3")
        precondition((try? API.url("file:///downloads/test.mp3")) == nil)
        let data = try Data(contentsOf:URL(fileURLWithPath:"../shared/accounts.json"))
        let sites = try MusicSite.load(data)
        precondition(sites.count == 7)
        precondition(sites.contains { $0.id == "qishui" && $0.name == "汽水音乐" })
        precondition(sites.contains { $0.id == "douyin" && $0.name == "抖音" })
        for s in sites {
            precondition(s.permits(s.url))
            for bad in ["http://music.163.com/","https://music.163.com.example.org/","https://user@music.163.com","file:///tmp/","https://evil.org/"] {
                precondition(!s.permits(URL(string:bad)!))
            }
        }
        let fixture = #"[{"id":"test","name":"Example","url":"https://example.org/","hosts":["example.org"],"ios":{"clientID":"fixture","authorize":"https://example.org/authorize","token":"https://example.org/token","scope":"one two"}}]"#
        let site = try MusicSite.load(Data(fixture.utf8))[0]
        let now = Date()
        let pending = MusicSite.Pending(state:"abc",verifier:"fixture",client:"fixture",start:now)
        precondition(site.request(pending,challenge:"cc")?.absoluteString.contains("scope=one%20two") == true)
        func response(_ path: String, delay: Double = 1) -> MusicSite.Reply {
            site.reply(URL(string:site.redirect+path)!,pending:pending,now:now.addingTimeInterval(delay))
        }
        precondition(response("?state=abc&code=a%2Bb") == .approved("a+b"))
        precondition(response("?error=access_denied&state=abc") == .cancelled)
        for path in ["?state=wrong&code=x","?state=abc&code=a&code=b","?state=abc&state=abc&code=x","?code=x","/x?state=abc&code=x","?state=abc&code=x#z"] {
            precondition(response(path) == .invalid)
        }
        precondition(response("?state=abc&code=x",delay:601) == .invalid)
        let goodGrant = Data(#"{"access_token":"unit-test","token_type":"Bearer","expires_in":900}"#.utf8)
        let grant = try MusicSite.Grant(goodGrant,client:"fixture",now:now)
        precondition(grant.expires.timeIntervalSince(now) == 900)
        precondition((try? MusicSite.Grant(Data("{}".utf8),client:"fixture")) == nil)
        // 2.3.0 我的歌单：建夹/改名/删除、加歌去重、持久化往返、已下载优先匹配
        var folders = [Folder]()
        let made = Folders.create(&folders, " 开车听 ")
        precondition(made != nil && folders.count == 1 && made?.name == "开车听")
        precondition(Folders.create(&folders, "   ") == nil && folders.count == 1)
        let songA = Track(source:0,sid:"1",title:"晴天",artist:"周杰伦",duration:263)
        let songB = Track(source:9,sid:"2",title:"夜曲",artist:"周杰伦")
        precondition(Folders.add(&folders,made!.id,[songA,songA]) == 1)
        precondition(Folders.add(&folders,made!.id,[songA,songB]) == 1)
        precondition(folders[0].tracks.count == 2)
        Folders.rename(&folders,made!.id,"车载音乐")
        precondition(folders[0].name == "车载音乐")
        Folders.remove(&folders,made!.id,songA.id)
        precondition(folders[0].tracks.count == 1 && folders[0].tracks[0].id == songB.id)
        Folders.save(folders)
        precondition(Folders.load().first?.name == "车载音乐")
        precondition(Folders.load().first?.tracks.first?.title == "夜曲")
        Folders.delete(&folders,made!.id)
        precondition(folders.isEmpty)
        let localCopy = Track(source:0,sid:"1",title:"晴天",artist:"周杰伦",file:"晴天.mp3")
        precondition(Folders.match(songA,in:[localCopy])?.file == "晴天.mp3")
        let crossSource = Track(source:9,sid:"99",title:"晴天",artist:"周杰伦",file:"晴天.flac")
        precondition(Folders.match(songA,in:[crossSource])?.file == "晴天.flac")
        precondition(Folders.match(Track(source:0,sid:"5",title:"晴天",artist:"陈奕迅"),in:[localCopy]) == nil)
        precondition(Folders.match(Track(source:0,sid:"",title:"  ",artist:""),in:[Track(source:1,sid:"",title:"",artist:"")]) == nil)
        // 2.6.2 歌单加歌跨音源去重：同一首歌（歌名+歌手相同）来自不同音源视为重复
        var f2 = [Folder]()
        let m2 = Folders.create(&f2, "测试夹")!
        precondition(Folders.add(&f2, m2.id, [Track(source:0,sid:"1",title:"晴天",artist:"周杰伦",duration:263)]) == 1)
        precondition(Folders.add(&f2, m2.id, [Track(source:9,sid:"99",title:"晴天",artist:"周杰伦")]) == 0)
        precondition(Folders.add(&f2, m2.id, [Track(source:0,sid:"77",title:"晴天",artist:"周杰伦  ")]) == 0)
        precondition(Folders.add(&f2, m2.id, [Track(source:9,sid:"88",title:"夜曲",artist:"周杰伦")]) == 1)
        precondition(f2[0].tracks.count == 2)
        // 2.7.0 汽水音乐：搜索解析（火山引擎车机通道字段）、响应验收、通道地址构造
        let qsRows: [Object] = [["item_id": "6696534426169378817", "title": "布拉格广场", "media_type": "music",
                                 "duration": 294, "cover_url": "https://p6-luna.douyinpic.com/x.jpg",
                                 "author_info": ["name": "蔡依林/周杰伦"]] as [String: Any]]
        let qs = API.parse(12, qsRows, false)
        precondition(qs.count == 1 && qs[0].source == 12 && qs[0].sid == "6696534426169378817")
        precondition(qs[0].title == "布拉格广场" && qs[0].artist == "蔡依林/周杰伦" && qs[0].duration == 294)
        precondition(API.parse(12, [["title": "无ID行"]], false).isEmpty)
        let vmJSON = "{\"video_duration\":30.001,\"video_list\":[{\"main_url\":\"https://v11-luna.douyinvod.com/a.m4a\",\"video_meta\":{\"size\":487314}}]}"
        let qsFixture: Object = ["track": ["duration": 294600], "track_player": ["video_model": vmJSON]]
        let streams = API.qishuiStreams(qsFixture)
        precondition(streams.count == 1 && streams[0].link == "https://v11-luna.douyinvod.com/a.m4a")
        precondition(abs(streams[0].metaDur - 294.6) < 0.01 && abs(streams[0].streamDur - 30.001) < 0.001)
        precondition(API.qishuiStreams(["track": ["duration": 294600]]).isEmpty)
        if let qu = API.qishuiTrackURL("api5-lq.qishui.com") {
            precondition(qu.path == "/luna/h5/track_v2" && qu.absoluteString.contains("aid=8478"))
        } else { preconditionFailure("qishuiTrackURL returned nil") }
        precondition(Track.names.count == 13 && Track.names[12] == "汽水音乐")
        // 2.4.0 跨源完整版兜底的候选过滤
        let base = Track(source:0,sid:"1",title:"晴天",artist:"周杰伦",duration:263)
        precondition(API.plausible(Track(source:9,sid:"x",title:"晴天",artist:"周杰伦",duration:265),against:base))
        precondition(!API.plausible(Track(source:0,sid:"2",title:"晴天",artist:"周杰伦",duration:265),against:base))
        precondition(!API.plausible(Track(source:9,sid:"x",title:"晴天",artist:"周杰伦",duration:180),against:base))
        precondition(API.plausible(Track(source:9,sid:"x",title:"晴天",artist:"周杰伦"),against:base))
        // 2.5.0 Meting 公共 VIP 服务地址构造
        if let mu = API.metingURL("12345", "exhigh") {
            precondition(mu.scheme == "https" && mu.host == "meting.liveling.top" && mu.path == "/api")
            precondition(mu.absoluteString.contains("server=netease") && mu.absoluteString.contains("id=12345") && mu.absoluteString.contains("quality=exhigh"))
        } else { preconditionFailure("metingURL returned nil") }
        // 2.6.0 gdstudio / 落月接口地址构造
        if let gu = API.gdstudioURL("25727803", 320) {
            precondition(gu.scheme == "https" && gu.host == "music-api.gdstudio.xyz" && gu.path == "/api.php")
            precondition(gu.absoluteString.contains("types=url") && gu.absoluteString.contains("source=netease") && gu.absoluteString.contains("id=25727803") && gu.absoluteString.contains("br=320"))
        } else { preconditionFailure("gdstudioURL returned nil") }
        if let vu = API.vkeysURL("003aAYrm3GE0Ac", 8) {
            precondition(vu.scheme == "https" && vu.host == "api.vkeys.cn")
            precondition(vu.absoluteString.contains("mid=003aAYrm3GE0Ac") && vu.absoluteString.contains("quality=8"))
        } else { preconditionFailure("vkeysURL returned nil") }
        // 2.6.0 酷我响应验收
        let kt = Track(source:1, sid:"484266282", title:"修炼爱情", artist:"林俊杰", duration:172)
        precondition(API.kuwoAcceptable(["rid":"484266282","bitrate":"320","duration":"172"], kt))
        precondition(API.kuwoAcceptable(["rid":"","bitrate":"100","duration":"172"], kt))
        precondition(!API.kuwoAcceptable(["rid":"484266282","bitrate":"1","duration":"6"], kt))
        precondition(!API.kuwoAcceptable(["rid":"399760698","bitrate":"320","duration":"172"], kt))
        precondition(!API.kuwoAcceptable(["rid":"484266282","bitrate":"100","duration":"30"], kt))
        // 2.6.0 QQ 搜索结果解析（client_search_cp 字段）
        if let tr = API.parse(9, [["songmid":"003aAYrm3GE0Ac","songname":"稻香","singer":[["name":"周杰伦"]],"interval":"223","albummid":"002J4IU20qr5cK"]], false).first {
            precondition(tr.sid == "003aAYrm3GE0Ac" && tr.title == "稻香" && tr.artist == "周杰伦" && tr.duration == 223)
        } else { preconditionFailure("QQ search parse failed") }
        // 2.8.0 抖音 passport 登录态桥：域名白名单、Cookie 过滤去重、账号状态解析
        precondition(Passport.match(domain: ".www.douyin.com") && Passport.match(domain: "qishui.com") && Passport.match(domain: ".snssdk.com"))
        precondition(!Passport.match(domain: "douyin.com.evil.org") && !Passport.match(domain: "notdouyin.com") && !Passport.match(domain: "evil.org"))
        let jar = [("sessionid","a",".douyin.com"),("sid_tt","b",".douyin.com"),("ttwid","c","www.douyin.com"),
                   ("sessionid","d",".douyin.com"),("other","e",".douyin.com"),("x","y",".evil.org")]
        precondition(Passport.header(jar) == "sessionid=d; sid_tt=b; ttwid=c")
        precondition(Passport.header([]) == "")
        let meVip: Object = ["status_code":0,"my_info":["nickname":"甲","is_vip":true,"vip_stage":"svip"]]
        precondition(Passport.parseMe(meVip) == "甲 · 汽水会员（SVIP）")
        let meFree: Object = ["status_code":0,"my_info":["nickname":"乙","is_vip":false]]
        precondition(Passport.parseMe(meFree).contains("非会员"))
        precondition(Passport.parseMe(["status_code":1000004,"my_info":[:]]).contains("未能核验"))
        print("MusicDock Swift core, account and folder tests passed")
    }
}
