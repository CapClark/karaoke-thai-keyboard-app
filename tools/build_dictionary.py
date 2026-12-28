"""Build ios/App/dictionary.sqlite, the app's offline Thai-English dictionary.

Source: VOLUBILIS Duo (Thai to English) by Belisan, CC BY-SA 4.0, about 8.6 MB. Fetch it with
    curl -L -o tools/data/volubilis/volubilis_duo_eng.xlsx \
        https://sourceforge.net/projects/belisan/files/latest/download
plus tools/dictionary_hand.tsv (chat words and particles). The result is CC BY-SA 4.0 too.

Word counts from web/dict.js rank the results; sound keys come from web/phonemes.js, so a
search by sound follows the keyboard's own rules. Usage: python3 tools/build_dictionary.py
"""
import json
import math
import re
import sqlite3
import subprocess
import xml.etree.ElementTree as ET
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
SRC = HERE / "data/volubilis/volubilis_duo_eng.xlsx"
OUT = HERE.parent / "ios/App/dictionary.sqlite"
NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"

POS = [("n. prop", "name"), ("org", "name"), ("n", "noun"), ("v", "verb"), ("adj", "adjective"), ("adv", "adverb"),
       ("prep", "preposition"), ("conj", "conjunction"), ("pref", "prefix"), ("suff", "suffix"),
       ("pr", "pronoun"), ("num", "number"), ("interj", "exclamation"), ("excl", "exclamation"),
       ("part", "particle"), ("loc", "phrase"), ("xp", "phrase"), ("abv", "abbreviation"), ("acron", "abbreviation")]
USAGE = {"obsol": "old", "poet": "poetic", "reg., isan": "Isan", "reg": "regional", "inf": "informal",
         "oral": "spoken", "royal": "royal", "form": "formal", "pej": "insulting", "fam": "informal",
         "lit": "literary", "relig": "religious"}
# Left out so the app keeps its age rating.
CRUDE = re.compile(r"\b(fuck\w*|cunt\w*|shit\w*|bitch\w*|whore\w*|cock|dick|prick|pussy|asshole|arsehole|"
                   r"motherfuck\w*|nigger\w*|slut\w*|wank\w*|tits?|cum|bastards?|faggot\w*|blow ?jobs?)\b", re.I)
LEVEL = {"A0": 0, "A1": 1, "A2": 2}
STOP = set("a an the to of in on at or and be is are for with by from as".split())


TYPOS = dict(line.split() for line in (HERE / "dictionary_typos.txt").read_text().splitlines() if line and line[0] != "#")


def rows():
    z = zipfile.ZipFile(SRC)
    strings = []
    for _, e in ET.iterparse(z.open("xl/sharedStrings.xml")):
        if e.tag == NS + "si":
            strings.append("".join(t.text or "" for t in e.iter(NS + "t")))
            e.clear()
    for _, e in ET.iterparse(z.open("xl/worksheets/sheet1.xml")):
        if e.tag != NS + "row":
            continue
        r = {}
        for c in e.iter(NS + "c"):
            v = c.find(NS + "v")
            if v is not None:
                s = strings[int(v.text)] if c.get("t") == "s" else v.text
                r[re.match("[A-Z]+", c.get("r"))[0]] = re.sub(r"\s+", " ", s.replace("\xa0", " ")).strip()
        e.clear()
        yield r


def thai_forms(d):
    """'แอลฟา = แอลฟ่า' lists two spellings; notes in brackets and '...' are not part of the word."""
    d = re.sub(r"\([^)]*\)|\[[^\]]*\]", " ", d)
    d = d.split("/")[0]  # "แจ้งเกิด/ตาย" is one phrase with a choice, not two words
    for t in re.split(r"[=;]", d):
        t = re.sub(r"\s+ๆ", "ๆ", t.replace("…", " ").replace("...", " "))
        t = re.sub(r"\s+", " ", t).strip(" -,")
        if re.search("[ก-ฮ]", t) or t == "ๆ":
            yield t


def pos_of(f):
    f = f.lower().strip("( ")
    return next((name for start, name in POS if f.startswith(start)), "")


def usage_of(g):
    g = g.lower().strip("() ")
    return next((name for start, name in USAGE.items() if g.startswith(start)), "")


def items_of(e):
    """Meanings, split on ';' but not inside brackets; crude ones dropped."""
    out, depth, cur = [], 0, ""
    for ch in e:
        depth += (ch in "[(") - (ch in "])")
        if ch == ";" and depth <= 0:
            out.append(cur)
            cur = ""
        else:
            cur += ch
    out.append(cur)
    seen, keep = set(), []
    out = [re.sub(r"[a-z]+", lambda m: TYPOS.get(m[0], m[0]), x) for x in out]
    for x in out:
        x = re.sub(r"\s+", " ", x).strip(" ,")
        x = re.sub(r"\s+([!?,])", r"\1", x)
        if x and x.lower() not in seen and not CRUDE.search(x):
            seen.add(x.lower())
            keep.append(x)
    return keep


def plain(x):
    """A meaning as someone would search it: no notes, no leading article or 'to'."""
    x = re.sub(r"\([^)]*\)|\[[^\]]*\]", " ", x.lower().replace("’", "'"))
    return re.sub(r"^(to|be|a|an|the) (?=\w)", "", re.sub(r"[^a-z0-9' ]+", " ", x).strip())


def tokens(x):
    return [t for t in (w.replace("'", "") for w in re.sub(r"[^a-z0-9' ]+", " ", x.lower()).split()) if t]


def main():
    src = (HERE.parent / "web/dict.js").read_text(encoding="utf-8")
    d = json.loads(src[src.index("=") + 1:src.rindex(";")])
    freq = dict(zip(d["w"], d["f"]))

    words = defaultdict(lambda: {"rom": "", "roms": Counter(), "senses": []})
    for line in (HERE / "dictionary_hand.tsv").read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            thai, rom, pos, mean, use = (line.split("\t") + [""])[:5]
            w = words[thai]
            w["rom"] = w["rom"] or rom
            w["senses"].append((1, pos_of(pos), items_of(mean), use, "", ""))
    for r in list(rows())[2:]:
        if "D" not in r or "E" not in r or r.get("F", "") == "[TM]" or "vulg" in r.get("G", ""):
            continue
        items = items_of(r["E"])
        if not items:
            continue
        lv = r.get("L", "").upper().split()
        level = min([LEVEL.get(x, 9) for x in lv] or [9])
        if level == 9:
            level = 6 if "X" in lv else 4 if "U" in lv or "S" in lv else 3
        roms = re.sub(r"\[[^\]]*\]|\([^)]*\)|\.\.\.|…", " ", r.get("B", "").split("/")[0])
        roms = [re.sub(r"\s+", " ", x).strip(" -") for x in re.split("[=;]", roms)]
        forms = list(thai_forms(r["D"]))
        classif = "" if r.get("J", "") in ("", "n/a") else ", ".join(re.findall(r"\(([ก-๙]+)\)", r["J"]))
        for n, thai in enumerate(forms):
            if level == 6 and thai not in freq:
                continue  # rare technical names (species, products): size and noise
            w = words[thai]
            rom = roms[n] if len(roms) == len(forms) else roms[0]
            w["roms"][rom] += 1
            w["senses"].append((level, pos_of(r.get("F", "")), items, usage_of(r.get("G", "")), classif, rom))

    for w in words.values():
        if w["roms"]:
            # The usual spelling. A few source rows sit under the wrong word ("jaeng tai", to give
            # notice of a death, under ตาย): their spelling is that of a longer phrase, so drop them.
            w["rom"] = min(w["roms"], key=lambda r: (-w["roms"][r], len(r)))
            short = min(map(len, w["roms"]))
            if len(w["rom"]) >= short + 4:
                w["rom"] = min(w["roms"], key=len)
            w["senses"] = [x for x in w["senses"] if len(x[5]) < len(w["rom"]) + 4]

    order = sorted(words, key=lambda t: (-freq.get(t, 0), len(t), t))
    roms = [words[t]["rom"] for t in order]
    keys = json.loads(subprocess.run(
        ["node", "-e", "const P=require(process.argv[1]);let s='';process.stdin.on('data',c=>s+=c).on('end',()=>"
         "console.log(JSON.stringify(JSON.parse(s).map(r=>P.tokenize(r).key))))", str(HERE.parent / "web/phonemes.js")],
        input=json.dumps(roms), capture_output=True, text=True, check=True).stdout)

    OUT.unlink(missing_ok=True)
    db = sqlite3.connect(OUT)
    db.executescript("""
        PRAGMA page_size=4096;
        CREATE TABLE word(id INTEGER PRIMARY KEY, thai TEXT NOT NULL, rom TEXT NOT NULL, key TEXT NOT NULL, senses TEXT NOT NULL);
        CREATE TABLE eng(tok TEXT NOT NULL, id INTEGER NOT NULL, score INTEGER NOT NULL, PRIMARY KEY(tok, id)) WITHOUT ROWID;
    """)
    n_eng = 0
    for i, thai in enumerate(order, 1):  # id order = most used first
        senses = sorted(words[thai]["senses"], key=lambda s: s[0])  # everyday meanings first
        seen, lines, best = set(), [], {}
        rank = 4 * math.log10(freq.get(thai, 0) + 1)
        for k, (level, pos, items, use, classif, _) in enumerate(senses):
            items = [x for x in items if (pos, x.lower()) not in seen]
            if not items:
                continue
            seen.update((pos, x.lower()) for x in items)
            lines.append("\t".join([pos, "; ".join(items), use, classif]))
            for j, x in enumerate(items):
                p = plain(x)
                toks = tokens(p)
                for t in set(toks):
                    if len(toks) > 1 and t in STOP:
                        continue
                    fit = 60 if len(toks) == 1 else 30 / len(toks)
                    s = fit + rank + {0: 20, 1: 14, 2: 9, 3: 4}.get(level, 0) - 3 * min(j, 6) - 2 * min(k, 6) - (8 if use else 0)
                    best[t] = max(best.get(t, -99), round(s))
        db.execute("INSERT INTO word VALUES(?,?,?,?,?)", (i, thai, words[thai]["rom"], keys[i - 1], "\n".join(lines)))
        db.executemany("INSERT INTO eng VALUES(?,?,?)", [(t, i, s) for t, s in best.items()])
        n_eng += len(best)
    db.executescript("CREATE INDEX word_thai ON word(thai); CREATE INDEX word_key ON word(key);")
    db.commit()
    db.execute("VACUUM")
    db.close()
    top = sorted(freq, key=lambda t: -freq[t])
    print(f"{len(order)} words, {n_eng} English index rows, {OUT.stat().st_size / 1e6:.1f} MB")
    for n in (1000, 5000, 25000):
        print(f"  covers {100 * sum(t in words for t in top[:n]) / n:.0f}% of the top {n}")


if __name__ == "__main__":
    main()
