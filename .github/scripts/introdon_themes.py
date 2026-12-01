#!/usr/bin/env python3
"""イントロどんぴしゃ: 「日本ロック」「ジャパレゲ」などのテーマで出題するための曲リストを作る。

テーマの中身は日本語版 Wikipedia のカテゴリから集める（推測では入れない）。
  - artist テーマ：カテゴリに入っている歌手・バンド（例：日本のレゲエ・ミュージシャン）
  - song テーマ  ：カテゴリに入っている曲（例：クリスマスソング）
歌手・曲は iTunes Search API（日本のストア）で原曲を探し、trackId を入れる。

出力: apps/IntroDon/Resources/themes.json
  [{ "n": テーマ名, "k": 読み・別名（検索用）, "d": 説明, "src": 出典カテゴリ, "kind": "artist"|"song",
     "artists": [歌手名...], "songs": [{t,a,id,y,ms,ag}, ...] }]

使い方:
  python3 introdon_themes.py --probe "レゲエ;ロック・バンド"   # カテゴリ名を探す（書き込まない）
  python3 introdon_themes.py                                   # themes.json を作る
"""
import json
import os
import re
import sys
import time
import unicodedata
import urllib.parse
import urllib.request

OUT = "apps/IntroDon/Resources/themes.json"
HITS = "apps/IntroDon/Resources/hits.json"
WIKI = "https://ja.wikipedia.org/w/api.php"
ITUNES = "https://itunes.apple.com/search"
UA = "IntroDonpisha/1.0 (https://github.com/yosiken-0421/DEMOApplication; theme lists for a quiz app)"

# テーマ定義：cats はカテゴリ名（"Category:" なし）。depth はサブカテゴリをたどる深さ
THEMES = json.load(open(os.path.join(os.path.dirname(__file__), "introdon_themes_def.json"), encoding="utf-8"))

_last = {}


def get(url, host, interval):
    for attempt in range(6):
        wait = interval - (time.time() - _last.get(host, 0))
        if wait > 0:
            time.sleep(wait)
        _last[host] = time.time()
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.loads(r.read().decode("utf-8"))
        except Exception as e:
            print("   retry", host, e, flush=True)
            time.sleep(5 * (attempt + 1))
    return None


def wiki(params):
    params = dict(params, format="json", formatversion="2")
    return get(WIKI + "?" + urllib.parse.urlencode(params), "wiki", 0.25)


def itunes(params):
    return get(ITUNES + "?" + urllib.parse.urlencode(params), "itunes", 3.0)


def nfkc(s):
    return unicodedata.normalize("NFKC", s or "")


def norm(s):
    s = nfkc(s).lower()
    return "".join(c for c in s if unicodedata.category(c)[0] not in "PSZC" and c not in "・〜~ー-‐―☆★♥♡")


ARTIST_SEPS = [" feat", " Feat", " featuring", " with ", " With ", "&", "×", "、", ",", " and ", "/", " x ", " X "]


def primary(a):
    s = nfkc(a)
    for sep in ARTIST_SEPS:
        i = s.find(sep)
        if i > 0:
            s = s[:i]
    return norm(s)


def page_base(p):
    return re.sub(r"\s*\([^()]*\)$", "", p).strip()


# ---------- Wikipedia カテゴリ ----------

def category_members(cat, depth, limit=3000):
    """カテゴリの記事（名前空間0）を集める。サブカテゴリは depth までたどる"""
    pages, seen_cats = [], set()
    queue = [(cat, 0)]
    while queue and len(pages) < limit:
        c, d = queue.pop(0)
        if c in seen_cats:
            continue
        seen_cats.add(c)
        cont = None
        while True:
            p = {"action": "query", "list": "categorymembers", "cmtitle": "Category:" + c,
                 "cmlimit": "500", "cmtype": "page|subcat"}
            if cont:
                p["cmcontinue"] = cont
            r = wiki(p)
            if not r:
                break
            for m in r.get("query", {}).get("categorymembers", []):
                if m["ns"] == 0:
                    if m["title"] not in pages:
                        pages.append(m["title"])
                elif m["ns"] == 14 and d < depth:
                    queue.append((m["title"].split(":", 1)[1], d + 1))
            cont = r.get("continue", {}).get("cmcontinue")
            if not cont:
                break
    return pages


def page_lengths(titles):
    """記事の長さ（有名さの目安）"""
    out = {}
    for i in range(0, len(titles), 50):
        r = wiki({"action": "query", "prop": "info", "titles": "|".join(titles[i:i + 50])})
        for p in (r or {}).get("query", {}).get("pages", []):
            out[p["title"]] = p.get("length", 0)
    return out


def extracts_intro(titles):
    out = {}
    for i in range(0, len(titles), 20):
        r = wiki({"action": "query", "prop": "extracts", "exintro": 1, "explaintext": 1, "exlimit": "20",
                  "titles": "|".join(titles[i:i + 20])})
        for p in (r or {}).get("query", {}).get("pages", []):
            out[p["title"]] = p.get("extract") or ""
    return out


# ---------- iTunes ----------

BAD = ["live", "ライブ", "karaoke", "カラオケ", "instrumental", "インスト", "remix", "リミックス", "off vocal",
       "オフボーカル", "acoustic", "アコースティック", "ver.", "version", "バージョン", "cover", "カバー",
       "オルゴール", "music box", "tv size", "tvサイズ", "short", "demo", "remaster", "リマスター", "edit"]


def bad_title(t):
    lt = nfkc(t).lower()
    return any(b in lt for b in BAD)


def artist_ok(want, got):
    pw, pg = primary(want), primary(got)
    if not pw or not pg:
        return False
    if pw == pg or norm(got) == norm(want):
        return True
    return len(pw) >= 4 and (pg.startswith(pw) or pw.startswith(pg) and len(pg) >= 4)


def track_of(t):
    y = int(t["releaseDate"][:4]) if t.get("releaseDate") else 0
    return {"t": t["trackName"], "a": t["artistName"], "id": t["trackId"], "y": y,
            "ms": int(t.get("trackTimeMillis") or 0), "ag": t.get("primaryGenreName", "")}


def artist_songs(name, n, western=False):
    r = itunes({"term": name, "entity": "song", "attribute": "artistTerm", "country": "US" if western else "JP",
                "lang": "ja_jp", "limit": "50"})
    out, titles = [], set()
    for t in (r or {}).get("results", []):
        if t.get("kind") != "song" or not t.get("trackId") or not artist_ok(name, t.get("artistName", "")):
            continue
        if bad_title(t.get("trackName", "")) or bad_title(t.get("collectionName", "")) and "best" not in nfkc(t.get("collectionName", "")).lower():
            continue
        if t.get("isStreamable") is False:
            continue
        key = norm(re.split(r"[(（\-〜~]", nfkc(t["trackName"]))[0])
        if not key or key in titles:
            continue
        titles.add(key)
        out.append(track_of(t))
        if len(out) >= n:
            break
    return out


def find_song(title, artist):
    r = itunes({"term": f"{title} {artist}", "entity": "song", "country": "JP", "lang": "ja_jp", "limit": "25"})
    best = None
    for t in (r or {}).get("results", []):
        if t.get("kind") != "song" or not artist_ok(artist, t.get("artistName", "")):
            continue
        if norm(re.split(r"[(（]", nfkc(t.get("trackName", "")))[0]) != norm(title):
            continue
        if bad_title(t.get("trackName", "")):
            continue
        if best is None or (t.get("releaseDate", "9") < best.get("releaseDate", "9")):
            best = t
    return track_of(best) if best else None


# ---------- テーマ ----------

NAME_SUFFIX = re.compile(r"\s*\((?:[^()]*?)(?:バンド|歌手|ミュージシャン|グループ|ユニット|音楽グループ|アイドルグループ|ラッパー|DJ|シンガーソングライター|アーティスト|音楽家)[^()]*\)$")


def artist_name(title):
    return NAME_SUFFIX.sub("", title).strip()


SONG_ARTIST = re.compile(r"(?:は|、)\s*([^、。]{1,40}?)(?:の|による)(?:\d+(?:枚|作)目の)?(?:メジャー|インディーズ)?(?:\d+(?:st|nd|rd|th))?\s*(?:楽曲|シングル|曲|配信限定シングル|両A面シングル)")


DESCRIPTOR = re.compile(r"^.*(?:バンド|グループ|ユニット|歌手|シンガーソングライター|シンガー|ラッパー|デュオ|トリオ|DJ|音楽家|ミュージシャン|アーティスト|声優|アイドル|タレント|俳優|女優|作曲家|プロデューサー)\s*[・･]?\s*")


def clean_artist(a):
    a = a.strip("「」『』 ")
    b = DESCRIPTOR.sub("", a)
    return (b or a).strip("・ ")


def song_title_artist(page, intro):
    m = re.search(r"\(([^()]+?)の(?:曲|楽曲|シングル)\)$", page)
    title = page_base(page)
    if m:
        return title, m.group(1)
    m = SONG_ARTIST.search(intro[:300])
    if m:
        return title, clean_artist(m.group(1))
    return None


def build_artist_theme(th, hits_by_artist):
    pages = []
    for c in th["cats"]:
        got = category_members(c, th.get("depth", 1))
        print(f"   Category:{c} → {len(got)} 件", flush=True)
        pages += [p for p in got if p not in pages]
    pages = [p for p in pages if not re.search(r"一覧|ディスコグラフィ|の作品$|^List", p)]
    lens = page_lengths(pages)
    names = [(artist_name(p), lens.get(p, 0), p) for p in pages]
    # ヒット曲リストにある歌手を先に、あとは記事の長い順（有名さの目安）
    names.sort(key=lambda x: (0 if primary(x[0]) in hits_by_artist else 1, -x[1]))
    cands = names[:th.get("max_artists", 60) * 2]
    intros = extracts_intro([p for _, _, p in cands])
    artists, songs = [], []
    for name, _, page in cands:
        if len(artists) >= th.get("max_artists", 60):
            break
        lead = intros.get(page, "").split("。")[0]
        japanese = "日本" in lead or th.get("foreign_ok", False)
        # 同じ名前の別の歌手と取り違えないように：外国の歌手はアメリカのストアで探し、ヒット曲リスト（日本のランキング）は使わない
        hs = hits_by_artist.get(primary(name), []) if japanese else [h for h in hits_by_artist.get(primary(name), []) if h.get("w") == 1]
        seen_ids = set()
        tracks = []
        for h in hs:
            if h["id"] in seen_ids:
                continue
            seen_ids.add(h["id"])
            tracks.append({"t": h["t"], "a": h.get("aa") or h["a"], "id": h["id"], "y": h["y"] or h.get("ry") or 0,
                           "ms": h.get("ms") or 0, "ag": h.get("ag") or "", "r": h.get("r") or 0})
        need = th.get("per_artist", 6)
        if len(tracks) < need:
            more = artist_songs(name, need + 4, th.get("western", False) or not japanese)
            core = {norm(re.split(r"[(（\-〜~]", nfkc(x["t"]))[0]) for x in tracks}
            for x in more:
                k = norm(re.split(r"[(（\-〜~]", nfkc(x["t"]))[0])
                if x["id"] not in seen_ids and k not in core:
                    tracks.append(x)
                    core.add(k)
                    seen_ids.add(x["id"])
                if len(tracks) >= need:
                    break
        if not tracks:
            continue
        artists.append(name)
        songs += tracks[:max(need, len([t for t in tracks if t.get("r")]))]
        print(f"   {name}{'' if japanese else '（海外）'}: {len(tracks)} 曲", flush=True)
    return artists, songs


def build_song_theme(th, hits_by_title):
    pages = []
    for c in th["cats"]:
        got = category_members(c, th.get("depth", 0))
        print(f"   Category:{c} → {len(got)} 件", flush=True)
        pages += [p for p in got if p not in pages]
    pages = [p for p in pages if not re.search(r"一覧|アルバム", p)]
    # 記事の長い順（有名さの目安）
    lens = page_lengths(pages)
    pages.sort(key=lambda p: -lens.get(p, 0))
    pages = pages[:th.get("max_songs", 120) * 2]
    intros = extracts_intro(pages)
    songs, artists = [], []
    for p in pages:
        intro = intros.get(p, "")
        if re.search(r"アルバム|映画|ドラマ|小説|漫画|番組", intro.split("。")[0]) and not re.search(r"楽曲|シングル|曲", intro.split("。")[0]):
            continue
        ta = song_title_artist(p, intro)
        if not ta:
            continue
        title, artist = ta
        h = hits_by_title.get((norm(title), primary(artist)))
        if h and h.get("id"):
            tr = {"t": h["t"], "a": h.get("aa") or h["a"], "id": h["id"], "y": h["y"] or h.get("ry") or 0,
                  "ms": h.get("ms") or 0, "ag": h.get("ag") or "", "r": h.get("r") or 0}
        else:
            tr = find_song(title, artist)
        if not tr:
            print(f"   ✗ {title} / {artist}", flush=True)
            continue
        if any(x["id"] == tr["id"] for x in songs):
            continue
        songs.append(tr)
        if artist not in artists:
            artists.append(artist)
        print(f"   ✓ {title} / {artist}", flush=True)
        if len(songs) >= th.get("max_songs", 200):
            break
    return artists, songs


def probe(words):
    for w in words:
        r = wiki({"action": "query", "list": "search", "srsearch": w, "srnamespace": "14", "srlimit": "15"})
        titles = [x["title"] for x in (r or {}).get("query", {}).get("search", [])]
        info = wiki({"action": "query", "prop": "categoryinfo", "titles": "|".join(titles)}) if titles else None
        sizes = {p["title"]: p.get("categoryinfo", {}) for p in (info or {}).get("query", {}).get("pages", [])}
        print(f"== {w}")
        for t in titles:
            ci = sizes.get(t, {})
            print(f"   {t}  pages={ci.get('pages')} subcats={ci.get('subcats')}")


def main():
    if "--probe" in sys.argv:
        probe(sys.argv[sys.argv.index("--probe") + 1].split(";"))
        return
    only = None
    if "--only" in sys.argv:
        only = set(sys.argv[sys.argv.index("--only") + 1].split(";"))
    hits = json.load(open(HITS, encoding="utf-8"))
    hits_by_artist, hits_by_title = {}, {}
    for h in hits:
        if not h.get("id"):
            continue
        a = h.get("a") or h.get("aa") or ""
        hits_by_artist.setdefault(primary(a), []).append(h)
        if h.get("aa") and primary(h["aa"]) != primary(a):
            hits_by_artist.setdefault(primary(h["aa"]), []).append(h)
        t = norm(re.split(r"[(（〜~]| -|/", nfkc(h["t"]))[0])
        hits_by_title[(t, primary(a))] = h
    for k in hits_by_artist:
        hits_by_artist[k].sort(key=lambda h: (h.get("r") or 999))
    old = []
    if os.path.exists(OUT):
        old = json.load(open(OUT, encoding="utf-8"))
    result = {t["n"]: t for t in old}
    summary = ["### テーマの収集", "| テーマ | 歌手 | 曲 | 出典 |", "|---|---|---|---|"]
    for th in THEMES:
        if only and th["n"] not in only:
            continue
        print(f"== {th['n']}", flush=True)
        if th["kind"] == "artist":
            artists, songs = build_artist_theme(th, hits_by_artist)
        else:
            artists, songs = build_song_theme(th, hits_by_title)
        result[th["n"]] = {"n": th["n"], "k": th.get("k", []), "d": th.get("d", ""), "kind": th["kind"],
                           "src": ["Category:" + c for c in th["cats"]], "w": 1 if th.get("western") else 0,
                           "artists": artists, "songs": songs}
        summary.append(f"| {th['n']} | {len(artists)} | {len(songs)} | {', '.join(th['cats'])} |")
        json.dump(list(result.values()), open(OUT, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
    order = [t["n"] for t in THEMES]
    final = sorted(result.values(), key=lambda t: order.index(t["n"]) if t["n"] in order else 999)
    final = [t for t in final if t["n"] in order]
    json.dump(final, open(OUT, "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
    text = "\n".join(summary)
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8").write(text + "\n")


if __name__ == "__main__":
    main()
