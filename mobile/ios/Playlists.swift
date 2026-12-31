import Foundation

//—— 2.3.0 改进：我的歌单（自建收藏文件夹）——//
// 文件夹只存歌曲引用（Track），不下载音频；
// 播放时已下载的歌曲优先（按「音源-歌曲ID」精确匹配，「歌名+歌手」兜底），未下载的在线解析。

struct Folder: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var tracks: [Track] = []
    var createdAt = Date()
}

enum Folders {
    static let storeKey = "playlists.folders"

    static func load() -> [Folder] {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let list = try? JSONDecoder().decode([Folder].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [Folder]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(data, forKey: storeKey)
    }

    @discardableResult
    static func create(_ list: inout [Folder], _ name: String) -> Folder? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let folder = Folder(name: trimmed)
        list.append(folder)
        return folder
    }

    static func rename(_ list: inout [Folder], _ id: String, _ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].name = trimmed
    }

    static func delete(_ list: inout [Folder], _ id: String) {
        list.removeAll { $0.id == id }
    }

    /// 加歌，按 Track.id 与「歌名+歌手」匹配键双重去重（同一首歌来自不同音源视为重复），返回实际新增数量
    @discardableResult
    static func add(_ list: inout [Folder], _ id: String, _ tracks: [Track]) -> Int {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return 0 }
        var existing = Set(list[i].tracks.map { $0.id })
        var keys = Set(list[i].tracks.map { matchKey($0) })
        var added = 0
        for track in tracks {
            let key = matchKey(track)
            guard !existing.contains(track.id), !keys.contains(key) else { continue }
            list[i].tracks.append(track)
            existing.insert(track.id)
            keys.insert(key)
            added += 1
        }
        return added
    }

    static func remove(_ list: inout [Folder], _ id: String, _ trackID: String) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].tracks.removeAll { $0.id == trackID }
    }

    /// 匹配键：只保留文字和数字（含中日韩文字），忽略大小写、变音、空格和标点
    static func matchKey(_ title: String, _ artist: String) -> String {
        let folded = (title + " " + artist).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var scalars = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                scalars.append(scalar)
            default:
                break
            }
        }
        return String(scalars)
    }

    static func matchKey(_ t: Track) -> String { matchKey(t.title, t.artist) }

    /// 已下载优先：先按 id 精确匹配，再按「歌名+歌手」兜底（覆盖同一首歌存在于其他音源的情况）
    static func match(_ t: Track, in library: [Track]) -> Track? {
        if let exact = library.first(where: { $0.id == t.id }) { return exact }
        let key = matchKey(t)
        guard !key.isEmpty else { return nil }
        return library.first { matchKey($0) == key }
    }
}