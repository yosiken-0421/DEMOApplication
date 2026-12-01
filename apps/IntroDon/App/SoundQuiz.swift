import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

// MARK: - 効果音イントロドン
// 収録の効果音は、このアプリ用にコードで合成した音（tools/make_sounds.py）。録音や他人の素材は使っていないので無料・規約の心配なし。
// 「自分の効果音を追加」で、自分で録った音や、自分で手に入れた音（公式に配布されている音など）を自分の iPhone の中だけで追加できる。

struct SoundItem: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    var reading: String?
    var hint: String?
    var file: String          // 収録の音は "<id>.m4a"、自分の音は Documents/CustomSounds の中のファイル名
    var custom: Bool = false

    var url: URL? {
        if custom { return SoundLibrary.customDir.appendingPathComponent(file) }
        let base = (file as NSString).deletingPathExtension
        return Bundle.main.url(forResource: base, withExtension: "m4a")
            ?? Bundle.main.url(forResource: base, withExtension: "m4a", subdirectory: "Sounds")
    }
}

@MainActor
final class SoundLibrary: ObservableObject {
    static let shared = SoundLibrary()

    @Published private(set) var builtIn: [SoundItem] = []
    @Published private(set) var customs: [SoundItem] = []
    @Published var disabled: Set<String> = []

    nonisolated static var customDir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("CustomSounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static var customIndex: URL { customDir.appendingPathComponent("index.json") }
    private static let disabledKey = "introdon.sound.disabled"

    private struct Entry: Decodable { let id: String; let name: String; let reading: String?; let hint: String? }

    init() {
        if let url = Bundle.main.url(forResource: "sounds", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([Entry].self, from: data) {
            builtIn = list.map { SoundItem(id: $0.id, name: $0.name, reading: $0.reading, hint: $0.hint, file: $0.id + ".m4a") }
        }
        if let data = try? Data(contentsOf: Self.customIndex),
           let list = try? JSONDecoder().decode([SoundItem].self, from: data) {
            customs = list.filter { FileManager.default.fileExists(atPath: Self.customDir.appendingPathComponent($0.file).path) }
        }
        disabled = Set(UserDefaults.standard.stringArray(forKey: Self.disabledKey) ?? [])
    }

    var all: [SoundItem] { builtIn + customs }
    var enabled: [SoundItem] { all.filter { !disabled.contains($0.id) } }

    func toggle(_ item: SoundItem) {
        if disabled.contains(item.id) { disabled.remove(item.id) } else { disabled.insert(item.id) }
        UserDefaults.standard.set(Array(disabled), forKey: Self.disabledKey)
    }

    /// ファイルアプリなどから選んだ音をコピーして追加
    func addCustom(from src: URL, name: String) throws {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        let id = "custom-" + UUID().uuidString
        let ext = src.pathExtension.isEmpty ? "m4a" : src.pathExtension
        let file = id + "." + ext
        try FileManager.default.copyItem(at: src, to: Self.customDir.appendingPathComponent(file))
        customs.append(SoundItem(id: id, name: name, reading: nil, hint: "自分で追加した音", file: file, custom: true))
        saveCustoms()
    }

    func removeCustom(_ item: SoundItem) {
        try? FileManager.default.removeItem(at: Self.customDir.appendingPathComponent(item.file))
        customs.removeAll { $0.id == item.id }
        saveCustoms()
    }

    private func saveCustoms() {
        if let data = try? JSONEncoder().encode(customs) { try? data.write(to: Self.customIndex) }
    }
}

// MARK: - クイズの進行

@MainActor
final class SoundQuizModel: ObservableObject {
    struct Q: Identifiable {
        let id = UUID()
        let answer: SoundItem
        let choices: [SoundItem]
    }

    @Published var index = 0
    @Published var score = 0
    @Published var judgement: Judgement?
    @Published var picked: SoundItem?
    @Published var isPlaying = false
    @Published var finished = false
    @Published var results: [(SoundItem, Bool)] = []
    @Published var error: String?

    let questions: [Q]
    private var player: AVAudioPlayer?
    private let speaker = Speaker()

    init(items: [SoundItem], count: Int) {
        let pool = items.shuffled()
        let qs = Array(pool.prefix(count))
        questions = qs.map { ans in
            let others = items.filter { $0.id != ans.id }.shuffled().prefix(3)
            return Q(answer: ans, choices: (Array(others) + [ans]).shuffled())
        }
    }

    var current: Q? { index < questions.count ? questions[index] : nil }
    var answered: Bool { judgement != nil }

    func play() {
        guard let q = current, let url = q.answer.url else { error = "音のファイルが見つかりません"; return }
        do {
            player?.stop()
            player = try AVAudioPlayer(contentsOf: url)
            player?.prepareToPlay()
            player?.play()
            isPlaying = true
            error = nil
            let d = player?.duration ?? 0
            let token = q.id
            DispatchQueue.main.asyncAfter(deadline: .now() + d + 0.05) { [weak self] in
                guard let self, self.current?.id == token, self.player?.isPlaying == false else { return }
                self.isPlaying = false
            }
        } catch {
            self.error = "再生できませんでした：\(error.localizedDescription)"
        }
    }

    func stop() {
        player?.stop()
        isPlaying = false
    }

    func answer(_ c: SoundItem) {
        guard let q = current, !answered else { return }
        picked = c
        let ok = c.id == q.answer.id
        if ok { score += 1 }
        judgement = ok ? .correct(points: 1) : .wrong(picked: Choice(id: c.id, title: c.name, artist: ""), penalty: 0)
        results.append((q.answer, ok))
        reveal(q, correct: ok)
    }

    func giveUp() {
        guard let q = current, !answered else { return }
        judgement = .revealed
        results.append((q.answer, false))
        reveal(q, correct: false)
    }

    private func reveal(_ q: Q, correct: Bool) {
        let name = q.answer.reading ?? q.answer.name
        speaker.say([.ja(correct ? "せいかい！" : "ざんねん。", pause: 0.2), .ja("正解は、", pause: 0.1), .ja(name)])
    }

    func next() {
        stop()
        speaker.stop()
        judgement = nil
        picked = nil
        if index + 1 >= questions.count { finished = true } else { index += 1 }
    }

    func quit() {
        stop()
        speaker.stop()
    }
}

// MARK: - 画面

struct SoundQuizSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lib = SoundLibrary.shared
    @State private var count = 10
    @State private var playing = false
    @State private var importing = false
    @State private var pendingURL: URL?
    @State private var newName = ""
    @State private var askName = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background
                ScrollView {
                    VStack(spacing: 16) {
                        VStack(spacing: 6) {
                            Text("🔔").font(.system(size: 50))
                            Text("効果音イントロドン")
                                .font(.system(size: 28, weight: .black, design: .rounded))
                                .foregroundStyle(LinearGradient(colors: [Theme.gold, Theme.pink], startPoint: .leading, endPoint: .trailing))
                            Text("身近な音を聴いて、何の音か当てよう！")
                                .font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.75))
                        }
                        box {
                            SectionTitle(text: "問題数")
                            FlowLayout {
                                ForEach([5, 10, 15], id: \.self) { n in
                                    Chip(text: "\(n)問", selected: count == n) { count = n }
                                }
                                Chip(text: "全部（\(lib.enabled.count)問）", selected: count == 0) { count = 0 }
                            }
                            Button {
                                playing = true
                            } label: {
                                Text("▶︎ スタート")
                                    .font(.system(size: 20, weight: .black, design: .rounded))
                                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                                    .background(LinearGradient(colors: [Theme.pink, .orange], startPoint: .leading, endPoint: .trailing), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                            .disabled(lib.enabled.count < 4)
                            .opacity(lib.enabled.count < 4 ? 0.4 : 1)
                            if lib.enabled.count < 4 {
                                Text("音を4つ以上オンにしてください。").font(.caption).foregroundStyle(Theme.gold)
                            }
                        }
                        box {
                            SectionTitle(text: "出題する音（タップでオン・オフ）")
                            ForEach(lib.all) { s in
                                HStack {
                                    Button { lib.toggle(s) } label: {
                                        HStack {
                                            Image(systemName: lib.disabled.contains(s.id) ? "circle" : "checkmark.circle.fill")
                                                .foregroundStyle(lib.disabled.contains(s.id) ? .white.opacity(0.4) : Theme.gold)
                                            Text(s.name).font(.system(size: 14, weight: .semibold, design: .rounded))
                                                .foregroundStyle(.white.opacity(lib.disabled.contains(s.id) ? 0.4 : 1))
                                            if s.custom { Text("自分の音").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(Theme.cyan.opacity(0.3), in: Capsule()) }
                                            Spacer()
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    if s.custom {
                                        Button(role: .destructive) { lib.removeCustom(s) } label: { Image(systemName: "trash") }
                                            .buttonStyle(.plain).foregroundStyle(.red.opacity(0.8))
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                        }
                        box {
                            SectionTitle(text: "自分の効果音を追加")
                            Text("自分で録った音や、自分で手に入れた音（ファイルアプリに保存した mp3・m4a・wav など）を追加できます。追加した音はこの iPhone の中だけで使います。")
                                .font(.caption).foregroundStyle(.white.opacity(0.7))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button { importing = true } label: {
                                Label("音のファイルを選ぶ", systemImage: "plus.circle.fill")
                                    .font(.system(size: 15, weight: .bold, design: .rounded))
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .background(Color.white.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            if let message { Text(message).font(.caption).foregroundStyle(Theme.gold) }
                        }
                        Text("収録の音は、すべてこのアプリのためにプログラムで合成した音です（録音・他の素材は使っていません）。メロディは作曲から長い年月がたち著作権の切れた「ウェストミンスターの鐘」「蛍の光（スコットランド民謡）」だけを使っています。")
                            .font(.caption2).foregroundStyle(.white.opacity(0.5))
                            .padding(.horizontal, 4)
                    }
                    .padding(16)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("閉じる") { dismiss() }.foregroundStyle(.white)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let u = urls.first {
                    pendingURL = u
                    newName = u.deletingPathExtension().lastPathComponent
                    askName = true
                }
            }
            .alert("この音の答え（名前）", isPresented: $askName) {
                TextField("例：ポテトが揚がった音", text: $newName)
                Button("追加") {
                    guard let u = pendingURL else { return }
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    do {
                        try lib.addCustom(from: u, name: name.isEmpty ? u.lastPathComponent : name)
                        message = "「\(name)」を追加しました"
                    } catch {
                        message = "追加できませんでした：\(error.localizedDescription)"
                    }
                }
                Button("やめる", role: .cancel) {}
            } message: {
                Text("クイズの答えとして表示・読み上げる名前を入れてください")
            }
            .fullScreenCover(isPresented: $playing) {
                let items = lib.enabled
                SoundQuizView(model: SoundQuizModel(items: items, count: count == 0 ? items.count : min(count, items.count)))
            }
        }
    }

    private func box<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(16)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.white.opacity(0.10), lineWidth: 1))
    }
}

struct SoundQuizView: View {
    @StateObject var model: SoundQuizModel
    @Environment(\.dismiss) private var dismiss
    @State private var pulse = false

    var body: some View {
        ZStack {
            Theme.background
            if model.finished {
                result
            } else if let q = model.current {
                VStack(spacing: 18) {
                    HStack {
                        Button { model.quit(); dismiss() } label: {
                            Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.white.opacity(0.7))
                        }
                        Spacer()
                        Text("第\(model.index + 1)問 / \(model.questions.count)")
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                        Spacer()
                        Text("\(model.score)点").font(.system(size: 16, weight: .heavy, design: .rounded)).foregroundStyle(Theme.gold)
                    }
                    .padding(.horizontal)

                    Text("🔔 何の音？")
                        .font(.system(size: 26, weight: .black, design: .rounded))

                    Button {
                        if model.isPlaying { model.stop() } else { model.play() }
                    } label: {
                        ZStack {
                            Circle().fill(LinearGradient(colors: [Theme.pink, .orange], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 150, height: 150)
                                .scaleEffect(model.isPlaying && pulse ? 1.08 : 1)
                                .animation(model.isPlaying ? .easeInOut(duration: 0.4).repeatForever(autoreverses: true) : .default, value: pulse)
                            Text(model.isPlaying ? "ストップ" : "ドン！")
                                .font(.system(size: 30, weight: .black, design: .rounded)).foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    .onAppear { pulse = true }
                    if let e = model.error { Text(e).font(.caption).foregroundStyle(Theme.gold) }

                    VStack(spacing: 10) {
                        ForEach(q.choices) { c in
                            Button { model.answer(c) } label: {
                                Text(c.name)
                                    .font(.system(size: 16, weight: .bold, design: .rounded))
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity).padding(.vertical, 13).padding(.horizontal, 10)
                                    .background(choiceColor(c, q), in: RoundedRectangle(cornerRadius: 14))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                            .disabled(model.answered)
                        }
                    }
                    .padding(.horizontal)

                    if model.answered {
                        VStack(spacing: 6) {
                            Text("こたえ：\(q.answer.name)")
                                .font(.system(size: 18, weight: .black, design: .rounded)).foregroundStyle(Theme.gold)
                                .multilineTextAlignment(.center)
                            if let h = q.answer.hint { Text(h).font(.caption).foregroundStyle(.white.opacity(0.7)) }
                            HStack(spacing: 12) {
                                Button { model.play() } label: {
                                    Label("もう一度聴く", systemImage: "speaker.wave.2.fill")
                                        .font(.system(size: 15, weight: .bold, design: .rounded))
                                        .padding(.horizontal, 14).padding(.vertical, 10)
                                        .background(Color.white.opacity(0.12), in: Capsule())
                                }
                                Button { model.next() } label: {
                                    Text(model.index + 1 >= model.questions.count ? "結果へ" : "次の問題 ▶︎")
                                        .font(.system(size: 15, weight: .black, design: .rounded))
                                        .padding(.horizontal, 18).padding(.vertical, 10)
                                        .background(Theme.gold, in: Capsule()).foregroundStyle(.black)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal)
                    } else {
                        Button { model.giveUp() } label: {
                            Text("💡 答えを見る")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .padding(.horizontal, 16).padding(.vertical, 9)
                                .background(Color.white.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 12)
                .foregroundStyle(.white)

                if let j = model.judgement {
                    JudgeOverlay(judgement: j, disqualified: false)
                        .id(q.id)
                        .allowsHitTesting(false)
                }
            }
        }
        .onDisappear { model.quit() }
    }

    private func choiceColor(_ c: SoundItem, _ q: SoundQuizModel.Q) -> Color {
        guard model.answered else { return Color.white.opacity(0.12) }
        if c.id == q.answer.id { return Theme.correct.opacity(0.8) }
        if c.id == model.picked?.id { return Theme.wrong.opacity(0.8) }
        return Color.white.opacity(0.06)
    }

    private var result: some View {
        VStack(spacing: 16) {
            Text("結果").font(.system(size: 30, weight: .black, design: .rounded))
            Text("\(model.score) / \(model.questions.count) 問正解")
                .font(.system(size: 36, weight: .black, design: .rounded)).foregroundStyle(Theme.gold)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(model.results.enumerated()), id: \.offset) { _, r in
                        HStack {
                            Text(r.1 ? "⭕️" : "❌")
                            Text(r.0.name).font(.system(size: 15, weight: .semibold, design: .rounded))
                            Spacer()
                        }
                    }
                }
                .padding()
            }
            Button { dismiss() } label: {
                Text("もどる").font(.system(size: 18, weight: .black, design: .rounded))
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(Theme.gold, in: Capsule()).foregroundStyle(.black)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 30)
        }
        .foregroundStyle(.white)
        .padding(.top, 30)
    }
}
