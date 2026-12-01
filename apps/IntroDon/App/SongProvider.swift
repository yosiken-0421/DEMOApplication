import Foundation
import MediaPlayer
import StoreKit

enum SongProviderError: LocalizedError {
    case libraryDenied
    case notEnoughSongs(found: Int)
    case network(String)
    case appleMusicUnavailable

    var errorDescription: String? {
        switch self {
        case .libraryDenied:
            return "ミュージックへのアクセスが許可されていません。設定アプリ →「イントロどんぴしゃ」→「メディアとApple Music」をオンにしてください。"
        case .notEnoughSongs(let n):
            return "条件に合う曲が\(n)曲しか見つかりませんでした（4曲以上必要）。年代・ジャンル・有名/マイナーの条件をゆるめてください。"
        case .network(let msg):
            return "曲の情報を取得できませんでした（\(msg)）。通信状態を確認してください。"
        case .appleMusicUnavailable:
            return "Apple Musicの曲を再生できる状態ではありません（未加入、または許可されていません）。「iPhoneのミュージック」か「試聴音源」を選んでください。"
        }
    }
}

/// 出題候補。ヒット曲リストの曲は、出題する直前に Apple の曲データと照合して再生できる形（Song）にする。
struct Candidate: Hashable, Identifiable {
    let id: String
    let title: String
    let artist: String
    let year: Int?
    let hit: HitSong?
    var song: Song?
    /// ヒット曲リストにない曲の Apple の trackId（テーマで選んだ曲など）
    var trackId: Int? = nil

    var isHit: Bool { hit != nil }
}

/// 1回のクイズで使う曲の山
struct QuizPlan {
    var famous: [Candidate]
    var minor: [Candidate]
    /// 実際に使った年の範囲（曲が少なくて広げたときは広げた範囲）
    var years: ClosedRange<Int>? = nil
    /// 年代を広げたときのお知らせ
    var note: String? = nil
    /// 選択肢（ハズレ）用の曲：同じ年代のヒット曲。アーティストや順位で絞ったときも選択肢が4つそろうように
    var decoys: [Candidate] = []

    var total: Int { famous.count + minor.count }
}

enum SongProvider {

    // MARK: 許可

    static func requestLibraryAccess() async -> Bool {
        let current = MPMediaLibrary.authorizationStatus()
        if current == .authorized { return true }
        if current == .denied || current == .restricted { return false }
        return await withCheckedContinuation { cont in
            MPMediaLibrary.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    /// Apple Music のカタログ曲を再生できるか（加入者か）を確認する
    static func canPlayAppleMusicCatalog() async -> Bool {
        guard await requestLibraryAccess() else { return false }
        let cloudStatus: SKCloudServiceAuthorizationStatus = await withCheckedContinuation { cont in
            SKCloudServiceController.requestAuthorization { cont.resume(returning: $0) }
        }
        guard cloudStatus == .authorized else { return false }
        let controller = SKCloudServiceController()
        return await withCheckedContinuation { cont in
            controller.requestCapabilities { caps, error in
                cont.resume(returning: error == nil && caps.contains(.musicCatalogPlayback))
            }
        }
    }

    // MARK: 曲の山を作る

    static func makePlan(settings: QuizSettings) async throws -> QuizPlan {
        if let target = settings.search, case .theme = target { return try await searchPlan(target, settings: settings) }
        if let target = settings.search, case .work = target { return try await searchPlan(target, settings: settings) }
        let plan: QuizPlan
        switch settings.source {
        case .library:
            guard await requestLibraryAccess() else { throw SongProviderError.libraryDenied }
            plan = libraryPlan(settings: settings)
        case .appleMusic:
            guard await canPlayAppleMusicCatalog() else { throw SongProviderError.appleMusicUnavailable }
            plan = try await catalogPlan(settings: settings)
        case .preview:
            plan = try await catalogPlan(settings: settings)
        }
        let usable = usableCount(plan, fame: settings.fame)
        // アーティストを選んだときは1曲からでも遊べる（選択肢はほかの曲から作る）
        let minimum = settings.artists.isEmpty ? 4 : 1
        if usable < minimum { throw SongProviderError.notEnoughSongs(found: usable) }
        var p = plan
        let decoyYears = plan.years ?? settings.birth?.years ?? widened(settings.era.years)
        p.decoys = HitList.weightedShuffle(
            HitList.filtered(genre: settings.genre == .westernPop ? .westernPop : (settings.artists.isEmpty ? settings.genre : .all),
                             years: decoyYears, playableOnly: false),
            genre: settings.genre)
            .prefix(300)
            .map { h in Candidate(id: "hit-" + h.key, title: h.t, artist: h.artist, year: h.year, hit: h, song: nil) }
        return p
    }

    /// 検索欄で選んだテーマ・作品から出題する
    static func searchPlan(_ target: SearchTarget, settings: QuizSettings) async throws -> QuizPlan {
        var (famous, minor) = QuizSearch.candidates(target, settings: settings)
        switch settings.source {
        case .library:
            guard await requestLibraryAccess() else { throw SongProviderError.libraryDenied }
            // ライブラリに入っている曲だけ
            let items = MPMediaQuery.songs().items ?? []
            var byKey: [String: MPMediaItem] = [:]
            for item in items where item.mediaType.contains(.music) {
                guard let t = item.title else { continue }
                byKey[TextMatch.core(t) + "|" + TextMatch.primaryArtist(item.artist ?? "")] = item
            }
            var cache = libraryItems
            func toLibrary(_ list: [Candidate]) -> [Candidate] {
                list.compactMap { c in
                    guard let item = byKey[TextMatch.core(c.title) + "|" + TextMatch.primaryArtist(c.artist)] else { return nil }
                    let pid = item.persistentID
                    cache[pid] = item
                    var c2 = c
                    c2.song = Song(id: "lib-\(pid)", title: item.title ?? c.title, artist: item.artist ?? c.artist, year: c.year,
                                   genreName: item.genre, trackCount: nil, storeID: nil, previewURL: nil, storeURL: nil,
                                   artworkURL: nil, libraryID: pid,
                                   durationSeconds: item.playbackDuration > 0 ? item.playbackDuration : nil, albumName: item.albumTitle)
                    return c2
                }
            }
            famous = toLibrary(famous)
            minor = toLibrary(minor)
            libraryItems = cache
        case .appleMusic:
            guard await canPlayAppleMusicCatalog() else { throw SongProviderError.appleMusicUnavailable }
        case .preview:
            break
        }
        // 年代を選んでいるときは、その年代の曲だけ（足りなければ年代は気にしない）
        var note: String? = nil
        if let r = settings.era.years {
            let f = famous.filter { $0.year.map { r.contains($0) } ?? false }
            let m = minor.filter { $0.year.map { r.contains($0) } ?? false }
            if f.count + m.count >= needed(settings) { famous = f; minor = m }
            else { note = "この年代の「\(target.title)」の曲が少ないため、全年代から出題します" }
        }
        var plan = QuizPlan(famous: settings.fame == .minor ? [] : famous,
                            minor: settings.fame == .famous ? [] : minor, years: nil, note: note)
        if plan.total < 4 && settings.fame != .mix {
            plan = QuizPlan(famous: famous, minor: minor, years: nil, note: note)
        }
        let usable = plan.total
        if usable < 4 { throw SongProviderError.notEnoughSongs(found: usable) }
        // 選択肢（ハズレ）は同じテーマの曲から
        let all = famous + minor
        plan.decoys = all.shuffled() + HitList.weightedShuffle(HitList.filtered(genre: .all, years: nil, playableOnly: false), genre: .all)
            .prefix(200).map { h in Candidate(id: "hit-" + h.key, title: h.t, artist: h.artist, year: h.year, hit: h, song: nil) }
        return plan
    }

    private static func usableCount(_ p: QuizPlan, fame: Fame) -> Int {
        switch fame {
        case .famous: return p.famous.count
        case .minor: return p.minor.count
        case .mix: return p.total
        }
    }

    /// 出題に必要な曲数（答えにならなかった曲の分の余裕を含む）
    static func needed(_ settings: QuizSettings) -> Int { settings.questionCount + 4 }

    /// 選んだ年代で曲が足りないときは、前後に5年ずつ広げる
    /// 曲が足りないときに広げる範囲：前半・後半 → その年代まるごと。年代まるごと・全年代は広げない
    static func widened(_ r: ClosedRange<Int>?) -> ClosedRange<Int>? {
        guard let r, r.count <= 5 else { return r }
        let d = r.lowerBound / 10 * 10
        return d...(d + 9)
    }

    /// 選んだ年代の中の曲を先に、広げた分の曲はあとに並べる（並びは保ったまま）
    static func inBaseFirst(_ list: [Candidate], base: ClosedRange<Int>?) -> [Candidate] {
        guard let base else { return list }
        func inside(_ c: Candidate) -> Bool {
            if let h = c.hit { return h.isIn(base) }
            return c.year.map { base.contains($0) } ?? false
        }
        return list.filter(inside) + list.filter { !inside($0) }
    }

    static func widen<T>(_ base: ClosedRange<Int>?, need: Int, count: (ClosedRange<Int>?) -> (Int, T)) -> (T, ClosedRange<Int>?, String?) {
        var r = base
        var (n, value) = count(r)
        guard var cur = base else { return (value, nil, nil) }
        // 広げるのは「前半・後半」を選んだときに、同じ年代まるごとにするところまで
        // （別の年代には広げない。例：90年代後半 → 90年代）
        if n < need, let wide = widened(cur), wide != cur {
            cur = wide
            r = cur
            (n, value) = count(r)
        }
        if let r, r != base {
            let lo = max(r.lowerBound, 1970), hi = min(r.upperBound, Calendar.current.component(.year, from: Date()))
            return (value, r, "この年代・ジャンルの曲が少ないため、\(lo)年〜\(hi)年（同じ年代）の曲も出題します")
        }
        return (value, r, nil)
    }

    // MARK: iPhone のミュージック

    /// ライブラリ曲の再生用（ID → MPMediaItem）
    nonisolated(unsafe) static var libraryItems: [UInt64: MPMediaItem] = [:]

    static func libraryPlan(settings: QuizSettings) -> QuizPlan {
        let items = MPMediaQuery.songs().items ?? []
        let calendar = Calendar(identifier: .gregorian)
        let westernArtists = Set(HitList.all.filter(\.western).map { TextMatch.primaryArtist($0.artist) })
        var famousAll: [(Candidate, Double)] = []
        var minorAll: [Candidate] = []
        var seen = Set<String>()
        var cache: [UInt64: MPMediaItem] = [:]

        for item in items {
            guard item.mediaType.contains(.music), let title = item.title, !title.isEmpty else { continue }
            let artist = item.artist ?? "不明なアーティスト"
            let key = TextMatch.core(title) + "|" + TextMatch.primaryArtist(artist)
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            let year = item.releaseDate.map { calendar.component(.year, from: $0) }
            let pid = item.persistentID
            let song = Song(id: "lib-\(pid)", title: title, artist: artist, year: year,
                            genreName: item.genre, trackCount: item.albumTrackCount > 0 ? item.albumTrackCount : nil,
                            storeID: nil, previewURL: nil, storeURL: nil, artworkURL: nil,
                            libraryID: pid, durationSeconds: item.playbackDuration > 0 ? item.playbackDuration : nil,
                            albumName: item.albumTitle)

            if let hit = HitList.find(title: title, artist: artist) {
                guard hit.passes(settings.filter) else { continue }
                let g = settings.effectiveGenre
                let genreOK = hit.genres.contains(g)
                    || (g != .westernPop && g != .anime && g.matches(item.genre))
                guard genreOK else { continue }
                cache[pid] = item
                let u = Double.random(in: 0.000001..<1)
                famousAll.append((Candidate(id: song.id, title: hit.t, artist: hit.a.isEmpty ? artist : hit.a,
                                            year: hit.year ?? year, hit: hit, song: song),
                                  pow(u, 1 / hit.fameWeight(for: settings.genre))))
            } else {
                let genreOK: Bool
                if !settings.artists.isEmpty {
                    genreOK = settings.artists.contains(TextMatch.primaryArtist(artist))
                } else if settings.genre == .westernPop {
                    genreOK = westernArtists.contains(TextMatch.primaryArtist(artist))
                } else {
                    genreOK = settings.genre.matches(item.genre)
                }
                guard genreOK else { continue }
                cache[pid] = item
                minorAll.append(Candidate(id: song.id, title: title, artist: artist, year: year, hit: nil, song: song))
            }
        }
        libraryItems = cache
        let famousSorted = famousAll.sorted { $0.1 > $1.1 }.map(\.0)
        let minorShuffled = minorAll.shuffled()

        func inRange(_ c: Candidate, _ r: ClosedRange<Int>?) -> Bool {
            guard let r else { return true }
            if let h = c.hit { return h.isIn(r) || (c.year.map { r.contains($0) } ?? false) }
            return c.year.map { r.contains($0) } ?? false
        }
        if let b = settings.birth {
            let f = famousSorted.filter { $0.hit?.fitsStrictly(b.years) ?? false }
            return QuizPlan(famous: f, minor: [], years: b.years, note: nil)
        }
        let (lists, years, note) = widen(settings.era.years, need: needed(settings)) { r -> (Int, ([Candidate], [Candidate])) in
            let f = famousSorted.filter { inRange($0, r) }
            let m = minorShuffled.filter { inRange($0, r) }
            let n: Int
            switch settings.fame {
            case .famous: n = f.count
            case .minor: n = m.count
            case .mix: n = f.count + m.count
            }
            return (n, (f, m))
        }
        return QuizPlan(famous: inBaseFirst(lists.0, base: settings.era.years),
                        minor: inBaseFirst(lists.1, base: settings.era.years), years: years, note: note)
    }

    // MARK: Apple のカタログ（iTunes Search API）

    struct Track: Decodable {
        let kind: String?
        let trackId: Int?
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let trackCount: Int?
        let trackTimeMillis: Double?
        let releaseDate: String?
        let primaryGenreName: String?
        let previewUrl: String?
        let trackViewUrl: String?
        let artworkUrl100: String?
        let isStreamable: Bool?
    }
    struct SearchResponse: Decodable { let results: [Track] }

    static func catalogPlan(settings: QuizSettings) async throws -> QuizPlan {
        let need = needed(settings)
        // 生まれ年モード：その年のヒット曲だけ（年代を広げない・マイナー曲は使わない）
        if let b = settings.birth {
            let hits = HitList.weightedShuffle(HitList.strict(genre: settings.effectiveGenre, years: b.years, filter: settings.filter),
                                               genre: settings.effectiveGenre)
            let famous = hits.map { h in
                Candidate(id: "hit-" + h.key, title: h.t, artist: h.artist, year: h.year, hit: h, song: nil)
            }
            return QuizPlan(famous: famous, minor: [], years: b.years, note: nil)
        }
        // 有名な曲：Apple の原曲が確認できているヒット曲
        let (hits, years, note) = widen(settings.era.years, need: need) { r -> (Int, [HitSong]) in
            let h = HitList.filtered(genre: settings.effectiveGenre, years: r, playableOnly: true, filter: settings.filter)
            return (h.count, h)
        }
        let ordered = HitList.weightedShuffle(hits, genre: settings.effectiveGenre)
        let famous = inBaseFirst(ordered.map { h in
            Candidate(id: "hit-" + h.key, title: h.t, artist: h.artist, year: h.year, hit: h, song: nil)
        }, base: settings.era.years)
        var minor: [Candidate] = []
        var minorYears = years
        var minorNote: String?
        if settings.fame != .famous {
            (minor, minorYears, minorNote) = try await minorCandidates(settings: settings, hits: ordered, years: years)
        }
        let finalYears = settings.fame == .minor ? minorYears : years
        let finalNote = settings.fame == .minor ? (minorNote ?? note) : (note ?? minorNote)
        return QuizPlan(famous: settings.fame == .minor ? [] : famous, minor: minor.shuffled(),
                        years: finalYears, note: finalNote)
    }

    /// マイナー曲：その年代・ジャンルのヒット歌手の、ランキングに入っていない曲
    private static func minorCandidates(settings: QuizSettings, hits: [HitSong], years: ClosedRange<Int>?)
        async throws -> ([Candidate], ClosedRange<Int>?, String?) {
        var artists: [(name: String, western: Bool)] = []
        if !settings.artists.isEmpty {
            // アーティストを選んでいるときは、その人たちのランキング外の曲
            artists = settings.artists.compactMap { HitList.artistByKey[$0] }.prefix(12).map { ($0.name, $0.western) }
        } else {
            for h in hits where !h.artist.isEmpty {
                let a = h.artist
                if !artists.contains(where: { TextMatch.artistMatches($0.name, a) }) { artists.append((a, h.western)) }
                if artists.count >= 8 { break }
            }
        }
        let needPreview = settings.source == .preview
        var pool: [Song] = []
        var anySuccess = false
        var lastError: String?

        for a in artists {
            do {
                let tracks = try await search(term: TextMatch.primaryArtistDisplay(a.name), attribute: "artistTerm",
                                              limit: 100, lang: a.western ? "en_us" : "ja_jp")
                anySuccess = true
                for t in tracks {
                    if let song = makeSong(t, needPreview: needPreview), TextMatch.artistMatches(song.artist, a.name) {
                        pool.append(song)
                    }
                }
            } catch { lastError = error.localizedDescription }
        }
        for seed in (settings.artists.isEmpty ? settings.genre.searchSeeds : []) {
            do {
                let tracks = try await search(term: seed, attribute: nil, limit: 200,
                                              lang: settings.genre == .westernPop ? "en_us" : "ja_jp")
                anySuccess = true
                pool.append(contentsOf: tracks.compactMap { makeSong($0, needPreview: needPreview) })
            } catch { lastError = error.localizedDescription }
        }
        if !anySuccess { throw SongProviderError.network(lastError ?? "不明なエラー") }

        // ヒット曲・ジャンル違い・カバー等を除く。
        // 年代を選んだときは、その10年以上前からヒットのある歌手の曲（昔の曲の再発売の可能性が高い）も除く
        let lower = years?.lowerBound
        let base = pool.filter { song in
            if let lower, let first = HitList.firstChartYear(artist: song.artist), first < lower - 10 { return false }
            return true
        }.filter { song in
            HitList.find(title: song.title, artist: song.artist) == nil
                && settings.effectiveGenre.matches(song.genreName)
                && (settings.artists.isEmpty || settings.artists.contains(TextMatch.primaryArtist(song.artist)))
                && !isAltVersion(song.title)
        }
        let (list, r, note) = widen(years, need: needed(settings)) { r -> (Int, [Candidate]) in
            var seen = Set<String>()
            var out: [Candidate] = []
            for song in base {
                if let r {
                    guard let y = song.year, r.contains(y) else { continue }
                }
                let key = TextMatch.core(song.title) + "|" + TextMatch.primaryArtist(song.artist)
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                out.append(Candidate(id: song.id, title: song.title, artist: song.artist, year: song.year, hit: nil, song: song))
            }
            return (out.count, out)
        }
        return (list, r, note)
    }

    /// ライブ・カラオケ・インスト等の別バージョン
    static func isAltVersion(_ title: String) -> Bool {
        let t = title.lowercased()
        let words = ["live", "instrumental", "inst.", "karaoke", "off vocal", "remix", "cover", "tv size", "tv ver",
                     "ライブ", "インスト", "カラオケ", "オフボーカル", "オルゴール", "リミックス", "カバー", "tvサイズ"]
        return words.contains { t.contains($0) }
    }

    /// 出題する曲を再生できる形にする。ヒット曲は、照合済みの原曲 ID で Apple から最新の情報を取る
    static func resolve(_ c: Candidate, settings: QuizSettings) async -> Song? {
        if let s = c.song { return s }
        guard let id = c.hit?.id ?? c.trackId, let t = await TrackLookup.shared.track(id) else { return nil }
        // Apple Music で配信されていない（購入のみの）曲は Apple Music モードでは再生できない
        if settings.source == .appleMusic, t.isStreamable == false { return nil }
        return makeSong(t, needPreview: settings.source == .preview, overrideYear: c.year)
    }

    static func makeSong(_ t: Track, needPreview: Bool, overrideYear: Int? = nil) -> Song? {
        guard t.kind == nil || t.kind == "song",
              let id = t.trackId, let title = t.trackName, let artist = t.artistName else { return nil }
        let preview = t.previewUrl.flatMap(URL.init(string:))
        if needPreview && preview == nil { return nil }
        return Song(
            id: "am-\(id)", title: title, artist: artist,
            year: overrideYear ?? t.releaseDate.flatMap { Int($0.prefix(4)) },
            genreName: t.primaryGenreName, trackCount: t.trackCount,
            storeID: String(id), previewURL: preview,
            storeURL: t.trackViewUrl.flatMap(URL.init(string:)),
            artworkURL: t.artworkUrl100.flatMap { URL(string: $0.replacingOccurrences(of: "100x100", with: "300x300")) },
            libraryID: nil,
            durationSeconds: t.trackTimeMillis.map { $0 / 1000 },
            albumName: t.collectionName)
    }

    static func search(term: String, attribute: String?, limit: Int, lang: String = "ja_jp") async throws -> [Track] {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        var items = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "country", value: "JP"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "lang", value: lang),
        ]
        if let attribute { items.append(URLQueryItem(name: "attribute", value: attribute)) }
        comps.queryItems = items
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw SongProviderError.network("HTTP \(http.statusCode)")
        }
        return try JSONDecoder().decode(SearchResponse.self, from: data).results
    }
}

extension TextMatch {
    /// 検索に使う曲名（サブタイトル等を除いた表示用の文字列）
    static func searchTitle(_ title: String) -> String {
        var t = title
        for sep in [" / ", "/", "〜", "~", " -", "(", "（", "【"] {
            if let r = t.range(of: sep), r.lowerBound > t.startIndex { t = String(t[..<r.lowerBound]) }
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// 検索に使う歌手名（feat. 等より前）
    static func primaryArtistDisplay(_ a: String) -> String {
        var s = a
        for sep in [" feat", " Feat", " featuring", " with ", " With ", "&", "×", "、", ",", " and ", "/"] {
            if let r = s.range(of: sep), r.lowerBound > s.startIndex { s = String(s[..<r.lowerBound]) }
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}

/// 照合済みの trackId から、Apple の曲情報（試聴URL・ジャケットなど）をまとめて取る
actor TrackLookup {
    static let shared = TrackLookup()

    private var cache: [Int: SongProvider.Track] = [:]
    private var missing = Set<Int>()

    /// まとめて先に取っておく（1回の通信で最大50曲）
    func prefetch(_ ids: [Int]) async {
        let need = Array(Set(ids.filter { cache[$0] == nil && !missing.contains($0) }))
        guard !need.isEmpty else { return }
        for chunk in stride(from: 0, to: need.count, by: 50).map({ Array(need[$0..<min($0 + 50, need.count)]) }) {
            var comps = URLComponents(string: "https://itunes.apple.com/lookup")!
            comps.queryItems = [
                URLQueryItem(name: "id", value: chunk.map(String.init).joined(separator: ",")),
                URLQueryItem(name: "country", value: "JP"),
                URLQueryItem(name: "entity", value: "song"),
                URLQueryItem(name: "lang", value: "ja_jp"),
            ]
            guard let url = comps.url else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 20
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let res = try? JSONDecoder().decode(SongProvider.SearchResponse.self, from: data) else { continue }
            var got = Set<Int>()
            for t in res.results {
                if let id = t.trackId, t.kind == nil || t.kind == "song" { cache[id] = t; got.insert(id) }
            }
            for id in chunk where !got.contains(id) { missing.insert(id) }
        }
    }

    func track(_ id: Int) async -> SongProvider.Track? {
        if let t = cache[id] { return t }
        if missing.contains(id) { return nil }
        await prefetch([id])
        return cache[id]
    }
}
