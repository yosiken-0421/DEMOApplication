#!/usr/bin/env python3
"""効果音イントロドン用の音を、コードで合成して作る（録音・他人の素材は使わない＝著作権・利用規約の心配なし）。

メロディは作曲者の没後70年以上たったもの（ウェストミンスターの鐘・蛍の光）だけ。
出力: apps/IntroDon/Resources/Sounds/<id>.m4a と apps/IntroDon/Resources/sounds.json
使い方: python3 apps/IntroDon/tools/make_sounds.py   （numpy と ffmpeg が必要）
"""
import json
import os
import subprocess
import tempfile
import wave

import numpy as np

SR = 44100
ROOT = os.path.join(os.path.dirname(__file__), "..", "Resources")
OUT = os.path.join(ROOT, "Sounds")
rng = np.random.default_rng(7)


def t_(d):
    return np.arange(int(SR * d)) / SR


def silence(d):
    return np.zeros(int(SR * d))


def env_adsr(n, a=0.005, r=0.02):
    e = np.ones(n)
    na, nr = min(n, int(SR * a)), min(n, int(SR * r))
    if na:
        e[:na] = np.linspace(0, 1, na)
    if nr:
        e[-nr:] *= np.linspace(1, 0, nr)
    return e


def tone(f, d, amp=0.5, a=0.005, r=0.02, harmonics=None):
    t = t_(d)
    y = np.zeros_like(t)
    for k, g in (harmonics or [(1, 1.0)]):
        y += g * np.sin(2 * np.pi * f * k * t)
    return amp * y * env_adsr(len(t), a, r)


def bell(f, d, amp=0.5, partials=((1, 1, 1.0), (2.0, 0.5, 0.7), (2.76, 0.35, 0.5), (5.4, 0.2, 0.3)), decay=1.0):
    """打楽器的な鐘：(倍率, 音量, 減衰の速さ)"""
    t = t_(d)
    y = np.zeros_like(t)
    for k, g, dk in partials:
        y += g * np.sin(2 * np.pi * f * k * t) * np.exp(-t * dk / decay * 3)
    return amp * y * env_adsr(len(t), 0.002, 0.05)


def sweep(f0, f1, d, amp=0.5, shape="lin", harmonics=((1, 1.0), (2, 0.3), (3, 0.15))):
    t = t_(d)
    if shape == "lin":
        f = f0 + (f1 - f0) * t / d
    else:
        f = f0 * (f1 / f0) ** (t / d)
    ph = 2 * np.pi * np.cumsum(f) / SR
    y = sum(g * np.sin(k * ph) for k, g in harmonics)
    return amp * y * env_adsr(len(t), 0.01, 0.02)


def noise(d, amp=0.3):
    return amp * rng.standard_normal(int(SR * d))


def lowpass(x, fc):
    a = np.exp(-2 * np.pi * fc / SR)
    y = np.zeros_like(x)
    acc = 0.0
    for i, v in enumerate(x):
        acc = (1 - a) * v + a * acc
        y[i] = acc
    return y


def lp_fast(x, fc):
    # FFT ローパス（長い音用）
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    X[f > fc] *= np.exp(-(f[f > fc] - fc) / (fc * 0.3))
    return np.fft.irfft(X, len(x))


def bp_fast(x, lo, hi):
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1 / SR)
    X[(f < lo) | (f > hi)] = 0
    return np.fft.irfft(X, len(x))


def cat(*parts):
    return np.concatenate(parts)


def mix(base, part, at):
    i = int(SR * at)
    end = min(len(base), i + len(part))
    base[i:end] += part[:end - i]
    return base


def note(n):
    """'E4' などを周波数に"""
    names = {"C": -9, "C#": -8, "D": -7, "D#": -6, "E": -5, "F": -4, "F#": -3, "G": -2, "G#": -1, "A": 0, "A#": 1, "B": 2}
    name, octv = n[:-1], int(n[-1])
    return 440 * 2 ** ((names[name] + (octv - 4) * 12) / 12)


# ---------------- 音 ----------------

def jiho():
    out = silence(4.6)
    for i in range(3):
        mix(out, tone(440, 0.1, 0.5), 0.2 + i)
    mix(out, tone(880, 1.3, 0.5, r=0.6), 3.2)
    return out


def ambulance():
    seg = []
    for _ in range(4):
        seg += [tone(960, 0.62, 0.45, a=0.01, r=0.01, harmonics=[(1, 1), (3, 0.2)]),
                tone(770, 0.62, 0.45, a=0.01, r=0.01, harmonics=[(1, 1), (3, 0.2)])]
    return cat(*seg)


def police():
    seg = []
    for _ in range(2):
        seg += [sweep(450, 930, 1.5, 0.45, "exp"), sweep(930, 930, 0.3, 0.45), sweep(930, 450, 1.3, 0.45, "exp")]
    return cat(*seg)


def firetruck():
    siren = cat(sweep(300, 820, 2.2, 0.35, "exp"), sweep(820, 820, 1.2, 0.35), sweep(820, 400, 2.0, 0.35, "exp"))
    out = siren.copy()
    k = 0.15
    while k < len(out) / SR - 0.4:
        mix(out, bell(1450, 0.45, 0.35, decay=0.4), k)
        k += 0.55
    return out


def railroad():
    out = silence(5.5)
    k, hi = 0.0, True
    while k < 5.1:
        mix(out, bell(760 if hi else 700, 0.45, 0.4, partials=((1, 1, 1.0), (2.4, 0.4, 1.4), (4.1, 0.2, 2.0)), decay=0.5), k)
        hi = not hi
        k += 0.42
    return out


def cuckoo():
    out = silence(5.0)
    def kakko(at):
        mix(out, tone(1180, 0.12, 0.45, r=0.03), at)
        mix(out, tone(940, 0.38, 0.45, r=0.12), at + 0.18)
    for at in [0.1, 1.6, 3.1]:
        kakko(at)
        mix(out, tone(1180, 0.10, 0.45, r=0.03), at + 0.75)
        kakko(at + 0.9)
    return out


def piyopiyo():
    out = silence(4.6)
    k = 0.1
    while k < 4.3:
        for j in range(2):
            mix(out, sweep(3000, 1900, 0.09, 0.35, "exp", harmonics=((1, 1.0),)), k + j * 0.15)
        k += 0.75
    return out


CHIME = dict(partials=((1, 1, 0.6), (2, 0.45, 0.9), (3, 0.25, 1.2), (4.2, 0.15, 1.8)), decay=2.0)


def westminster():
    phrases = [["G#4", "F#4", "E4", "B3"], ["E4", "G#4", "F#4", "B3"], ["E4", "F#4", "G#4", "E4"], ["G#4", "E4", "F#4", "B3"]]
    out = silence(11.8)
    k = 0.1
    for ph in phrases:
        for i, n in enumerate(ph):
            mix(out, bell(note(n), 2.2 if i == 3 else 1.6, 0.35, **CHIME), k)
            k += 1.1 if i == 3 else 0.62
        k += 0.25
    return out


def microwave():
    hum = lp_fast(noise(2.6, 0.08), 400) + tone(120, 2.6, 0.05) + tone(240, 2.6, 0.02)
    hum *= env_adsr(len(hum), 0.2, 0.15)
    out = cat(hum, silence(1.6))
    mix(out, bell(2100, 1.5, 0.45, partials=((1, 1, 1.0), (2.9, 0.3, 1.6), (5.2, 0.15, 2.5)), decay=1.4), 2.65)
    return out


def thermometer():
    out = silence(4.0)
    for g in range(4):
        for i in range(3):
            mix(out, tone(4000, 0.06, 0.3, a=0.002, r=0.005), 0.2 + g * 0.95 + i * 0.11)
    return out


def kurodenwa():
    out = silence(5.6)
    for start in [0.1, 3.1]:
        n = int(SR * 1.0)
        tt = np.arange(n) / SR
        hammer = (np.sin(2 * np.pi * 18 * tt) > 0).astype(float)
        ring = (np.sin(2 * np.pi * 1250 * tt) + 0.5 * np.sin(2 * np.pi * 2900 * tt) + 0.3 * np.sin(2 * np.pi * 4100 * tt))
        y = 0.25 * ring * (0.4 + 0.6 * lowpass(hammer, 60)) * env_adsr(n, 0.01, 0.08)
        mix(out, y, start)
    return out


def doorbell():
    out = silence(4.6)
    vib = dict(partials=((1, 1, 0.8), (4.0, 0.25, 2.5), (10, 0.05, 4)), decay=1.6)
    for at in [0.1, 2.3]:
        mix(out, bell(660, 1.0, 0.45, **vib), at)
        mix(out, bell(523, 1.8, 0.45, **vib), at + 0.55)
    return out


def horn():
    def blast(d):
        t = t_(d)
        y = sum(np.sign(np.sin(2 * np.pi * f * t)) for f in (415, 494)) * 0.5
        return lp_fast(y, 1800) * 0.28 * env_adsr(len(t), 0.01, 0.03)
    return cat(silence(0.1), blast(0.18), silence(0.12), blast(0.9), silence(0.6), blast(0.18), silence(0.12), blast(0.9), silence(0.3))


def station_bell():
    n = int(SR * 4.0)
    tt = np.arange(n) / SR
    hammer = np.clip(np.sin(2 * np.pi * 22 * tt), 0, 1) ** 4
    ring = np.sin(2 * np.pi * 1850 * tt) + 0.6 * np.sin(2 * np.pi * 4300 * tt) + 0.3 * np.sin(2 * np.pi * 6100 * tt)
    y = 0.28 * ring * (0.3 + 0.7 * lowpass(hammer, 120) * 3)
    return cat(silence(0.1), y * env_adsr(n, 0.01, 0.15), silence(0.4))


def hotaru():
    # 蛍の光（スコットランド民謡）：ソ｜ド.ドドミ｜レ.ドレミ｜ド.ドミソ｜ラ
    mel = [("G4", 1), ("C5", 1.5), ("C5", 0.5), ("C5", 1), ("E5", 1), ("D5", 1.5), ("C5", 0.5), ("D5", 1), ("E5", 1),
           ("C5", 1.5), ("C5", 0.5), ("E5", 1), ("G5", 1), ("A5", 3)]
    beat = 0.5
    total = sum(b for _, b in mel) * beat + 1.5
    out = silence(total)
    k = 0.1
    box = dict(partials=((1, 1, 1.0), (2, 0.4, 1.5), (3, 0.2, 2.0), (5.0, 0.05, 3)), decay=1.3)
    for n, b in mel:
        mix(out, bell(note(n), b * beat + 0.8, 0.32, **box), k)
        mix(out, bell(note(n) / 2, b * beat + 0.6, 0.12, **box), k)
        k += b * beat
    return out


def train():
    d = 6.0
    rumble = lp_fast(noise(d, 0.25), 180) + lp_fast(noise(d, 0.05), 900)
    out = rumble
    k = 0.3
    while k < d - 0.5:
        for off in (0.0, 0.16):
            thump = lp_fast(noise(0.12, 1.0), 220) * np.exp(-t_(0.12) * 30) * 0.9
            mix(out, thump, k + off)
        k += 1.05
    return out * env_adsr(len(out), 0.6, 0.6)


def ecg():
    out = silence(5.2)
    for i in range(5):
        mix(out, tone(1000, 0.12, 0.35, r=0.02), 0.2 + i * 0.95)
    return out


def quiz_correct():
    out = silence(2.4)
    for i in range(2):
        mix(out, bell(1046, 0.6, 0.4, partials=((1, 1, 1.0), (2, 0.4, 1.4), (3, 0.2, 2)), decay=0.8), 0.1 + i * 0.55)
        mix(out, bell(830, 0.9, 0.4, partials=((1, 1, 1.0), (2, 0.4, 1.4), (3, 0.2, 2)), decay=0.8), 0.32 + i * 0.55)
    return out


def quiz_wrong():
    def buzz(d):
        t = t_(d)
        y = np.sign(np.sin(2 * np.pi * 150 * t)) + 0.6 * np.sign(np.sin(2 * np.pi * 153 * t))
        return lp_fast(y, 1500) * 0.25 * env_adsr(len(t), 0.005, 0.03)
    return cat(silence(0.1), buzz(0.25), silence(0.1), buzz(0.7), silence(0.4))


def applause():
    d = 5.0
    out = silence(d)
    for _ in range(900):
        at = rng.uniform(0, d - 0.1)
        c = bp_fast(noise(0.03, 1.0), 900, 5000) * np.exp(-t_(0.03) * 120)
        mix(out, c * rng.uniform(0.15, 0.4), at)
    return out * env_adsr(len(out), 0.4, 1.2)


def waves():
    d = 8.0
    t = t_(d)
    swell = 0.2 + 0.8 * (0.5 + 0.5 * np.sin(2 * np.pi * t / 4.0 - np.pi / 2))
    y = lp_fast(noise(d, 0.6), 1200) * swell ** 2 + lp_fast(noise(d, 0.12), 3500) * swell ** 4
    return y * env_adsr(len(y), 0.8, 1.0)


def furin():
    out = silence(5.0)
    glass = dict(partials=((1, 1, 0.6), (2.7, 0.5, 1.0), (5.2, 0.3, 1.6), (8.9, 0.1, 2.2)), decay=2.2)
    for at, f in [(0.1, 2900), (0.9, 2950), (1.35, 2880), (2.6, 2920), (3.3, 2900)]:
        mix(out, bell(f, 1.6, rng.uniform(0.2, 0.35), **glass), at)
    return out


def temple_bell():
    d = 9.0
    t = t_(d)
    y = (np.sin(2 * np.pi * 110 * t) + 0.6 * np.sin(2 * np.pi * 111.2 * t) + 0.5 * np.sin(2 * np.pi * 232 * t) * np.exp(-t / 2)
         + 0.3 * np.sin(2 * np.pi * 371 * t) * np.exp(-t / 1.5) + 0.2 * np.sin(2 * np.pi * 598 * t) * np.exp(-t / 0.8))
    strike = lp_fast(noise(0.08, 1.0), 600) * np.exp(-t_(0.08) * 40)
    y = 0.4 * y * np.exp(-t / 3.5)
    y[:len(strike)] += strike * 0.5
    return cat(silence(0.1), y * env_adsr(len(y), 0.003, 0.5))


def hyoshigi():
    out = silence(5.0)
    def clack(at):
        c = (np.sin(2 * np.pi * 1900 * t_(0.06)) + 0.6 * np.sin(2 * np.pi * 3300 * t_(0.06)) + bp_fast(noise(0.06, 0.8), 1500, 6000))
        mix(out, 0.4 * c * np.exp(-t_(0.06) * 70), at)
    for at in [0.2, 1.7, 3.2]:
        clack(at)
        clack(at + 0.3)
    return out


def shishiodoshi():
    d = 6.5
    water = bp_fast(noise(d, 0.025), 1500, 6000) * (0.6 + 0.4 * np.sin(2 * np.pi * 3 * t_(d)) ** 2)
    out = water * env_adsr(len(water), 0.3, 0.5)
    for at in [1.2, 4.6]:
        knock = (np.sin(2 * np.pi * 620 * t_(0.5)) * np.exp(-t_(0.5) * 9) + 0.5 * np.sin(2 * np.pi * 1450 * t_(0.5)) * np.exp(-t_(0.5) * 16)
                 + bp_fast(noise(0.5, 0.6), 800, 4000) * np.exp(-t_(0.5) * 60))
        mix(out, 0.5 * knock, at)
    return out


def alarm_clock():
    out = silence(4.4)
    for g in range(4):
        for i in range(4):
            mix(out, tone(2050, 0.07, 0.35, a=0.002, r=0.005, harmonics=[(1, 1), (3, 0.3)]), 0.15 + g * 1.05 + i * 0.12)
    return out


# id, 名前, 読み, 合成する関数, ヒント（答えのあとに出す）
SOUNDS = [
    ("jiho", "時報（ポッ、ポッ、ポッ、ポーン）", "じほう", jiho, "ラジオや電話の時報。440Hzが3回、最後に880Hz"),
    ("ambulance", "救急車のサイレン", "きゅうきゅうしゃのサイレン", ambulance, "ピーポー：2つの高さの音をくり返す"),
    ("police", "パトカーのサイレン", "パトカーのサイレン", police, "ウーーーッと上がって下がる"),
    ("firetruck", "消防車のサイレンと鐘", "しょうぼうしゃのサイレンとかね", firetruck, "ウーーとカンカンの鐘"),
    ("railroad", "踏切の警報音", "ふみきりのけいほうおん", railroad, "カンカンカン"),
    ("cuckoo", "横断歩道の信号（カッコー）", "おうだんほどうのしんごう、カッコー", cuckoo, "目の不自由な人のための音響式信号機"),
    ("piyopiyo", "横断歩道の信号（ピヨピヨ）", "おうだんほどうのしんごう、ピヨピヨ", piyopiyo, "カッコーと交互に鳴ることも"),
    ("school", "学校のチャイム（キーンコーンカーンコーン）", "がっこうのチャイム", westminster, "ウェストミンスターの鐘（1793年ごろ）"),
    ("microwave", "電子レンジの「チン」", "でんしレンジのチン", microwave, "温め終わりの合図"),
    ("thermometer", "体温計の「ピピピッ」", "たいおんけいのピピピッ", thermometer, "測り終わりの合図"),
    ("kurodenwa", "黒電話のベル", "くろでんわのベル", kurodenwa, "ジリリリン"),
    ("doorbell", "玄関のチャイム（ピンポーン）", "げんかんのチャイム、ピンポーン", doorbell, "インターホン"),
    ("horn", "車のクラクション", "くるまのクラクション", horn, "プッ、プーー"),
    ("station", "駅の発車ベル（ジリリリ）", "えきのはっしゃベル", station_bell, "昔ながらの電鈴"),
    ("hotaru", "閉店の音楽（蛍の光）", "へいてんのおんがく、ほたるのひかり", hotaru, "スコットランド民謡。お店の閉店まぎわに流れる"),
    ("train", "電車の走る音（ガタンゴトン）", "でんしゃのはしるおと、ガタンゴトン", train, "レールのつなぎ目の音"),
    ("ecg", "心電図モニターの音", "しんでんずモニターのおと", ecg, "ピッ…ピッ…と心拍に合わせて"),
    ("correct", "クイズの正解音（ピンポンピンポン）", "クイズのせいかいおん", quiz_correct, "テレビのクイズ番組でおなじみ"),
    ("wrong", "クイズの不正解音（ブッブー）", "クイズのふせいかいおん", quiz_wrong, "ハズレの合図"),
    ("applause", "拍手", "はくしゅ", applause, "パチパチパチ"),
    ("waves", "波の音", "なみのおと", waves, "ザザーン"),
    ("furin", "風鈴", "ふうりん", furin, "チリンチリン。夏の音"),
    ("templebell", "お寺の鐘（ゴーン）", "おてらのかね", temple_bell, "除夜の鐘"),
    ("hyoshigi", "火の用心の拍子木（カチカチ）", "ひのようじんのひょうしぎ", hyoshigi, "夜回りの音"),
    ("shishiodoshi", "ししおどし（カコーン）", "ししおどし", shishiodoshi, "日本庭園の竹の音"),
    ("alarm", "目覚まし時計（ピピピピ）", "めざましどけい", alarm_clock, "朝の音"),
]


def write_m4a(y, path):
    y = y / max(1e-9, np.max(np.abs(y))) * 0.89
    pcm = (y * 32767).astype(np.int16)
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as f:
        tmp = f.name
    with wave.open(tmp, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", tmp, "-c:a", "aac", "-b:a", "96k", path], check=True)
    os.remove(tmp)


def main():
    os.makedirs(OUT, exist_ok=True)
    catalog = []
    for sid, name, reading, fn, hint in SOUNDS:
        y = fn()
        write_m4a(y, os.path.join(OUT, sid + ".m4a"))
        catalog.append({"id": sid, "name": name, "reading": reading, "hint": hint, "sec": round(len(y) / SR, 1)})
        print(sid, round(len(y) / SR, 1), "秒")
    json.dump(catalog, open(os.path.join(ROOT, "sounds.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
