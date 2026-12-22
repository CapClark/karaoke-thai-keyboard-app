"""App Store screenshots, 2026-12 style: bold brand gradient, big two-line headline, a real
phone screen, and one oversized callout that breaks out of the phone (the style the top
keyboard apps use: SwiftKey's popped-out bubble, Grammarly's single brand colour, Kibik's
headline you can read at search-result size).

The phone screens are real: Messages on the iPhone 18 Pro simulator with Karaoke Thai typing,
captured by DemoUITests (DEMO_APP=com.apple.MobileSMS, DEMO_LEAVE_LAST=1 so the guesses show
in the bar). Only the conversation above the message box is drawn here, in Messages' own
style, and every Thai line "you" send is the engine's first guess for its karaoke spelling.

    python3 tools/store_frames.py CAPTURE_DIR [IPAD_CAPTURE_DIR]
        ->  ios/appstore/shots/frames/{th,en}/iphone_{6.9,6.3}_N.png (and ipad_13_N.png)

CAPTURE_DIR holds kb_paikin.png, kb_krub.png, kb_khob.png, kb_sawat.png (Messages, 1206x2622)
and paywall.png (the app's unlock sheet). IPAD_CAPTURE_DIR holds the same names from the
iPad Pro 13" simulator (2064x2752); its key rows for DemoUITests are in tools/store_shots.sh.
"""
import subprocess
import sys
import tempfile
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "ios/appstore/shots/frames"
RENDER = ROOT / "tools/render_text.swift"
BIN = Path(tempfile.gettempdir()) / "karaoke_render_text_v2"

W, H = 1320, 2868
K = 1.0  # callout scale: 1 on iPhone, larger on iPad
TOP, BOTTOM = (255, 138, 71), (227, 64, 121)  # the app icon's orange and pink
INK = "1C1C1E"


def text(t, size, weight=1, colour="FFFFFF"):
    """One line of text, shaped by macOS (Thai included), trimmed to its ink."""
    if not BIN.exists():
        subprocess.run(["swiftc", "-O", str(RENDER), "-o", str(BIN)], check=True)
    f = Path(tempfile.mkstemp(suffix=".png")[1])
    subprocess.run([str(BIN), str(f), str(size), str(weight), colour, t], check=True)
    im = Image.open(f).convert("RGBA")
    box = im.getchannel("A").getbbox()
    pad = int(size * 0.08)
    return im.crop((0, max(0, box[1] - pad), im.width, min(im.height, box[3] + pad)))


def gradient():
    g = Image.new("RGB", (W, H))
    d = ImageDraw.Draw(g)
    for y in range(H):
        t = y / H
        d.line([(0, y), (W, y)], fill=tuple(int(a + (b - a) * t) for a, b in zip(TOP, BOTTOM)))
    return g.convert("RGBA")


def shadow(size, radius, blur, alpha):
    s = Image.new("RGBA", (size[0] + blur * 4, size[1] + blur * 4), (0, 0, 0, 0))
    ImageDraw.Draw(s).rounded_rectangle((blur * 2, blur * 2, blur * 2 + size[0], blur * 2 + size[1]),
                                        radius, fill=(60, 10, 20, alpha))
    return s.filter(ImageFilter.GaussianBlur(blur))


def rounded(im, r):
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, im.width - 1, im.height - 1), r, fill=255)
    out = im.copy()
    out.putalpha(m)
    return out


# ---- the conversation drawn over the real Messages screen (1206x2622) ----

def bubble(t, sent):
    lbl = text(t, 51, 3, "FFFFFF" if sent else "000000")
    w, h = lbl.width - 30, max(lbl.height, 70)
    b = Image.new("RGBA", (w + 70, h + 50), (0, 0, 0, 0))
    ImageDraw.Draw(b).rounded_rectangle((0, 0, b.width - 1, b.height - 1), 54,
                                        fill=(0, 136, 255) if sent else (233, 233, 235))
    b.alpha_composite(lbl, ((b.width - lbl.width) // 2, (b.height - lbl.height) // 2))
    return b


def chat(raw, name, lines):
    im = Image.open(raw).convert("RGBA")
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, 620, 150), fill="white")               # the "◀ Karaoke Thai" back link
    clock = text("9:41", 51, 1, "000000")
    im.alpha_composite(clock, (185 - clock.width // 2 + 50, 70))
    d.rectangle((280, 160, 930, 480), fill="white")           # contact: avatar and phone number
    d.ellipse((523, 175, 683, 335), fill=(140, 152, 204))
    ini = text(name[0], 80, 1, "FFFFFF")
    im.alpha_composite(ini, (603 - ini.width // 2, 255 - ini.height // 2))
    nm = text(name + "  ›", 48, 1, "000000")
    d.rounded_rectangle((603 - nm.width // 2 - 20, 345, 603 + nm.width // 2 + 20, 425), 40,
                        fill="white", outline=(225, 225, 228), width=3)
    im.alpha_composite(nm, (603 - nm.width // 2, 385 - nm.height // 2))
    y = 1395
    for t, sent in reversed(lines):
        b = bubble(t, sent)
        y -= b.height + 14
        im.alpha_composite(b, (1206 - 48 - b.width if sent else 48, y))
    return im


def phone(screen, width=1000, radius=118, bez=18):
    """Screen in a thin black bezel, scaled to `width` px wide."""
    s = screen.resize((width, int(width * screen.height / screen.width)), Image.LANCZOS)
    s = rounded(s, radius)
    p = Image.new("RGBA", (s.width + bez * 2, s.height + bez * 2), (0, 0, 0, 0))
    ImageDraw.Draw(p).rounded_rectangle((0, 0, p.width - 1, p.height - 1), radius + bez, fill=(18, 18, 20))
    p.alpha_composite(s, (bez, bez))
    return p


# ---- iPad: Messages with its sidebar, on the iPad Pro 13" simulator (2064x2752, 2x) ----

SIDEBAR = (230, 233, 238)


def ipad_bubble(t, sent):
    lbl = text(t, 34, 3, "FFFFFF" if sent else "000000")
    w, h = lbl.width - 20, max(lbl.height, 46)
    b = Image.new("RGBA", (w + 46, h + 34), (0, 0, 0, 0))
    ImageDraw.Draw(b).rounded_rectangle((0, 0, b.width - 1, b.height - 1), 36,
                                        fill=(0, 136, 255) if sent else (233, 233, 235))
    b.alpha_composite(lbl, ((b.width - lbl.width) // 2, (b.height - lbl.height) // 2))
    return b


def ipad_chat(raw, name, lines, other):
    im = Image.open(raw).convert("RGBA")
    d = ImageDraw.Draw(im)
    # conversation list: this chat (selected) and one other
    d.rectangle((20, 270, 735, 680), fill=SIDEBAR)
    for i, (who, preview, sel) in enumerate([(name, lines[-1][0], True), other]):
        top = 282 + i * 190
        if sel:
            d.rounded_rectangle((32, top, 716, top + 186), 56, fill=(0, 136, 255))
        d.ellipse((82, top + 48, 172, top + 138), fill=(140, 152, 204))
        ini = text(who[0], 42, 1, "FFFFFF")
        im.alpha_composite(ini, (127 - ini.width // 2, top + 93 - ini.height // 2))
        nm = text(who, 36, 1, "FFFFFF" if sel else "000000")
        im.alpha_composite(nm, (198, top + 26))
        tm = text("9:40 AM", 30, 3, "D6E9FF" if sel else "8E8E93")
        im.alpha_composite(tm, (690 - tm.width, top + 30))
        pv = text(preview, 32, 3, "E6F1FF" if sel else "8E8E93")
        im.alpha_composite(pv.crop((0, 0, min(pv.width, 480), pv.height)), (198, top + 82))
    # chat header: avatar and name instead of the phone number
    d.rectangle((1150, 50, 1660, 270), fill="white")
    d.ellipse((1346, 62, 1466, 182), fill=(140, 152, 204))
    ini = text(name[0], 58, 1, "FFFFFF")
    im.alpha_composite(ini, (1406 - ini.width // 2, 122 - ini.height // 2))
    nm = text(name + "  ›", 34, 1, "000000")
    d.rounded_rectangle((1406 - nm.width // 2 - 16, 190, 1406 + nm.width // 2 + 16, 250), 30,
                        fill="white", outline=(225, 225, 228), width=2)
    im.alpha_composite(nm, (1406 - nm.width // 2, 220 - nm.height // 2))
    y = 1660
    for t, sent in reversed(lines):
        b = ipad_bubble(t, sent)
        y -= b.height + 10
        im.alpha_composite(b, (2064 - 40 - b.width if sent else 790, y))
    return im


# ---- callouts that break out of the phone ----

def card(content, pad=(64, 48), extra_bottom=0):
    pad = (int(pad[0] * K), int(pad[1] * K))
    c = Image.new("RGBA", (content.width + pad[0] * 2, content.height + pad[1] * 2 + extra_bottom), (0, 0, 0, 0))
    ImageDraw.Draw(c).rounded_rectangle((0, 0, c.width - 1, c.height - 1), int(56 * K), fill="white")
    c.alpha_composite(content, pad)
    return c


def row(parts, gap=34):
    gap = int(gap * K)
    w = sum(p.width for p in parts) + gap * (len(parts) - 1)
    h = max(p.height for p in parts)
    r = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    x = 0
    for p in parts:
        r.alpha_composite(p, (x, (h - p.height) // 2))
        x += p.width + gap
    return r


def transform(latin, thai, latin_size=64, thai_size=104):
    return card(row([text(latin, int(latin_size * K), 0, "8E8E93"), text("→", int(72 * K), 1, "E34079"),
                     text(thai, int(thai_size * K), 2, INK)]))


def chips(words, thai):
    pills = []
    for w in words:
        t = text(w, int(58 * K), 1, "E34079")
        p = Image.new("RGBA", (t.width + int(30 * K), t.height + int(36 * K)), (0, 0, 0, 0))
        ImageDraw.Draw(p).rounded_rectangle((0, 0, p.width - 1, p.height - 1), int(40 * K), fill=(253, 232, 238))
        p.alpha_composite(t, (int(15 * K), int(18 * K)))
        pills.append(p)
    return card(row([row(pills, 16), text("→", int(72 * K), 1, "E34079"), text(thai, int(110 * K), 2, INK)], 30), (52, 44))


# ---- frames ----

DEV = dict(head=124, sub=56, y0=170, width=1000, radius=118, bez=18, gap=90)


def frame(head, sub, screen, callout=None, callout_y=0):
    im = gradient()
    y = DEV["y0"]
    for line in head:
        t = text(line, DEV["head"], 2)
        im.alpha_composite(t, ((W - t.width) // 2, y))
        y += t.height + 6
    s = text(sub, DEV["sub"], 0, "FFF3EC")
    im.alpha_composite(s, ((W - s.width) // 2, y + 22))
    ph = phone(screen, DEV["width"], DEV["radius"], DEV["bez"])
    top = y + s.height + DEV["gap"]
    sh = shadow(ph.size, 136, 40, 120)
    im.alpha_composite(sh, ((W - ph.width) // 2 - 80, top - 80 + 30))
    im.alpha_composite(ph, ((W - ph.width) // 2, top))
    if callout is not None:
        if callout.width > W - 60:
            callout = callout.resize((W - 60, int(callout.height * (W - 60) / callout.width)), Image.LANCZOS)
        cy = top + callout_y
        cs = shadow(callout.size, 56, 30, 110)
        im.alpha_composite(cs, ((W - callout.width) // 2 - 60, cy - 60 + 24))
        im.alpha_composite(callout, ((W - callout.width) // 2, cy))
    return im.convert("RGB")


def build(cap, lang):
    th = lang == "th"
    nok = "นก" if th else "Nok"
    pay = Image.open(cap / "paywall.png").convert("RGBA").crop((40, 1370, 1166, 2350))
    pay_card = card(pay, (10, 30), 50)  # tall enough to cover the sheet's own button behind it
    return [
        frame(["พิมพ์คาราโอเกะ", "ได้ภาษาไทยทันที"] if th else ["Type karaoke.", "Get real Thai."],
              "ไม่ต้องสลับไปใช้แป้นไทย" if th else "No switching to the Thai keyboard",
              chat(cap / "kb_paikin.png", nok, [("เลิกงานยัง", False), ("เลิกแล้ว", True), ("กินข้าวยัง", False), ("ยังไม่กิน", True)]),
              transform("paikinkhaogan", "ไปกินข้าวกัน"), 470),
        frame(["พิมพ์ไทย", "เร็วเท่าพิมพ์แชท"] if th else ["Type Thai", "as fast as you chat"],
              "ใช้ในแอปแชท อีเมล และโน้ตได้" if th else "In your chats, email and notes",
              chat(cap / "kb_sawat.png", nok, [("สวัสดีค่ะ", False), ("ยินดีที่ได้รู้จักนะคะ", False)]),
              transform("sawatdeekrap", "สวัสดีครับ"), 600),
        frame(["สะกดแบบไหนก็ได้", "ได้คำที่ใช่"] if th else ["Spell it your way.", "Get the right Thai."],
              "krap · krub · khrap ได้ ครับ เหมือนกัน" if th else "krap, krub and khrap all give ครับ",
              chat(cap / "kb_krub.png", nok, [("ถึงบ้านยัง", False), ("ถึงบ้านแล้ว", True), ("พรุ่งนี้เจอกันแปดโมงนะ", False)]),
              chips(["krap", "krub", "khrap"], "ครับ"), 520),
        frame(["พิมพ์รวดเดียว", "ได้ทั้งประโยค"] if th else ["Whole phrases", "in one go"],
              "ไม่ต้องเว้นวรรคทีละคำ" if th else "No space needed between words",
              chat(cap / "kb_khob.png", nok, [("อร่อยไหม", False), ("อร่อยมากครับ", True), ("วันนี้เราเลี้ยงเอง", False)]),
              transform("khobkhunmakkrap", "ขอบคุณมากครับ", 58, 96), 520),
        frame(["จ่ายครั้งเดียว", "ไม่มีรายเดือน"] if th else ["Pay once.", "No subscription."],
              "ฟรีวันละ 20 คำ ทุกวัน" if th else "20 free Thai words every day",
              Image.open(cap / "paywall.png").convert("RGBA"), pay_card, 880),
    ]


def build_ipad(cap, ipad, lang):
    th = lang == "th"
    nok = "นก" if th else "Nok"
    mom = ("แม่" if th else "Mom", "ถึงบ้านแล้วบอกด้วยนะ", False)
    pay = Image.open(cap / "paywall.png").convert("RGBA").crop((40, 1370, 1166, 2350))
    pay_card = card(pay, (10, 30), 50)
    return [
        frame(["พิมพ์คาราโอเกะ", "ได้ภาษาไทยทันที"] if th else ["Type karaoke.", "Get real Thai."],
              "ไม่ต้องสลับไปใช้แป้นไทย" if th else "No switching to the Thai keyboard",
              ipad_chat(ipad / "kb_paikin.png", nok, [("เลิกงานยัง", False), ("เลิกแล้ว", True), ("กินข้าวยัง", False), ("ยังไม่กิน", True)], mom),
              transform("paikinkhaogan", "ไปกินข้าวกัน"), 600),
        frame(["พิมพ์ไทย", "เร็วเท่าพิมพ์แชท"] if th else ["Type Thai", "as fast as you chat"],
              "ใช้ในแอปแชท อีเมล และโน้ตได้" if th else "In your chats, email and notes",
              ipad_chat(ipad / "kb_sawat.png", nok, [("สวัสดีค่ะ", False), ("ยินดีที่ได้รู้จักนะคะ", False)], mom),
              transform("sawatdeekrap", "สวัสดีครับ"), 600),
        frame(["สะกดแบบไหนก็ได้", "ได้คำที่ใช่"] if th else ["Spell it your way.", "Get the right Thai."],
              "krap · krub · khrap ได้ ครับ เหมือนกัน" if th else "krap, krub and khrap all give ครับ",
              ipad_chat(ipad / "kb_krub.png", nok, [("ถึงบ้านยัง", False), ("ถึงบ้านแล้ว", True), ("พรุ่งนี้เจอกันแปดโมงนะ", False)], mom),
              chips(["krap", "krub", "khrap"], "ครับ"), 600),
        frame(["พิมพ์รวดเดียว", "ได้ทั้งประโยค"] if th else ["Whole phrases", "in one go"],
              "ไม่ต้องเว้นวรรคทีละคำ" if th else "No space needed between words",
              ipad_chat(ipad / "kb_khob.png", nok, [("อร่อยไหม", False), ("อร่อยมากครับ", True), ("วันนี้เราเลี้ยงเอง", False)], mom),
              transform("khobkhunmakkrap", "ขอบคุณมากครับ", 58, 96), 600),
        frame(["จ่ายครั้งเดียว", "ไม่มีรายเดือน"] if th else ["Pay once.", "No subscription."],
              "ฟรีวันละ 20 คำ ทุกวัน" if th else "20 free Thai words every day",
              Image.open(ipad / "paywall.png").convert("RGBA"), pay_card, 420),
    ]


def main():
    global W, H, K, DEV
    cap = Path(sys.argv[1])
    ipad = Path(sys.argv[2]) if len(sys.argv) > 2 else None
    for lang in ("th", "en"):
        d = OUT / lang
        d.mkdir(parents=True, exist_ok=True)
        W, H, K = 1320, 2868, 1.0
        DEV = dict(head=124, sub=56, y0=170, width=1000, radius=118, bez=18, gap=90)
        for n, im in enumerate(build(cap, lang), 1):
            im.save(d / f"iphone_6.9_{n}.png")
            im.resize((1206, 2622), Image.LANCZOS).save(d / f"iphone_6.3_{n}.png")
            print(d / f"iphone_6.9_{n}.png")
        if ipad:
            W, H, K = 2064, 2752, 1.45
            DEV = dict(head=150, sub=66, y0=130, width=1440, radius=56, bez=22, gap=80)
            for n, im in enumerate(build_ipad(cap, ipad, lang), 1):
                im.save(d / f"ipad_13_{n}.png")
                print(d / f"ipad_13_{n}.png")


if __name__ == "__main__":
    main()
