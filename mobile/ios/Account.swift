import Foundation

struct MusicSite: Decodable, Identifiable {
    let id: String
    let name: String
    let url: URL
    let hosts: [String]
    let ios: Registration?
    var webKey: String { "lastWebLogin." + id }
    var redirect: String { "com.ruic.musicdock://oauth/" + id }

    static let sharedHosts = ["open.weixin.qq.com","graph.qq.com","ptlogin2.qq.com","oauth.weibo.com"]
    static func load(_ data: Data) throws -> [MusicSite] {
        let sites = try JSONDecoder().decode([MusicSite].self,from:data)
        guard Set(sites.map(\.id)).count == sites.count, sites.allSatisfy({
            $0.id.range(of:"^[a-z0-9]+$", options:.regularExpression) != nil && $0.permits($0.url)
        }) else { throw URLError(.badURL) }
        return sites
    }
    static let all: [MusicSite] = {
        guard let file = Bundle.main.url(forResource:"accounts",withExtension:"json"),
              let sites = try? load(Data(contentsOf:file)) else { return [] }
        return sites
    }()
    func permits(_ u: URL) -> Bool {
        guard u.scheme == "https", u.user == nil, u.password == nil, u.port == nil,
              let host = u.host?.lowercased(), !host.isEmpty,
              let parts = URLComponents(url:u,resolvingAgainstBaseURL:false),
              parts.percentEncodedHost?.lowercased() == host else { return false }
        return (hosts + Self.sharedHosts).contains { host == $0 || host.hasSuffix("."+$0) }
    }
    var registration: Registration? {
        guard let r = ios, !r.clientID.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              [r.authorize,r.token].allSatisfy({ permits($0) && $0.query == nil && $0.fragment == nil }) else { return nil }
        return r
    }

    struct Registration: Decodable {
        let clientID: String
        let authorize: URL
        let token: URL
        let scope: String?
    }
    struct Pending: Codable {
        let state: String
        let verifier: String
        let client: String
        let start: Date
    }
    struct Grant: Codable {
        let access: String
        let expires: Date
        let client: String
        init(_ data: Data, client: String, now: Date = Date()) throws {
            guard data.count <= 65536,
                  let obj = try JSONSerialization.jsonObject(with:data) as? [String:Any],
                  obj["error"] == nil, (obj["token_type"] as? String)?.lowercased() == "bearer",
                  let token = obj["access_token"] as? String,
                  !token.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  let raw = obj["expires_in"], let seconds = Int(String(describing:raw)),
                  (1...31536000).contains(seconds) else { throw URLError(.cannotParseResponse) }
            self.access = token
            self.expires = now.addingTimeInterval(TimeInterval(seconds))
            self.client = client
        }
    }

    static func form(_ fields: [(String,String)]) -> String {
        let safe = CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return fields.map { $0.0+"="+($0.1.addingPercentEncoding(withAllowedCharacters:safe) ?? "") }.joined(separator:"&")
    }
    func request(_ p: Pending, challenge: String) -> URL? {
        guard let r = registration, p.client == r.clientID else { return nil }
        var fields = [("client_id",p.client),("response_type","code"),("redirect_uri",redirect),
                      ("state",p.state),("code_challenge_method","S256"),("code_challenge",challenge)]
        if let scope = r.scope, !scope.isEmpty { fields.append(("scope",scope)) }
        return URL(string:r.authorize.absoluteString+"?"+Self.form(fields))
    }
    enum Reply: Equatable { case invalid, cancelled, approved(String) }
    func reply(_ url: URL, pending p: Pending, now: Date = Date()) -> Reply {
        let age = now.timeIntervalSince(p.start)
        guard (0..<600).contains(age), registration?.clientID == p.client,
              url.absoluteString.count <= 8192, url.absoluteString.hasPrefix(redirect+"?"),
              url.fragment == nil, let parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
              let query = parts.queryItems, !p.state.isEmpty,
              query.filter({$0.name == "state"}) == [URLQueryItem(name:"state",value:p.state)] else { return .invalid }
        let values = query.filter { $0.name == "code" }
        if values.count > 1 { return .invalid }
        guard !query.contains(where:{$0.name == "error"}), let code = values.first?.value, !code.isEmpty else { return .cancelled }
        return .approved(code)
    }
}

/// 2.8.0：抖音 passport 登录态——汽水音乐的账号即抖音账号，官网无独立登录页。
/// 站内登录抖音/汽水后抽取会话 Cookie，供汽水音源解析（会员权益按账号生效）与账号状态查询使用。
/// 纯逻辑放在本文件（测试编译集内）；WebKit 抽取在 Accounts.swift 的 extension Passport.sync()。
enum Passport {
    static let domains = ["douyin.com","iesdouyin.com","bytedance.com","snssdk.com","zijieapi.com","toutiao.com","qishui.com","volcengine.com"]
    static let names = ["sessionid","sessionid_ss","sid_tt","sid_guard","passport_csrf_token","ttwid","uid_tt","uid_tt_ss","ssid_ucp_v1","session_tlb_tag","odin_tt"]
    static func match(domain: String) -> Bool {
        let host = domain.lowercased().hasPrefix(".") ? String(domain.dropFirst()) : domain.lowercased()
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }
    static func header(_ cookies: [(name: String, value: String, domain: String)]) -> String {
        var seen = [String: String]()
        for c in cookies where names.contains(c.name) && match(domain: c.domain) { seen[c.name] = c.value }
        return seen.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }
    static var cookie: String { UserDefaults.standard.string(forKey: "mdPassportCookie") ?? "" }
    /// 解析 /luna/pc/me 回包为账号状态文字（会员/非会员/未能核验）
    static func parseMe(_ d: Object) -> String {
        guard (Double(d.str("status_code")) ?? -1) == 0 else { return "未能核验：接口未返回登录态数据" }
        let me = d.obj("my_info")
        let stage = me.str("vip_stage").lowercased()
        let vip = (me["is_vip"] as? NSNumber)?.boolValue == true || stage == "vip" || stage == "svip"
        let who = me.str("nickname").isEmpty ? "本账号" : me.str("nickname")
        return vip ? "\(who) · 汽水会员（\(stage.uppercased())）" : "\(who) · 非会员，可在汽水 App 福利页看广告领免费会员时长"
    }
}
