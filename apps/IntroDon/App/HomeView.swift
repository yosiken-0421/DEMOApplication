import SwiftUI

struct HomeView: View {
    @State private var settings = QuizSettings()
    @State private var playing = false
    @State private var launch = QuizSettings()
    @State private var age: AgeGroup? = nil
    @State private var stage: LifeStage = .teen
    @State private var logoBounce = false
    @State private var showArtistPicker = false
    @State private var query = ""
    @State private var picked: SearchTarget? = nil
    @State private var soundQuiz = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            Theme.background
            ScrollView {
                VStack(spacing: 22) {
                    header
                    searchCard
                    soundCard
                    card {
                        SectionTitle(text: "どこの曲で遊ぶ？")
                        VStack(spacing: 8) {
                            ForEach(MusicSource.allCases) { s in sourceRow(s) }
                        }
                    }
                    birthCard
                    card {
                        SectionTitle(text: "遊び方")
                        FlowLayout {
                            ForEach(RuleMode.allCases) { m in
                                Chip(text: m.label, selected: settings.rule == m) { settings.rule = m }
                            }
                        }
                        Text(settings.rule.detail)
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    card {
                        SectionTitle(text: "アーティストで選ぶ")
                        artistRow
                        SectionTitle(text: "ジャンル").padding(.top, 6)
                        if settings.artists.isEmpty {
                            FlowLayout {
                                ForEach(Genre.allCases) { g in
                                    let enough = genreAvailable(g)
                                    Chip(text: "\(g.emoji) \(g.label)", selected: settings.genre == g && enough) { settings.genre = g }
                                        .disabled(!enough)
                                        .opacity(enough ? 1 : 0.3)
                                }
                            }
                        } else {
                            Text("アーティストを選んでいるときは、ジャンルでは絞りません。")
                                .font(.caption).foregroundStyle(.white.opacity(0.6))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        SectionTitle(text: "年代").padding(.top, 6)
                        Chip(text: "全年代", selected: settings.era == .all) { settings.era = .all }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(spacing: 6) {
                            ForEach(Array(stride(from: 1970, through: 2020, by: 10)), id: \.self) { decade in
                                HStack(spacing: 8) {
                                    Text(decade < 2000 ? "\(decade % 100)年代" : "\(decade)年代")
                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                        .frame(width: 70, alignment: .leading)
                                        .opacity(0.8)
                                    Chip(text: "全部", selected: settings.era == .decade(decade)) { settings.era = .decade(decade) }
                                    ForEach([decade, decade + 5], id: \.self) { y in
                                        let e = Era(start: y)
                                        Chip(text: y % 10 == 0 ? "前半" : "後半", selected: settings.era == e) { settings.era = e }
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        if !genreAvailable(settings.genre) {
                            Text("この年代は「\(settings.genre.label)」の有名な曲が少ないので、別のジャンルを選んでください。")
                                .font(.caption.bold()).foregroundStyle(Theme.gold)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let r = settings.era.years {
                            Text("\(r.lowerBound)年〜\(r.upperBound)年")
                                .font(.caption).foregroundStyle(.white.opacity(0.6))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        SectionTitle(text: "有名な曲 / マイナーな曲").padding(.top, 6)
                        FlowLayout {
                            ForEach(Fame.allCases) { f in
                                Chip(text: f.label, selected: settings.fame == f) { settings.fame = f }
                            }
                        }
                        Text(settings.fame.detail)
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if settings.fame != .minor {
                            SectionTitle(text: "順位で選ぶ（有名な曲）").padding(.top, 6)
                            FlowLayout {
                                ForEach(RankLimit.allCases) { r in
                                    Chip(text: r.label, selected: settings.rank == r) { settings.rank = r }
                                }
                            }
                            Text(settings.rank.detail)
                                .font(.caption).foregroundStyle(.white.opacity(0.6))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if settings.source != .library && settings.fame != .minor {
                            let n = HitList.countForEra(genre: settings.effectiveGenre, era: settings.era, filter: settings.filter)
                            Text("この条件の有名な曲：\(n)曲")
                                .font(.caption.bold()).foregroundStyle(Theme.cyan)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    card {
                        SectionTitle(text: "曲の止め方")
                        FlowLayout {
                            ForEach(StopMode.allCases) { m in
                                Chip(text: m.label, selected: settings.stopMode == m) { settings.stopMode = m }
                            }
                        }
                        Text(settings.stopMode.detail)
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if settings.stopMode == .auto {
                            SectionTitle(text: settings.rule == .show ? "最初のステージのイントロの長さ" : "イントロの長さ").padding(.top, 6)
                            FlowLayout {
                                ForEach([1.0, 3.0, 5.0, 10.0], id: \.self) { sec in
                                    Chip(text: "\(Int(sec))秒", selected: settings.introSeconds == sec) { settings.introSeconds = sec }
                                }
                            }
                        }
                        if settings.source != .preview {
                            SectionTitle(text: "再生する場所").padding(.top, 6)
                            FlowLayout {
                                Chip(text: "🎤 歌い出しから", selected: settings.startFromVocal) { settings.startFromVocal = true }
                                Chip(text: "⏮ 曲の頭から", selected: !settings.startFromVocal) { settings.startFromVocal = false }
                            }
                            Text(settings.startFromVocal
                                 ? "最初の歌詞が始まる約1.5秒前から流します（歌詞の時刻はLRCLIBのデータを使用。データが無い曲は曲の頭から）"
                                 : "前奏から流します")
                                .font(.caption).foregroundStyle(.white.opacity(0.6))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        SectionTitle(text: "問題数").padding(.top, 6)
                        FlowLayout {
                            ForEach([5, 10, 20], id: \.self) { n in
                                Chip(text: "\(n)問", selected: settings.questionCount == n) { settings.questionCount = n }
                            }
                        }
                    }
                    if !Speaker.hasHighQualityJapaneseVoice {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("🔊 読み上げの声をもっと自然にするには")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                            Text("設定アプリ →「アクセシビリティ」→「読み上げコンテンツ」→「声」→「日本語」で、「拡張」や「プレミアム」と付いた声をダウンロードすると、このアプリが自動でその声を使います。")
                                .font(.caption).opacity(0.75)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Theme.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    }
                    startButton
                    cooldownRow
                    notes
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 20)
            }
        }
        .fullScreenCover(isPresented: $playing) {
            QuizView(settings: launch)
        }
    }

    /// この年代で、このジャンルの有名な曲が足りるか（iPhoneのミュージックは中身が分からないので常に押せる）
    private func genreAvailable(_ g: Genre) -> Bool {
        if settings.source == .library || settings.fame == .minor { return true }
        // アーティストを選んだときは1曲でもあれば遊べる
        if !settings.artists.isEmpty {
            return HitList.countForEra(genre: .all, era: settings.era, filter: settings.filter) >= 1
        }
        return HitList.countForEra(genre: g, era: settings.era, filter: settings.filter) >= settings.questionCount + 4
    }

    // MARK: アーティストで選ぶ

    private var artistRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { showArtistPicker = true } label: {
                HStack {
                    Image(systemName: "person.2.fill")
                    Text(settings.artists.isEmpty ? "アーティストを選ぶ（すべて）" : "\(settings.artists.count)組を選択中・変更する")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Spacer()
                    Image(systemName: "chevron.right").opacity(0.6)
                }
                .padding(12)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            if !settings.artists.isEmpty {
                FlowLayout {
                    ForEach(settings.artists.sorted(), id: \.self) { k in
                        Button { settings.artists.remove(k) } label: {
                            HStack(spacing: 4) {
                                Text(HitList.artistByKey[k]?.name ?? k)
                                Image(systemName: "xmark.circle.fill").opacity(0.7)
                            }
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Theme.gold, in: Capsule())
                            .foregroundStyle(.black)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button("すべて解除") { settings.artists = [] }
                    .font(.caption.bold()).foregroundStyle(Theme.pink)
            }
        }
        .fullScreenCover(isPresented: $soundQuiz) { SoundQuizSetupView() }
        .sheet(isPresented: $showArtistPicker) {
            ArtistPickerView(selected: $settings.artists)
        }
    }

    // MARK: 検索でイントロドン

    private var searchCard: some View {
        card {
            SectionTitle(text: "🔍 題材を検索してイントロドン")
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                TextField("例：日本ロック、ジャパレゲ、夏うた、鬼滅の刃、あいみょん", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit {
                        if let first = QuizSearch.suggest(query).first { choose(first.target) }
                    }
                if !query.isEmpty {
                    Button { query = ""; picked = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))

            if let p = picked {
                pickedView(p)
            } else if !query.isEmpty {
                let hits = QuizSearch.suggest(query)
                if hits.isEmpty {
                    Text("「\(query)」に合う題材が見つかりません。下の候補から選ぶか、別の言葉で探してください。")
                        .font(.caption).foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(spacing: 6) {
                    ForEach(hits) { h in
                        Button { choose(h.target) } label: {
                            HStack(spacing: 10) {
                                Text(h.target.emoji).font(.system(size: 20))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(h.target.title).font(.system(size: 15, weight: .bold, design: .rounded))
                                    Text(h.target.subtitle).font(.caption2).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.white.opacity(0.4))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if picked == nil {
                let artistThemes = ThemeList.all.filter { !$0.isSongTheme }
                let songThemes = ThemeList.all.filter { $0.isSongTheme }
                if !artistThemes.isEmpty {
                    Text("ジャンル・グループの候補").font(.caption.bold()).foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    FlowLayout {
                        ForEach(artistThemes) { t in
                            Chip(text: t.n, selected: false) { query = t.n; choose(.theme(t.n)) }
                        }
                    }
                }
                if !songThemes.isEmpty {
                    Text("季節・シーンの候補").font(.caption.bold()).foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    FlowLayout {
                        ForEach(songThemes) { t in
                            Chip(text: t.n, selected: false) { query = t.n; choose(.theme(t.n)) }
                        }
                    }
                }
                if ThemeList.all.isEmpty {
                    Text("題材のデータを準備中です（次のアップデートで入ります）。アーティスト名・アニメやドラマの作品名では検索できます。")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func choose(_ t: SearchTarget) {
        searchFocused = false
        withAnimation(.spring(response: 0.3)) { picked = t }
        query = t.title
    }

    @ViewBuilder
    private func pickedView(_ t: SearchTarget) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(t.emoji).font(.system(size: 26))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.system(size: 18, weight: .black, design: .rounded)).foregroundStyle(Theme.gold)
                    Text(t.subtitle).font(.caption).foregroundStyle(.white.opacity(0.75))
                }
                Spacer()
                Button { picked = nil; query = "" } label: {
                    Text("選び直す").font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            if case .theme(let n) = t, let th = ThemeList.byName[n], !th.isSongTheme {
                Text("例：" + th.artists.prefix(8).joined(separator: "、") + (th.artists.count > 8 ? " ほか" : ""))
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(t.source).font(.caption2).foregroundStyle(.white.opacity(0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("遊び方・曲の出どころ・問題数・年代は下の設定を使います（年代の曲が足りないときは全年代から）。")
                .font(.caption2).foregroundStyle(.white.opacity(0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                var s = settings
                s.birth = nil
                switch t {
                case .artist(let k):
                    s.artists = [k]
                    s.search = nil
                default:
                    s.artists = []
                    s.genre = .all
                    s.search = t
                }
                launch = s
                playing = true
            } label: {
                Text("▶︎ 「\(t.title)」でイントロドン")
                    .font(.system(size: 17, weight: .black, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(LinearGradient(colors: [Theme.pink, .orange], startPoint: .leading, endPoint: .trailing), in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: 効果音イントロドン

    private var soundCard: some View {
        Button { soundQuiz = true } label: {
            HStack(spacing: 12) {
                Text("🔔").font(.system(size: 34))
                VStack(alignment: .leading, spacing: 2) {
                    Text("効果音イントロドン").font(.system(size: 18, weight: .black, design: .rounded))
                    Text("救急車・踏切・電子レンジ・学校のチャイム…身近な音を当てよう").font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.5))
            }
            .padding(16)
            .background(LinearGradient(colors: [Theme.cyan.opacity(0.25), Theme.pink.opacity(0.25)], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.15), lineWidth: 1))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    // MARK: 今の年齢でイントロドン

    private var birthCard: some View {
        card {
            SectionTitle(text: "🎂 今の年齢でイントロドン")
            Text("今の年齢を選ぶと、その人たちが子どものころ・学生のころに流行った曲（その年の年間ランキングに入った曲）だけで出題します。ジャンルを押すとすぐ始まります。")
                .font(.caption).foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, alignment: .leading)
            FlowLayout {
                ForEach(LifeStage.allCases) { st in
                    Chip(text: st.label, selected: stage == st) { withAnimation(.spring(response: 0.3)) { stage = st } }
                }
            }
            ForEach(AgeGroup.decades, id: \.title) { dec in
                VStack(alignment: .leading, spacing: 6) {
                    Text(dec.title)
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                        ForEach(dec.groups) { g in
                            let ok = g.range(for: stage, latest: HitList.latestYear) != nil
                            Button { withAnimation(.spring(response: 0.3)) { age = (age == g) ? nil : g } } label: {
                                VStack(spacing: 0) {
                                    Text("\(g.from)・\(g.to)").font(.system(size: 15, weight: .heavy, design: .rounded))
                                    Text("歳").font(.system(size: 11, weight: .bold, design: .rounded)).opacity(0.8)
                                }
                                .frame(maxWidth: .infinity).padding(.vertical, 7)
                                .background(age == g ? Theme.gold : Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                                .foregroundStyle(age == g ? Color.black : Color.white)
                                .opacity(ok ? 1 : 0.3)
                            }
                            .buttonStyle(.plain)
                            .disabled(!ok)
                        }
                    }
                }
            }
            if let g = age {
                VStack(alignment: .leading, spacing: 8) {
                    if let b = g.range(for: stage, latest: HitList.latestYear) {
                        Text("\(g.label)（\(g.birthLabel)）：\(b.rangeLabel)")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(Theme.gold)
                        let need = settings.questionCount + 4
                        let rankOnly = SongFilter(rank: settings.rank)
                        let genres = Genre.allCases.map { ($0, HitList.strict(genre: $0, years: b.years, filter: rankOnly).count) }
                            .filter { $0.1 >= need }
                        if genres.isEmpty {
                            Text("この時期は曲が足りません。ほかの「いつごろ」を選んでください。")
                                .font(.caption).foregroundStyle(.white.opacity(0.7))
                        }
                        FlowLayout {
                            ForEach(genres, id: \.0) { item in
                                let gen = item.0, n = item.1
                                Button {
                                    var s = settings
                                    s.birth = b
                                    s.genre = gen
                                    s.fame = .famous
                                    s.era = .all
                                    s.artists = []
                                    launch = s
                                    playing = true
                                } label: {
                                    Text("\(gen.emoji) \(gen.label)（\(n)曲）")
                                        .font(.system(size: 15, weight: .bold, design: .rounded))
                                        .padding(.horizontal, 14).padding(.vertical, 10)
                                        .background(LinearGradient(colors: [Theme.pink, Color.orange], startPoint: .leading, endPoint: .trailing),
                                                    in: Capsule())
                                        .foregroundStyle(.white)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Text("その時期の年間ランキングに入った曲だけを使います（昔の曲の再ヒットは除外）。曲が少ないジャンルは出していません。")
                            .font(.caption2).foregroundStyle(.white.opacity(0.5))
                    } else {
                        Text("\(g.label)の\(stage.label)のランキングはまだありません。ほかの「いつごろ」を選んでください。")
                            .font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text("🎶")
                .font(.system(size: 54))
                .scaleEffect(logoBounce ? 1.12 : 0.95)
                .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: logoBounce)
                .onAppear { logoBounce = true }
            Text("イントロどんぴしゃ")
                .font(.system(size: 32, weight: .black, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [Theme.gold, Theme.pink], startPoint: .leading, endPoint: .trailing))
            Text("イントロを聴いて曲名を当てよう！")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private func sourceRow(_ s: MusicSource) -> some View {
        Button { settings.source = s } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: s.icon)
                    .font(.title3)
                    .frame(width: 30)
                    .foregroundStyle(settings.source == s ? Color.black : Theme.gold)
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.label).font(.system(size: 16, weight: .bold, design: .rounded))
                    Text(s.detail).font(.caption).opacity(0.75).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: settings.source == s ? "checkmark.circle.fill" : "circle")
            }
            .padding(12)
            .foregroundStyle(settings.source == s ? Color.black : Color.white)
            .background(settings.source == s ? Theme.gold : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private var startButton: some View {
        Button { launch = settings; launch.birth = nil; launch.search = nil; playing = true } label: {
            Text("スタート！")
                .font(.system(size: 24, weight: .black, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(LinearGradient(colors: [Theme.pink, Color.orange], startPoint: .leading, endPoint: .trailing),
                            in: RoundedRectangle(cornerRadius: 20))
                .foregroundStyle(.white)
                .shadow(color: Theme.pink.opacity(0.6), radius: 14, y: 6)
        }
        .buttonStyle(.plain)
        .disabled(!genreAvailable(settings.genre))
        .opacity(genreAvailable(settings.genre) ? 1 : 0.4)
    }

    @State private var cooldownCount = RecentSongs.cooldownCount
    @State private var confirmReset = false

    private var cooldownRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("🔁")
            VStack(alignment: .leading, spacing: 2) {
                Text("出た曲は、その日から3日間は出しません（いま \(cooldownCount) 曲）")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                Text("選択肢に出た曲もなるべく3日間は使いません。TOP10だけ など曲が少ないときは、古く出た曲から使います。")
                    .font(.caption2).foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            Button("リセット") { confirmReset = true }
                .font(.caption.bold()).foregroundStyle(Theme.cyan)
        }
        .foregroundStyle(.white)
        .padding(10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        .onAppear { cooldownCount = RecentSongs.cooldownCount }
        .onChange(of: playing) { _, _ in cooldownCount = RecentSongs.cooldownCount }
        .confirmationDialog("出た曲の記録を消しますか？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("記録を消す", role: .destructive) { RecentSongs.reset(); cooldownCount = 0 }
            Button("やめる", role: .cancel) {}
        } message: {
            Text("消すと、最近出た曲もまた出るようになります。")
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("・有名な曲は、オリコン年間シングル（1970〜2007年）、Billboard JAPAN 年間HOT100（2008〜2025年）の上位曲と、米Billboard Hot 100の1位曲から出題します（約1,950曲）。年代はランキングの年です。")
            Text("・ヒップホップは米Billboardラップチャート1位曲とRAG MUSICの邦楽ヒップホップ人気ランキング、ダンスは米Billboard Hot Dance/Electronic Songs 1位曲も使います。")
            Text("・アニメの有名な曲は、Billboard JAPAN 年間Hot Animation、NHK『ベスト・アニソン100』、テレビ朝日のアニソン総選挙などのランキングに入った約230曲から出題します。")
            Text("・マイナーな曲は、その年代のヒット歌手のランキング外の曲です（年代はAppleの発売日で判定。再発盤はずれることがあります）。")
            Text("・ジャンルは、ヒット曲ごとに照合したAppleの原曲のジャンル名で分けます（ロック・ヒップホップ・ダンスは邦楽と洋楽の両方から出題）。")
            Text("・選んだ年代とジャンルで曲が足りないときは、前後の年代に広げて出題し、そのことを画面に表示します。")
            Text("・アニメ・ドラマなどのタイアップは、Wikipediaの記事に書かれているものだけ表示します。")
            Text("・試聴音源は iTunes 提供です。曲の頭からではない場合があります。")
        }
        .font(.caption2)
        .foregroundStyle(.white.opacity(0.5))
    }

    @ViewBuilder
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 10, content: content)
            .padding(14)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.10)))
    }
}


// MARK: - アーティストを選ぶ画面

struct ArtistPickerView: View {
    @Binding var selected: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var westernOnly: Bool? = false

    private var list: [HitList.ArtistEntry] {
        let q = TextMatch.norm(query)
        return HitList.artists.filter { a in
            if let w = westernOnly, a.western != w { return false }
            guard !q.isEmpty else { return true }
            return TextMatch.norm(a.name).contains(q) || TextMatch.norm(a.reading ?? "").contains(q)
                || TextMatch.norm(Self.hiragana(a.reading ?? "")).contains(TextMatch.norm(Self.hiragana(query)))
        }
    }

    /// カタカナをひらがなに（読みで検索しやすくする）
    static func hiragana(_ s: String) -> String {
        s.applyingTransform(.hiraganaToKatakana, reverse: true) ?? s
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("", selection: $westernOnly) {
                        Text("邦楽").tag(Bool?.some(false))
                        Text("洋楽").tag(Bool?.some(true))
                        Text("すべて").tag(Bool?.none)
                    }
                    .pickerStyle(.segmented)
                }
                Section(footer: Text("数字は、アプリに入っているその人のヒット曲の数です（年間ランキング・アニソンランキングなど）。")) {
                    ForEach(list) { a in
                        Button {
                            if selected.contains(a.key) { selected.remove(a.key) } else { selected.insert(a.key) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.name).font(.body.bold())
                                    if let r = a.reading { Text(r).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                Text("\(a.count)曲").font(.caption).foregroundStyle(.secondary)
                                Image(systemName: selected.contains(a.key) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(a.key) ? Color.orange : Color.secondary)
                                    .font(.title3)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $query, prompt: "アーティスト名・よみで検索")
            .navigationTitle("アーティストを選ぶ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("解除") { selected = [] }.disabled(selected.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("決定（\(selected.count)組）") { dismiss() }.bold()
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
