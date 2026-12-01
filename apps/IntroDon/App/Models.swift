import Foundation

// MARK: - 曲の出どころ

enum MusicSource: String, CaseIterable, Identifiable {
    case library      // iPhone のミュージック（ライブラリ）
    case appleMusic   // Apple Music カタログ（加入者向け・曲の頭から再生）
    case preview      // Apple の 30 秒試聴音源（無料・曲の途中から始まることがある）

    var id: String { rawValue }

    var label: String {
        switch self {
        case .library: return "iPhoneのミュージック"
        case .appleMusic: return "Apple Music"
        case .preview: return "試聴音源（無料）"
        }
    }

    var icon: String {
        switch self {
        case .library: return "iphone"
        case .appleMusic: return "music.note"
        case .preview: return "headphones"
        }
    }

    var detail: String {
        switch self {
        case .library:
            return "iPhoneに入っている曲で出題します。本物のイントロで遊べます。"
        case .appleMusic:
            return "Apple Musicの曲で出題します。Apple Musicの加入が必要です。"
        case .preview:
            return "Appleの30秒試聴音源を使います。加入不要ですが、イントロではなくサビ等から始まる曲があります。"
        }
    }
}

// MARK: - 遊び方（番組ルール / フリープレイ）

enum RuleMode: String, CaseIterable, Identifiable {
    case show, free

    var id: String { rawValue }

    var label: String {
        switch self {
        case .show: return "📺 番組ルール"
        case .free: return "🎵 フリープレイ"
        }
    }

    var detail: String {
        switch self {
        case .show:
            return "イントロ（5点）→ウルトラ（10点）→超ウルトラ（20点）の3ステージ。だんだん短くなります。お手つき・不正解は−5点で✕がつき、1ステージで✕2つになると失格（得点は0点に没収）。"
        case .free:
            return "1問1点。間違えても減点なし。「+1秒で聴く」も使えます。"
        }
    }
}

// MARK: - ジャンル

enum Genre: String, CaseIterable, Identifiable {
    case all, jpop, anime, rock, enka, westernPop, hiphop, dance

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "全ジャンル"
        case .jpop: return "J-POP"
        case .anime: return "アニメ"
        case .rock: return "ロック"
        case .enka: return "演歌・歌謡曲"
        case .westernPop: return "洋楽"
        case .hiphop: return "ヒップホップ"
        case .dance: return "ダンス"
        }
    }

    var emoji: String {
        switch self {
        case .all: return "🎵"
        case .jpop: return "🎤"
        case .anime: return "📺"
        case .rock: return "🎸"
        case .enka: return "🎙️"
        case .westernPop: return "🌎"
        case .hiphop: return "🧢"
        case .dance: return "🪩"
        }
    }

    /// Apple のジャンル名（英語・日本語表記の両方）と完全一致で判定する
    var aliases: [String] {
        switch self {
        case .all, .westernPop: return []
        case .jpop: return ["j-pop", "jポップ", "j-ポップ"]
        case .anime: return ["anime", "アニメ"]
        case .rock: return ["rock", "ロック", "alternative", "オルタナティブ", "hard rock", "ハードロック", "j-rock", "jロック",
                            "metal", "メタル", "punk", "パンク", "heavy metal", "ヘヴィメタル"]
        case .enka: return ["enka", "演歌", "kayokyoku", "歌謡曲", "kayokyoku/enka"]
        case .hiphop: return ["hip-hop/rap", "ヒップホップ/ラップ", "hip-hop", "ヒップホップ", "rap", "ラップ",
                              "j-hip-hop", "jヒップホップ"]
        case .dance: return ["dance", "ダンス", "electronic", "エレクトロニック", "j-dance", "jダンス", "house", "ハウス", "disco", "ディスコ"]
        }
    }

    /// マイナー曲を探すときの検索語（ヒット曲リストに歌手がいない場合の予備）
    var searchSeeds: [String] {
        switch self {
        case .all: return ["J-POP", "ロック"]
        case .jpop: return ["J-POP"]
        case .anime: return ["アニメ", "アニソン"]
        case .rock: return ["ロック"]
        case .enka: return ["演歌", "歌謡曲"]
        case .westernPop: return ["Pop", "洋楽"]
        case .hiphop: return ["ヒップホップ"]
        case .dance: return ["ダンス"]
        }
    }

    /// Apple のジャンル名で判定（洋楽・全ジャンルは常に true）
    func matches(_ genreName: String?) -> Bool {
        if self == .all || self == .westernPop { return true }
        let g = Genre.normalize(genreName)
        guard !g.isEmpty else { return false }
        return aliases.contains(g)
    }

    /// Apple のジャンル名を比べやすくする（全角の「／」などを半角に、小文字に）
    static func normalize(_ name: String?) -> String {
        (name ?? "").precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespaces).lowercased()
    }
}

// MARK: - 年代（5年ごと）

struct Era: Hashable, Identifiable {
    /// nil = 全年代
    let start: Int?
    /// 5 = 前半・後半、10 = その年代まるごと
    let length: Int

    init(start: Int?, length: Int = 5) {
        self.start = start
        self.length = length
    }

    var id: String { start.map { "\($0)-\(length)" } ?? "all" }

    static let all = Era(start: nil)
    static func decade(_ d: Int) -> Era { Era(start: d, length: 10) }
    static let buckets: [Era] = stride(from: 1970, through: 2025, by: 5).map { Era(start: $0) }
    static let choices: [Era] = [.all] + buckets

    var years: ClosedRange<Int>? {
        guard let s = start else { return nil }
        return s...(s + length - 1)
    }

    var label: String {
        guard let s = start else { return "全年代" }
        let decade = s / 10 * 10
        if length >= 10 { return decade < 2000 ? "\(decade % 100)年代" : "\(decade)年代" }
        let half = s % 10 == 0 ? "前半" : "後半"
        if decade < 2000 { return "\(decade % 100)年代\(half)" }
        return "\(decade)年代\(half)"
    }

    var rangeLabel: String {
        guard let r = years else { return "" }
        return "\(r.lowerBound)〜\(r.upperBound)"
    }

    func matches(_ year: Int?) -> Bool {
        guard let range = years else { return true }
        guard let year else { return false }
        return range.contains(year)
    }
}

// MARK: - 有名 / マイナー

enum Fame: String, CaseIterable, Identifiable {
    case famous, minor, mix

    var id: String { rawValue }

    var label: String {
        switch self {
        case .famous: return "有名な曲"
        case .minor: return "マイナーな曲"
        case .mix: return "ミックス"
        }
    }

    var detail: String {
        switch self {
        case .famous:
            return "年間ランキング上位のヒット曲（オリコン年間シングル／Billboard JAPAN年間HOT100／米Billboard Hot 100 1位／アニソンランキング）から、上位の曲ほど多めに出題。ジャンルはAppleのジャンル名で分けます。"
        case .minor:
            return "その年代のヒット歌手のアルバム曲など、ランキングに入っていない曲から出題。"
        case .mix:
            return "有名な曲とマイナーな曲を半分ずつ出題。"
        }
    }
}

// MARK: - 曲

struct Song: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let year: Int?
    let genreName: String?
    let trackCount: Int?
    /// Apple Music / iTunes の曲 ID（Apple Music 再生用）
    let storeID: String?
    /// 30 秒試聴の URL
    let previewURL: URL?
    /// Apple Music で開くリンク
    let storeURL: URL?
    let artworkURL: URL?
    /// iPhone ライブラリの曲 ID
    let libraryID: UInt64?
    /// 曲の長さ（秒）。歌詞データの照合に使う
    let durationSeconds: Double?
    /// Apple のアルバム名（「TVアニメ『○○』オープニングテーマ」のように作品名が入っていることがある）
    var albumName: String? = nil

    var answerText: String { "\(artist)の「\(title)」" }
    var spokenAnswer: String { "\(artist)の、\(title)" }
}

// MARK: - 曲の止め方

enum StopMode: String, CaseIterable, Identifiable {
    case manual, auto

    var id: String { rawValue }

    var label: String {
        switch self {
        case .manual: return "⏹ 自分で止める"
        case .auto: return "⏱ 秒数で自動で止める"
        }
    }

    var detail: String {
        switch self {
        case .manual: return "「ドン！」で曲が流れ続けます。歌い出しまで聴いたら「ストップ」で止めて答えます。「つづきを流す」で再開もできます。"
        case .auto: return "決めた秒数だけ流れて自動で止まります。"
        }
    }
}

// MARK: - 生まれ年でイントロドン

/// 「この生まれ年の人なら知っている曲」。小学5年生（10歳）〜高校卒業（18歳）の年のヒット曲だけを使う
/// 年代モードで出題する年の範囲（年齢ボタン × いつごろ で決まる）
struct BirthRange: Hashable, Identifiable {
    let label: String
    let years: ClosedRange<Int>
    let stage: LifeStage

    var id: String { label + "\(years)" }
    var rangeLabel: String { "\(years.lowerBound)年〜\(years.upperBound)年のヒット曲（\(stage.label)）" }
}

/// いつごろのヒット曲か
enum LifeStage: String, CaseIterable, Identifiable {
    case kid, teen, young

    var id: String { rawValue }
    var label: String {
        switch self {
        case .kid: return "小学生のころ"
        case .teen: return "中高生のころ"
        case .young: return "18〜22歳のころ"
        }
    }
    /// その年の年齢
    var ages: ClosedRange<Int> {
        switch self {
        case .kid: return 6...12
        case .teen: return 13...18
        case .young: return 18...22
        }
    }
}

/// 今の年齢のボタン（2歳ごと）
struct AgeGroup: Hashable, Identifiable {
    let from: Int
    let to: Int

    var id: Int { from }
    var label: String { "\(from)・\(to)歳" }

    /// 年代ごとのボタン（20代・30代が中心）
    static let decades: [(title: String, groups: [AgeGroup])] = [
        ("10代後半", [AgeGroup(from: 16, to: 17), AgeGroup(from: 18, to: 19)]),
        ("20代", stride(from: 20, through: 28, by: 2).map { AgeGroup(from: $0, to: $0 + 1) }),
        ("30代", stride(from: 30, through: 38, by: 2).map { AgeGroup(from: $0, to: $0 + 1) }),
        ("40代", stride(from: 40, through: 48, by: 2).map { AgeGroup(from: $0, to: $0 + 1) }),
    ]

    static var currentYear: Int { Calendar(identifier: .gregorian).component(.year, from: Date()) }

    /// 生まれ年（誕生日の前後で1年ずれるので、to 歳の人の早いほう〜from 歳の人の遅いほう）
    func birthYears(now: Int = AgeGroup.currentYear) -> ClosedRange<Int> { (now - to - 1)...(now - from) }

    var birthLabel: String {
        let b = birthYears()
        return "\(b.lowerBound)〜\(b.upperBound % 100)年生まれ"
    }

    /// その時期のヒット曲の年（ランキングがある年まで）。曲の年が1年もなければ nil
    func range(for stage: LifeStage, latest: Int) -> BirthRange? {
        let b = birthYears()
        let lo = b.lowerBound + stage.ages.lowerBound
        let hi = min(b.upperBound + stage.ages.upperBound, latest)
        guard lo <= hi else { return nil }
        return BirthRange(label: "\(label)（\(stage.label)）", years: lo...hi, stage: stage)
    }
}

// MARK: - 順位で選ぶ

enum RankLimit: String, CaseIterable, Identifiable {
    case top10, top30, all

    var id: String { rawValue }

    var label: String {
        switch self {
        case .top10: return "TOP10だけ"
        case .top30: return "TOP30まで"
        case .all: return "100位まで"
        }
    }

    var detail: String {
        switch self {
        case .top10: return "年間ランキング10位以内（米Billboardは1位の曲）だけ。みんな知ってる超有名曲"
        case .top30: return "年間ランキング30位以内。有名曲を中心に少し幅広く"
        case .all: return "年間ランキング100位まで＋アニソンの投票企画・ジャンル別ランキングの曲。ちょっと難しい曲も出ます"
        }
    }

    /// 順位 r（0 = 順位のない投票企画など）がこの範囲に入るか
    func allows(_ r: Int) -> Bool {
        switch self {
        case .top10: return (1...10).contains(r)
        case .top30: return (1...30).contains(r)
        case .all: return true
        }
    }
}

/// 有名な曲の絞り込み（順位・アーティスト）
struct SongFilter: Hashable {
    var rank: RankLimit = .all
    /// 選んだアーティスト（TextMatch.primaryArtist のキー）。空 = すべて
    var artists: Set<String> = []

    static let none = SongFilter()
    /// 選択肢（ハズレの曲）用：順位もアーティストも絞らない
    var forDecoys: SongFilter { SongFilter() }
}

struct QuizSettings {
    var source: MusicSource = .library
    var genre: Genre = .all
    var era: Era = .all
    var fame: Fame = .famous
    var rule: RuleMode = .show
    var introSeconds: Double = 3
    var questionCount: Int = 10
    /// true = 歌い出し（最初の歌詞）の少し前から再生 / false = 曲の頭から
    var startFromVocal: Bool = true
    var stopMode: StopMode = .manual
    /// 生まれ年モード（nil = ふつうのモード）
    var birth: BirthRange? = nil
    /// 順位で選ぶ
    var rank: RankLimit = .all
    /// アーティストで選ぶ（空 = すべて）
    var artists: Set<String> = []
    /// 検索欄で選んだテーマ・作品（nil = ふつうのモード）
    var search: SearchTarget? = nil

    var filter: SongFilter { SongFilter(rank: rank, artists: artists) }
    /// アーティストを選んでいるときはジャンルで絞らない
    var effectiveGenre: Genre { artists.isEmpty ? genre : .all }
}
