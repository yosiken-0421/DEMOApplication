#!/usr/bin/env python3
"""効果音イントロドン用に、ウィキメディア・コモンズの自由ライセンス（CC0・CC BY・CC BY-SA・パブリックドメイン）の
録音を集める。コモンズは自由に再配布できるファイルだけを置く場所なので、表示（作者・ライセンス）を守ればアプリに入れられる。

  --probe "検索語1;検索語2"  : 検索して候補（ファイル名・ライセンス・長さ）を表示する（書き込みはしない）
  （引数なし）              : introdon_commons_sounds_def.json の一覧のファイルを取ってきて
                               apps/IntroDon/Resources/Sounds/<id>.m4a（最大 max 秒、頭の無音を除く）と
                               apps/IntroDon/Resources/sounds_commons.json（名前・作者・ライセンス・出典URL）を作る
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request

API = "https://commons.wikimedia.org/w/api.php"
UA = "IntroDonpisha/1.0 (https://github.com/yosiken-0421/DEMOApplication; sound quiz with attribution)"
ROOT = "apps/IntroDon/Resources"
DEF = os.path.join(os.path.dirname(__file__), "introdon_commons_sounds_def.json")
OK_LICENSE = re.compile(r"^(CC0|CC BY(-SA)? [1-4]\.0|CC BY(-SA)? 2\.5|CC BY(-SA)? 2\.0|Public domain|PD|cc-by|cc-by-sa)", re.I)
_last = 0.0


def api(params):
    global _last
    params = dict(params, format="json", formatversion="2")
    url = API + "?" + urllib.parse.urlencode(params)
    for attempt in range(5):
        w = 0.3 - (time.time() - _last)
        if w > 0:
            time.sleep(w)
        _last = time.time()
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": UA}), timeout=30) as r:
                return json.loads(r.read().decode("utf-8"))
        except Exception as e:
            print("  retry", e)
            time.sleep(4 * (attempt + 1))
    return None


def strip_html(s):
    return re.sub(r"<[^>]+>", "", s or "").strip()


def info(titles):
    r = api({"action": "query", "prop": "imageinfo", "titles": "|".join(titles),
             "iiprop": "url|extmetadata|mediatype|mime|size", "iiextmetadatalanguage": "ja"})
    out = {}
    for p in (r or {}).get("query", {}).get("pages", []):
        ii = (p.get("imageinfo") or [{}])[0]
        md = ii.get("extmetadata", {})
        out[p["title"]] = {
            "url": ii.get("url"), "page": ii.get("descriptionurl"), "mime": ii.get("mime"),
            "mediatype": ii.get("mediatype"), "size": ii.get("size"),
            "license": strip_html(md.get("LicenseShortName", {}).get("value")),
            "artist": strip_html(md.get("Artist", {}).get("value"))[:80],
            "desc": strip_html(md.get("ImageDescription", {}).get("value"))[:120],
            "duration": None,
        }
    return out


def probe(words):
    for w in words:
        r = api({"action": "query", "list": "search", "srsearch": w + " filetype:audio", "srnamespace": "6", "srlimit": "12"})
        titles = [x["title"] for x in (r or {}).get("query", {}).get("search", [])]
        print(f"== {w}")
        if not titles:
            continue
        inf = info(titles)
        for t in titles:
            i = inf.get(t, {})
            ok = "OK " if OK_LICENSE.match(i.get("license") or "") else "NG "
            print(f"   {ok}{t} | {i.get('license')} | {i.get('size')}B | {i.get('artist')} | {i.get('desc')}")


def ffprobe_duration(path):
    r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path],
                       capture_output=True, text=True)
    try:
        return float(r.stdout.strip())
    except ValueError:
        return 0.0


def build():
    items = json.load(open(DEF, encoding="utf-8"))
    os.makedirs(os.path.join(ROOT, "Sounds"), exist_ok=True)
    inf = {}
    titles = [it["file"] for it in items]
    for i in range(0, len(titles), 40):
        inf.update(info(titles[i:i + 40]))
    catalog = []
    for it in items:
        i = inf.get(it["file"])
        if not i or not i.get("url"):
            print("✗ 見つからない:", it["file"])
            continue
        lic = i.get("license") or ""
        if not OK_LICENSE.match(lic):
            print("✗ ライセンスが対象外:", it["file"], lic)
            continue
        with tempfile.TemporaryDirectory() as d:
            src = os.path.join(d, "src" + os.path.splitext(i["url"])[1])
            data = None
            for attempt in range(6):
                time.sleep(3 if attempt == 0 else 20 * attempt)
                try:
                    req = urllib.request.Request(i["url"], headers={"User-Agent": UA})
                    with urllib.request.urlopen(req, timeout=60) as r:
                        data = r.read()
                    break
                except Exception as e:
                    print("  retry download", it["id"], e)
            if data is None:
                print("✗ ダウンロードできない:", it["file"])
                continue
            with open(src, "wb") as f:
                f.write(data)
            out = os.path.join(ROOT, "Sounds", it["id"] + ".m4a")
            start = it.get("start", 0)
            mx = it.get("max", 10)
            af = "silenceremove=start_periods=1:start_threshold=-45dB,afade=t=out:st=%s:d=0.6,loudnorm=I=-16:TP=-1.5" % max(0.5, mx - 0.6)
            subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-ss", str(start), "-i", src, "-t", str(mx), "-ac", "1",
                            "-af", af, "-c:a", "aac", "-b:a", "96k", out], check=True)
            dur = ffprobe_duration(out)
        catalog.append({"id": it["id"], "name": it["name"], "reading": it.get("reading"), "hint": it.get("hint"),
                        "replaces": it.get("replaces"),
                        "sec": round(dur, 1), "credit": {"author": i.get("artist") or "不明", "license": lic,
                                                          "source": i.get("page"), "file": it["file"]}})
        print(f"✓ {it['id']} {it['name']} {round(dur, 1)}秒 {lic} / {i.get('artist')}")
    json.dump(catalog, open(os.path.join(ROOT, "sounds_commons.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    summary = "### コモンズの効果音\n" + "\n".join(
        f"- {c['name']}：{c['credit']['file']}（{c['credit']['license']}・{c['credit']['author']}）" for c in catalog)
    print(summary)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8").write(summary + "\n")


if __name__ == "__main__":
    if "--probe" in sys.argv:
        probe(sys.argv[sys.argv.index("--probe") + 1].split(";"))
    else:
        build()
