import Foundation

// MARK: - テーマ（「日本ロック」「ジャパレゲ」「夏うた」など）
// 中身は GitHub Actions「イントロどんぴしゃ テーマの収集」で、日本語版 Wikipedia のカテゴリ（歌手・バンドや曲の分類）
// と iTunes Search API から作った Resources/themes.json。

struct ThemeSong: Decodable, Hashable {
    let t: String
    let a: String
    let id: Int
    let y: Int?
    let ms: Int?
    let ag: String?
    let r: Int?
}

struct MusicTheme: Decodable, Identifiable, Hashable {
    let n: String
    let k: [String]
    let d: String
    let kind: String        // artist = 歌手・バンドの分類 / song = 曲の分類
    let src: [String]
    let w: Int?
    let artists: [String]
    let songs: [ThemeSong]

    var id: String { n }
    var isSongTheme: Bool { kind == "song" }
    var sourceLabel: String {
        "Wikipedia「" + src.map { $0.replacingOccurrences(of: "Category:", with: "") }.joined(separator: "」「") + "」"
    }
}

enum ThemeList {
    static let all: [MusicTheme] = {
        guard let url = Bundle.main.url(forResource: "themes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([MusicTheme].self, from: data) else { return [] }
        return list.filter { $0.songs.count >= 4 }
    }()

    static let byName: [String: MusicTheme] = Dictionary(all.map { ($0.n, $0) }, uniquingKeysWith: { a, _ in a })

    /// アニメ・ドラマ・映画の作品名 → その主題歌などのヒット曲
    static let works: [String: [HitSong]] = {
        var d: [String: [HitSong]] = [:]
        for h in HitList.all where h.id != nil {
            for t in h.storedTieUps where t.kind == .anime || t.kind == .movie || t.kind == .drama {
                d[t.name, default: []].append(h)
            }
        }
        return d
    }()
}

/// 検索欄で選べるもの
enum SearchTarget: Hashable, Identifiable {
    case theme(String)
    case artist(String)   // TextMatch.primaryArtist のキー
    case work(String)     // 作品名

    var id: String {
        switch self {
        case .theme(let n): return "t:" + n
        case .artist(let k): return "a:" + k
        case .work(let w): return "w:" + w
        }
    }

    var title: String {
        switch self {
        case .theme(let n): return n
        case .artist(let k): return HitList.artistByKey[k]?.name ?? k
        case .work(let w): return w
        }
    }

    var emoji: String {
        switch self {
        case .theme(let n): return (ThemeList.byName[n]?.isSongTheme ?? false) ? "🏷️" : "🎸"
        case .artist: return "🎤"
        case .work: return "📺"
        }
    }

    var subtitle: String {
        switch self {
        case .theme(let n):
            guard let t = ThemeList.byName[n] else { return "" }
            return t.isSongTheme ? "\(t.d)・\(t.songs.count)曲" : "\(t.d)・\(t.artists.count)組 \(t.songs.count)曲"
        case .artist(let k):
            return "アーティスト・ヒット曲\(HitList.artistByKey[k]?.count ?? 0)曲＋ほかの曲"
        case .work(let w):
            return "作品の主題歌など・\(ThemeList.works[w]?.count ?? 0)曲"
        }
    }

    /// 出典（画面に出す）
    var source: String {
        switch self {
        case .theme(let n): return ThemeList.byName[n].map { "曲の出どころ：" + $0.sourceLabel + "の分類＋Apple の曲データ" } ?? ""
        case .artist: return "曲の出どころ：年間ランキングのヒット曲＋Apple の曲データ"
        case .work: return "曲の出どころ：Wikipedia に書かれた主題歌など（アニメ・ドラマ・映画）"
        }
    }
}

enum QuizSearch {
    /// ひらがな・カタカナ・全角半角・大文字小文字の違いを無視して比べる
    static func fold(_ s: String) -> String {
        let k = s.applyingTransform(.hiraganaToKatakana, reverse: false) ?? s
        return TextMatch.norm(k)
    }

    struct Hit: Identifiable, Hashable {
        let target: SearchTarget
        let score: Int
        var id: String { target.id }
    }

    static func suggest(_ query: String, limit: Int = 12) -> [Hit] {
        let q = fold(query)
        guard !q.isEmpty else { return [] }
        var out: [Hit] = []
        func score(_ names: [String]) -> Int? {
            var best: Int?
            for n in names {
                let f = fold(n)
                guard !f.isEmpty else { continue }
                let s: Int?
                if f == q { s = 0 } else if f.hasPrefix(q) { s = 1 } else if f.contains(q) { s = 2 }
                else if q.count >= 3 && q.contains(f) && f.count >= 2 { s = 3 } else { s = nil }
                if let s { best = min(best ?? s, s) }
            }
            return best
        }
        for t in ThemeList.all {
            if let s = score([t.n] + t.k) { out.append(Hit(target: .theme(t.n), score: s)) }
        }
        for a in HitList.artists {
            if let s = score([a.name] + (a.reading.map { [$0] } ?? [])) {
                out.append(Hit(target: .artist(a.key), score: s + 1))
            }
        }
        for (w, hs) in ThemeList.works where hs.count >= 1 {
            if let s = score([w]) { out.append(Hit(target: .work(w), score: s + 2)) }
        }
        return Array(out.sorted { $0.score == $1.score ? $0.target.title.count < $1.target.title.count : $0.score < $1.score }.prefix(limit))
    }

    // MARK: 出題する曲

    /// 検索で選んだものから出題候補を作る（ヒット曲は有名さで重み付け、その他は Apple の曲データの曲）
    static func candidates(_ target: SearchTarget, settings: QuizSettings) -> (famous: [Candidate], minor: [Candidate]) {
        switch target {
        case .theme(let n):
            guard let t = ThemeList.byName[n] else { return ([], []) }
            var hitC: [(Candidate, Double)] = []
            var other: [Candidate] = []
            var seen = Set<String>()
            for s in t.songs {
                let key = TextMatch.core(s.t) + "|" + TextMatch.primaryArtist(s.a)
                guard seen.insert(key).inserted else { continue }
                let hit = HitList.find(title: s.t, artist: s.a)
                let c = Candidate(id: "th-\(s.id)", title: hit?.t ?? s.t, artist: hit?.artist ?? s.a,
                                  year: hit?.year ?? s.y, hit: hit, song: nil, trackId: s.id)
                if let hit {
                    hitC.append((c, pow(Double.random(in: 0.000001..<1), 1 / hit.fameWeight(for: .all))))
                } else {
                    other.append(c)
                }
            }
            let famous = hitC.sorted { $0.1 > $1.1 }.map(\.0)
            // 有名な曲が少ないテーマでは、テーマの曲（Wikipedia の分類に入っている歌手・曲）も有名枠に入れる
            if famous.count < settings.questionCount + 4 {
                return (famous + other.shuffled(), other.shuffled())
            }
            return (famous, other.shuffled())
        case .work(let w):
            let hs = HitList.weightedShuffle(ThemeList.works[w] ?? [], genre: .all)
            return (hs.map { Candidate(id: "hit-" + $0.key, title: $0.t, artist: $0.artist, year: $0.year, hit: $0, song: nil) }, [])
        case .artist:
            return ([], [])
        }
    }
}
