import Foundation
import AVFoundation
import UIKit

/// 読み上げる1かたまり（日本語か英語か、後ろの間）
struct Speech {
    enum Lang { case ja, en }
    let text: String
    var lang: Lang = .ja
    var pause: Double = 0

    static func ja(_ t: String, pause: Double = 0) -> Speech { Speech(text: t, lang: .ja, pause: pause) }
    static func en(_ t: String, pause: Double = 0) -> Speech { Speech(text: t, lang: .en, pause: pause) }

    /// 曲名・歌手名の読み上げ方
    /// - 読み（ふりがな）が分かっている名前は読みで読む
    /// - 洋楽は英語の声で読む
    /// - 日本の曲で英字の部分は英語の声、それ以外は日本語の声
    static func name(_ text: String, reading: String?, western: Bool) -> [Speech] {
        if let r = reading, !r.isEmpty { return [.ja(r)] }
        if western { return [.en(text)] }
        var out: [Speech] = []
        var buf = ""
        var bufLatin: Bool? = nil
        for ch in text {
            let latin: Bool? = ch.isASCII && ch.isLetter ? true : ((ch.isASCII && !ch.isLetter) ? nil : false)
            if let l = latin, let b = bufLatin, l != b {
                out.append(Speech(text: buf, lang: b ? .en : .ja))
                buf = ""
            }
            buf.append(ch)
            if let l = latin { bufLatin = l }
        }
        if !buf.isEmpty { out.append(Speech(text: buf, lang: (bufLatin ?? false) ? .en : .ja)) }
        return out
    }
}

/// 答えの読み上げ（iPhone に入っている、いちばん品質の高い声を使う）
@MainActor
final class Speaker {
    private let synth = AVSpeechSynthesizer()

    private static func bestVoice(_ lang: String) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == lang }
        return voices.first { $0.quality == .premium }
            ?? voices.first { $0.quality == .enhanced }
            ?? AVSpeechSynthesisVoice(language: lang)
    }
    private lazy var jaVoice = Speaker.bestVoice("ja-JP")
    private lazy var enVoice = Speaker.bestVoice("en-US")

    /// 品質の高い声（拡張・プレミアム）が入っているか
    static var hasHighQualityJapaneseVoice: Bool {
        AVSpeechSynthesisVoice.speechVoices().contains { $0.language == "ja-JP" && $0.quality != .default }
    }

    func say(_ text: String) { say([.ja(text)]) }

    func say(_ parts: [Speech]) {
        synth.stopSpeaking(at: .immediate)
        var queue: [AVSpeechUtterance] = []
        for p in parts {
            let t = p.text.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else {
                // 文字のないかたまりは「間」だけ：前の読み上げのあとに足す
                queue.last?.postUtteranceDelay += p.pause
                continue
            }
            let u = AVSpeechUtterance(string: t)
            u.voice = p.lang == .ja ? jaVoice : enVoice
            u.rate = p.lang == .ja ? 0.5 : 0.47
            u.pitchMultiplier = p.lang == .ja ? 1.05 : 1.0
            u.postUtteranceDelay = p.pause
            queue.append(u)
        }
        queue.forEach { synth.speak($0) }
    }

    func stop() { synth.stopSpeaking(at: .immediate) }
}

/// 番組風のステージ
struct Stage: Equatable {
    let title: String
    let subtitle: String
    let points: Int
    let introSeconds: Double
    let count: Int
}

/// 選択肢（曲名と歌手）
struct Choice: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
}

struct Question: Identifiable {
    let id = UUID()
    let candidate: Candidate
    let song: Song
    let choices: [Choice]
    /// この曲が前に出た日（出たことがなければ nil）
    var playedBefore: Int? = nil

    var answerTitle: String { candidate.title }
    var answerArtist: String { candidate.artist.isEmpty ? song.artist : candidate.artist }
    /// 「（歌手）の（曲名）」を読み上げ用に（読みが分かっていれば読みで）
    var spokenAnswer: [Speech] {
        let hit = candidate.hit
        let western = hit?.western ?? false
        let artist = Speech.name(answerArtist, reading: hit?.ra, western: western)
        let title = Speech.name(answerTitle, reading: hit?.rt, western: western)
        return artist + [.ja("の、", pause: 0.05)] + title
    }
}

enum Judgement: Equatable {
    case correct(points: Int)
    case wrong(picked: Choice, penalty: Int)
    case revealed   // 「答えを見る」ボタン
}

struct HistoryItem: Identifiable {
    let id = UUID()
    let stageTitle: String
    let title: String
    let artist: String
    let judgement: Judgement
    let tieUps: [TieUp]
}

@MainActor
final class QuizModel: ObservableObject {
    enum Phase: Equatable { case loading, stageIntro, preparing, ready, playing, waiting, judged, finished, failed(String) }

    @Published var phase: Phase = .loading
    @Published var stages: [Stage] = []
    @Published var stageIndex = 0
    @Published var numberInStage = 0          // 1 から
    @Published var current: Question?
    @Published var judgement: Judgement?
    @Published var score = 0
    @Published var misses = 0                 // 今のステージの✕の数
    @Published var disqualified = false       // 今のステージで失格
    @Published var playCount = 0
    @Published var playError: String?
    @Published var startLabel: String?
    @Published var tieUps: [TieUp] = []
    @Published var history: [HistoryItem] = []
    @Published var totalAsked = 0
    /// 年代を広げたときのお知らせ
    @Published var planNote: String?

    let settings: QuizSettings
    private let player = IntroPlayer()
    private let speaker = Speaker()
    private var extraSeconds: Double = 0

    private var plan = QuizPlan(famous: [], minor: [])
    private var queue: [Candidate] = []
    private var usedAnswerIDs = Set<String>()
    private var usedAnswerTitles = Set<String>()
    private var recentChoiceIDs: [String] = []
    private var nextQuestion: Question?
    private var prefetchTask: Task<Question?, Never>?

    init(settings: QuizSettings) {
        self.settings = settings
        player.currentModeIsPreview = settings.source == .preview
    }

    var stage: Stage? { stages.indices.contains(stageIndex) ? stages[stageIndex] : nil }
    var introLength: Double { (stage?.introSeconds ?? settings.introSeconds) + extraSeconds }
    var isShowRule: Bool { settings.rule == .show }

    // MARK: 準備

    func load() async {
        phase = .loading
        do {
            plan = try await SongProvider.makePlan(settings: settings)
            planNote = plan.note
            queue = Self.makeQueue(plan: plan, fame: settings.fame)
            stages = Self.makeStages(settings: settings, available: queue.count)
            stageIndex = 0; score = 0; history = []; totalAsked = 0
            usedAnswerIDs = []; usedAnswerTitles = []; recentChoiceIDs = []
            nextQuestion = nil; prefetchTask = nil
            beginStage()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private static func makeQueue(plan: QuizPlan, fame: Fame) -> [Candidate] {
        // 出たことのない曲 → 4日以上前に出た曲（古い順）→ 3日以内に出た曲（曲が足りないときだけ使われる）
        let played = RecentSongs.played()
        func sorted(_ list: [Candidate]) -> [Candidate] {
            var fresh: [Candidate] = [], old: [(Candidate, Int)] = [], cooling: [(Candidate, Int)] = []
            for c in list {
                guard let d = RecentSongs.lastPlayed(c, in: played) else { fresh.append(c); continue }
                if RecentSongs.isCoolingDown(day: d) { cooling.append((c, d)) } else { old.append((c, d)) }
            }
            return fresh + old.sorted { $0.1 < $1.1 }.map(\.0) + cooling.sorted { $0.1 < $1.1 }.map(\.0)
        }
        let f = sorted(plan.famous), m = sorted(plan.minor)
        switch fame {
        case .famous: return f
        case .minor: return m
        case .mix:
            var out: [Candidate] = []
            for i in 0..<max(f.count, m.count) {
                if i < f.count { out.append(f[i]) }
                if i < m.count { out.append(m[i]) }
            }
            return out
        }
    }

    private static func makeStages(settings: QuizSettings, available: Int) -> [Stage] {
        // 曲が少ないとき（アーティストを選んだときなど）は、ある曲の数だけ出題
        let n = max(1, min(settings.questionCount, available))
        let base = settings.introSeconds
        switch settings.rule {
        case .free:
            return [Stage(title: "フリープレイ", subtitle: "1問1点", points: 1, introSeconds: base, count: n)]
        case .show:
            let a = Int((Double(n) / 3).rounded(.up))
            let b = Int((Double(n - a) / 2).rounded(.up))
            let c = max(1, n - a - b)
            if settings.stopMode == .manual {
                return [
                    Stage(title: "イントロクイズ", subtitle: "正解で5点", points: 5, introSeconds: base, count: a),
                    Stage(title: "ウルトラ イントロクイズ", subtitle: "点数アップ！ 正解で10点", points: 10, introSeconds: base, count: b),
                    Stage(title: "超ウルトラ イントロクイズ", subtitle: "最後の勝負！ 正解で20点", points: 20, introSeconds: base, count: c),
                ]
            }
            return [
                Stage(title: "イントロクイズ", subtitle: "正解で5点", points: 5, introSeconds: base, count: a),
                Stage(title: "ウルトラ イントロクイズ", subtitle: "もっと短く！ 正解で10点", points: 10,
                      introSeconds: max(0.8, base * 0.5), count: b),
                Stage(title: "超ウルトラ イントロクイズ", subtitle: "ほぼ一音！ 正解で20点", points: 20,
                      introSeconds: 0.5, count: c),
            ]
        }
    }

    private func beginStage() {
        guard let st = stage else { finish(); return }
        numberInStage = 0
        misses = 0
        disqualified = false
        phase = .stageIntro
        let num = ["第1", "第2", "最終"]
        let label = stages.count == 1 ? "" : ((stageIndex == stages.count - 1 ? num[2] : num[min(stageIndex, 1)]) + "ステージ！ ")
        speaker.say("\(label)\(st.title)！ \(st.subtitle)！" + (isShowRule ? " 間違えるとマイナス5点。バツ2つで失格です。" : ""))
        prefetchNext()
    }

    /// ステージ紹介の画面から1問目へ
    func startStage() {
        speaker.stop()
        advanceToNextQuestion()
    }

    // MARK: 出題

    private func prefetchNext() {
        guard prefetchTask == nil, nextQuestion == nil else { return }
        prefetchTask = Task { [weak self] in
            guard let self else { return nil }
            let q = await self.buildQuestion()
            self.nextQuestion = q
            self.prefetchTask = nil
            return q
        }
    }

    private func advanceToNextQuestion() {
        guard let st = stage else { finish(); return }
        if numberInStage >= st.count || disqualified {
            stageIndex += 1
            beginStage()
            return
        }
        resetQuestionState()
        phase = .preparing
        Task {
            var q = nextQuestion
            nextQuestion = nil
            if q == nil {
                if let t = prefetchTask { q = await t.value; nextQuestion = nil }
                else { q = await buildQuestion() }
            }
            prefetchTask = nil
            // 出題する前に曲を読み込んでおく。読み込めない曲（配信が止まった・地域で聴けない等）は
            // エラーを出さずに別の曲に差し替える
            var skipped = 0
            while let cand = q, !(await player.prepare(cand.song)) {
                skipped += 1
                q = skipped <= 15 ? await buildQuestion() : nil
            }
            guard let q else {
                // もう出せる曲がない
                finish()
                return
            }
            current = q
            numberInStage += 1
            totalAsked += 1
            RecentSongs.add(q.candidate, trackID: q.song.storeID.flatMap({ Int($0) }))
            phase = .ready
            let qid = q.id
            // 作品名：同梱データ（Wikipedia から集めたもの・アニソンランキングの出典）→ なければその場で調べる
            let stored = q.candidate.hit?.storedTieUps ?? []
            tieUps = stored
            let animeHint = settings.effectiveGenre == .anime || q.candidate.hit?.isAnime == true
                || Genre.anime.aliases.contains(Genre.normalize(q.song.genreName))
            if !stored.contains(where: { $0.kind == .anime || $0.kind == .movie }) || stored.isEmpty {
                Task {
                    let t = await TieUpLookup.shared.tieUps(for: q.song, animeHint: animeHint)
                    if current?.id == qid { tieUps = TieUpLookup.merge(stored, t) }
                }
            }
            if usesVocalStart { Task { _ = await LyricsTiming.shared.vocalStart(for: q.song) } }
            prefetchNext()
        }
    }

    /// 次の問題を作る（ヒット曲は Apple の曲データと照合して、再生できたものだけ出題）
    private func buildQuestion() async -> Question? {
        var tries = 0
        var deferred = 0
        // 照合済みの曲はまとめて Apple から情報を取っておく（通信1回で最大50曲）
        await TrackLookup.shared.prefetch(queue.prefix(40).compactMap { $0.hit?.id })
        while !queue.isEmpty && tries < 40 {
            let c = queue.removeFirst()
            let titleKey = TextMatch.core(c.title)
            guard !usedAnswerIDs.contains(c.id), !usedAnswerTitles.contains(titleKey) else { continue }
            tries += 1
            // 3日以内に出た曲は、まだ出ていない曲が残っている間は後ろに回す
            let played = RecentSongs.played()
            let before = RecentSongs.lastPlayed(c, in: played)
            if RecentSongs.isCoolingDown(day: before),
               queue.contains(where: { !RecentSongs.isCoolingDown(day: RecentSongs.lastPlayed($0, in: played)) && !usedAnswerTitles.contains(TextMatch.core($0.title)) }) {
                queue.append(c)
                tries -= 1
                deferred += 1
                if deferred > 400 { break }
                continue
            }
            guard let song = await SongProvider.resolve(c, settings: settings) else { continue }
            // Apple の曲番号でも確認（同じ曲が別の書き方で入っている場合）
            if let sid = song.storeID.flatMap({ Int($0) }), let k = RecentSongs.idKey(sid),
               RecentSongs.isCoolingDown(day: played[k]), before == nil,
               queue.contains(where: { RecentSongs.lastPlayed($0, in: played) == nil }) {
                continue
            }
            usedAnswerIDs.insert(c.id)
            usedAnswerTitles.insert(titleKey)
            var q = Question(candidate: c, song: song, choices: makeChoices(for: c, song: song))
            q.playedBefore = before ?? song.storeID.flatMap({ Int($0) }).flatMap({ RecentSongs.idKey($0) }).flatMap({ played[$0] })
            return q
        }
        return nil
    }

    /// 選択肢：同じ種類（有名/マイナー）の曲から。これまでの答えと、直前に出た選択肢は使わない
    private func makeChoices(for answer: Candidate, song: Song) -> [Choice] {
        let samePool = answer.isHit ? plan.famous : plan.minor
        let otherPool = answer.isHit ? plan.minor : plan.famous
        let answerCore = TextMatch.core(answer.title)
        var picked: [Candidate] = []

        // 選択肢も日をまたいで記録し、3日以内に答え・選択肢に出た曲はなるべく使わない
        let playedDays = RecentSongs.played()
        let choiceDays = RecentSongs.choiceDays()
        func freshness(_ c: Candidate) -> Int {
            // 0 = 出たことがない、1 = 4日以上前、2 = 3日以内に選択肢、3 = 3日以内に答え
            let p = RecentSongs.lastPlayed(c, in: playedDays)
            let ch = RecentSongs.lastPlayed(c, in: choiceDays)
            if RecentSongs.isCoolingDown(day: p) { return 3 }
            if RecentSongs.isCoolingDown(day: ch) { return 2 }
            if p != nil || ch != nil { return 1 }
            return 0
        }
        func fill(from pool: [Candidate], maxLevel: Int) {
            for c in pool.shuffled() where picked.count < 3 {
                let core = TextMatch.core(c.title)
                guard c.id != answer.id, core != answerCore, !c.artist.isEmpty,
                      !usedAnswerIDs.contains(c.id), !usedAnswerTitles.contains(core),
                      !recentChoiceIDs.contains(c.id) || maxLevel >= 3,
                      freshness(c) <= maxLevel,
                      !picked.contains(where: { TextMatch.core($0.title) == core }) else { continue }
                picked.append(c)
            }
        }
        for level in 0...3 {
            fill(from: samePool, maxLevel: level)
            fill(from: otherPool, maxLevel: level)
            // アーティストや順位で絞って曲が少ないときは、同じ年代のほかのヒット曲から選択肢を作る
            fill(from: plan.decoys, maxLevel: level)
            if picked.count >= 3 { break }
        }

        recentChoiceIDs.append(contentsOf: picked.map(\.id))
        if recentChoiceIDs.count > 60 { recentChoiceIDs.removeFirst(recentChoiceIDs.count - 60) }
        RecentSongs.addChoices(picked)

        let all = picked.map { Choice(id: $0.id, title: $0.title, artist: $0.artist) }
            + [Choice(id: answer.id, title: answer.title, artist: answer.artist.isEmpty ? song.artist : answer.artist)]
        return all.shuffled()
    }

    private func resetQuestionState() {
        judgement = nil
        playCount = 0
        isPaused = false
        listenedBefore = 0
        playStartedAt = nil
        extraSeconds = 0
        playError = nil
        startLabel = nil
        tieUps = []
        current = nil
    }

    // MARK: 再生

    private var usesVocalStart: Bool { settings.startFromVocal && settings.source != .preview }

    /// 再生開始位置：歌い出しの約1.5秒前（歌詞データが無ければ曲の頭）
    private func startTime(for song: Song) async -> Double {
        guard usesVocalStart else { return 0 }
        if let v = await LyricsTiming.shared.vocalStart(for: song), v > 2 {
            startLabel = "歌い出しから"
            return max(0, v - 1.5)
        }
        startLabel = "歌詞データが無いため曲の頭から"
        return 0
    }

    /// 自分で止めるモードか
    var isManualStop: Bool { settings.stopMode == .manual }
    /// 自分で止めるモードで、途中で止めている状態
    @Published var isPaused = false
    /// 聴いた秒数の表示用（今回の再生を始めた時刻と、それまでに聴いた秒数）
    @Published var playStartedAt: Date?
    @Published var listenedBefore: Double = 0
    private var endWatch: Task<Void, Never>?

    /// 「ドン！」：イントロを流す（自分で止めるモードは、止めるまで流れ続ける）
    func play() {
        guard let q = current, phase == .ready || phase == .waiting else { return }
        speaker.stop()
        playError = nil
        isPaused = false
        listenedBefore = 0
        playStartedAt = nil
        phase = .playing
        let length: Double? = isManualStop ? nil : introLength
        Task {
            do {
                let start = await startTime(for: q.song)
                guard phase == .playing else { return }
                do {
                    try await player.playIntro(q.song, from: start, seconds: length)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // 一度だけ読み込み直してやり直す
                    guard phase == .playing, await player.prepare(q.song), phase == .playing else { throw error }
                    try await player.playIntro(q.song, from: start, seconds: length)
                }
                guard phase == .playing else { player.stop(); return }
                playCount += 1
                playStartedAt = Date()
                if let length {
                    try? await Task.sleep(nanoseconds: UInt64(length * 1_000_000_000))
                    if phase == .playing { phase = .waiting; markStopped() }
                } else {
                    watchForEnd()
                }
            } catch is CancellationError {
            } catch {
                playError = error.localizedDescription
                if phase == .playing { phase = .waiting }
            }
        }
    }

    /// 「ストップ」：流れている曲を止める
    func stopPlayback() {
        guard phase == .playing else { return }
        player.cancel()
        markStopped()
        isPaused = playCount > 0
        phase = .waiting
    }

    /// 「つづきを流す」：止めたところから再開
    func resumePlayback() {
        guard current != nil, phase == .waiting, isPaused else { return }
        speaker.stop()
        player.resume(for: nil)
        isPaused = false
        playStartedAt = Date()
        phase = .playing
        watchForEnd()
    }

    private func markStopped() {
        endWatch?.cancel()
        if let t = playStartedAt { listenedBefore += Date().timeIntervalSince(t) }
        playStartedAt = nil
    }

    /// 曲（試聴音源は30秒）が最後まで流れたら止まった状態にする
    private func watchForEnd() {
        endWatch?.cancel()
        endWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            while let self, !Task.isCancelled, self.phase == .playing {
                if !self.player.isPlaying {
                    self.markStopped()
                    self.isPaused = false
                    self.phase = .waiting
                    return
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    /// 「+1秒で聴く」（フリープレイのみ）
    func playLonger() {
        extraSeconds += 1
        play()
    }

    // MARK: 回答

    var canAnswer: Bool {
        (phase == .playing || phase == .waiting || (phase == .ready && playError != nil))
    }

    func answer(_ pick: Choice) {
        guard let q = current, canAnswer else { return }
        player.stop()
        markStopped()
        let pts = stage?.points ?? 1
        let ok = pick.id == q.candidate.id
        var line: [Speech]
        if ok {
            score += pts
            judgement = .correct(points: pts)
            line = [.ja("ピンポーン！", pause: 0.15), .ja("正解！", pause: 0.25), .ja("答えは、", pause: 0.1)]
                + q.spokenAnswer + [.ja("、でした！")]
        } else {
            let penalty = isShowRule ? 5 : 0
            score -= penalty
            misses += 1
            judgement = .wrong(picked: pick, penalty: penalty)
            line = [.ja("ブブー！", pause: 0.15), .ja("残念！", pause: 0.25), .ja("正解は、", pause: 0.1)]
                + q.spokenAnswer + [.ja("、でした。")]
            if isShowRule && misses >= 2 {
                disqualified = true
                score = 0
                line += [.ja("バツが2つで失格！", pause: 0.15), .ja("得点は没収です。")]
            }
        }
        line += tieUpSpeech
        finishQuestion(judgement!, speech: line)
        UINotificationFeedbackGenerator().notificationOccurred(ok ? .success : .error)
    }

    /// 「答えを見る」ボタン（点数は動かない）
    func reveal() {
        guard let q = current, phase != .judged, phase != .preparing else { return }
        player.stop()
        markStopped()
        judgement = .revealed
        let line: [Speech] = [.ja("答えは、", pause: 0.1)] + q.spokenAnswer + [.ja("、でした！")] + tieUpSpeech
        finishQuestion(.revealed, speech: line)
    }

    /// 「アニメ、○○、で使われた曲です」
    private var tieUpSpeech: [Speech] {
        guard let t = tieUps.first else { return [] }
        return [.ja("", pause: 0.3), .ja("\(t.kind.rawValue)、", pause: 0.05)]
            + Speech.name(t.name, reading: nil, western: false) + [.ja("、で使われた曲です。")]
    }

    private func finishQuestion(_ j: Judgement, speech: [Speech]) {
        guard let q = current else { return }
        history.append(HistoryItem(stageTitle: stage?.title ?? "", title: q.answerTitle, artist: q.answerArtist,
                                   judgement: j, tieUps: tieUps))
        phase = .judged
        speaker.say(speech)
    }

    /// 答え合わせの後に続きを聴く
    /// 答え合わせのあとの「続きを聴く」で流れているか
    @Published var listeningMore = false

    /// 答え合わせの後に続きを聴く（曲の最後まで流れる）。流れているときに押すと止める
    func listenMore() {
        speaker.stop()
        if listeningMore {
            player.stop()
            listeningMore = false
            return
        }
        player.resume(for: nil)
        listeningMore = true
        endWatch?.cancel()
        endWatch = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            while let self, !Task.isCancelled, self.listeningMore {
                if !self.player.isPlaying { self.listeningMore = false; return }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    func next() {
        listeningMore = false
        endWatch?.cancel()
        player.stop()
        speaker.stop()
        advanceToNextQuestion()
    }

    private func finish() {
        player.stop()
        phase = .finished
        speaker.say("結果発表！ \(totalAsked)問で、\(score)点でした！")
    }

    func quit() {
        endWatch?.cancel()
        prefetchTask?.cancel()
        player.stop()
        speaker.stop()
    }
}

/// 最近出題した曲（この iPhone の中だけに保存。古い順）
/// 出た曲・選択肢の記録（この iPhone に保存）
/// 出題した曲は、出た日を入れて3日間（その日・翌日・翌々日）は出さない。曲が足りないとき（TOP10だけ など）だけ例外
enum RecentSongs {
    static let cooldownDays = 3
    private static let storeKey = "introdon.playedDays"      // [曲のキー: 出た日（日数）]
    private static let choiceKey = "introdon.choiceDays"     // [曲のキー: 選択肢に出た日]
    private static let oldKey = "introdon.recentSongs"       // 前の版の記録（並び順だけ）
    private static let limit = 4000

    static func key(_ c: Candidate) -> String {
        TextMatch.core(c.title) + "|" + TextMatch.primaryArtist(c.artist)
    }

    /// 今日の日数（この iPhone の日付で数える）
    static var today: Int {
        let d = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let utc = Calendar(identifier: .gregorian)
        var c = utc
        c.timeZone = TimeZone(identifier: "UTC")!
        let date = c.date(from: d) ?? Date()
        return Int(date.timeIntervalSince1970 / 86400)
    }

    private static func loadDict(_ k: String) -> [String: Int] {
        (UserDefaults.standard.dictionary(forKey: k) as? [String: Int]) ?? [:]
    }

    private static func save(_ d: [String: Int], _ k: String) {
        var d = d
        if d.count > limit {
            // 古いものから消す
            let keep = d.sorted { $0.value > $1.value }.prefix(limit)
            d = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(d, forKey: k)
    }

    /// 出た日（出たことがなければ nil）。前の版の記録は「ずっと前に出た曲」として扱う
    static func played() -> [String: Int] {
        var d = loadDict(storeKey)
        let old = UserDefaults.standard.stringArray(forKey: oldKey) ?? []
        for (i, k) in old.enumerated() where d[k] == nil { d[k] = i - old.count - 100_000 }
        // 前の版の記録（曲名|歌手）からも曲名だけのキーを作る
        for (k, v) in d where !k.hasPrefix("t:") && !k.hasPrefix("id:") {
            guard let t = k.split(separator: "|", maxSplits: 1).first.map(String.init), !t.isEmpty else { continue }
            let tk = "t:" + t
            d[tk] = max(d[tk] ?? v, v)
        }
        return d
    }

    /// 曲名だけのキー（歌手名の書き方が違っても同じ曲として扱う）と Apple の曲番号のキー
    static func titleKey(_ c: Candidate) -> String { "t:" + TextMatch.core(c.title) }
    static func idKey(_ id: Int?) -> String? { id.map { "id:\($0)" } }

    static func add(_ c: Candidate, trackID: Int? = nil) {
        var d = loadDict(storeKey)
        let t = today
        d[key(c)] = t
        d[titleKey(c)] = t
        if let k = idKey(trackID ?? c.hit?.id ?? c.trackId) { d[k] = t }
        save(d, storeKey)
    }

    /// 出た日のいちばん新しい日（曲名＋歌手・曲名だけ・Apple の曲番号のどれかが合えば同じ曲）
    static func lastPlayed(_ c: Candidate, in d: [String: Int]) -> Int? {
        var keys = [key(c), titleKey(c)]
        if let k = idKey(c.hit?.id ?? c.trackId) { keys.append(k) }
        return keys.compactMap { d[$0] }.max()
    }

    static func choiceDays() -> [String: Int] { loadDict(choiceKey) }

    static func addChoices(_ cs: [Candidate]) {
        var d = loadDict(choiceKey)
        let t = today
        for c in cs { d[key(c)] = t; d[titleKey(c)] = t }
        save(d, choiceKey)
    }

    /// 3日以内に出たか
    static func isCoolingDown(day: Int?) -> Bool {
        guard let day else { return false }
        return today - day < cooldownDays
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: storeKey)
        UserDefaults.standard.removeObject(forKey: choiceKey)
        UserDefaults.standard.removeObject(forKey: oldKey)
    }

    static var cooldownCount: Int {
        played().filter { $0.key.hasPrefix("t:") && isCoolingDown(day: $0.value) }.count
    }
}
