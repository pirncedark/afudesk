"""AfuDesk Glory Glass sari-siyah vektor (SVG) logo, Android ve Windows ikon ureticisi."""

from __future__ import annotations

import math
import os
import struct
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "app"

SVG_CONTENT = """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" fill="none">
  <defs>
    <linearGradient id="obsidianBg" x1="64" y1="32" x2="448" y2="480" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#17171C"/>
      <stop offset="55%" stop-color="#0C0C0F"/>
      <stop offset="100%" stop-color="#070709"/>
    </linearGradient>
    <radialGradient id="amberAura" cx="50%" cy="38%" r="54%">
      <stop offset="0%" stop-color="#FFC800" stop-opacity="0.34"/>
      <stop offset="55%" stop-color="#FFC800" stop-opacity="0.10"/>
      <stop offset="100%" stop-color="#FFC800" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="glassBackFill" x1="88" y1="108" x2="360" y2="348" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#FFFFFF" stop-opacity="0.18"/>
      <stop offset="45%" stop-color="#FFC800" stop-opacity="0.08"/>
      <stop offset="100%" stop-color="#141418" stop-opacity="0.55"/>
    </linearGradient>
    <linearGradient id="glassFrontFill" x1="168" y1="168" x2="424" y2="404" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#FFE066" stop-opacity="0.26"/>
      <stop offset="42%" stop-color="#FFC800" stop-opacity="0.14"/>
      <stop offset="100%" stop-color="#101014" stop-opacity="0.68"/>
    </linearGradient>
    <linearGradient id="goldStroke" x1="96" y1="100" x2="420" y2="412" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#FFF0A6" stop-opacity="0.95"/>
      <stop offset="48%" stop-color="#FFC800" stop-opacity="0.88"/>
      <stop offset="100%" stop-color="#FFB300" stop-opacity="0.45"/>
    </linearGradient>
    <linearGradient id="goldAccent" x1="210" y1="205" x2="372" y2="365" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#FFE47A"/>
      <stop offset="100%" stop-color="#FFC800"/>
    </linearGradient>
  </defs>

  <!-- Obsidyen cam taban -->
  <rect x="20" y="20" width="472" height="472" rx="112" fill="url(#obsidianBg)"/>
  <rect x="20" y="20" width="472" height="472" rx="112" fill="url(#amberAura)"/>
  <rect x="22" y="22" width="468" height="468" rx="110" stroke="url(#goldStroke)" stroke-width="4" stroke-opacity="0.55"/>
  <!-- Ust ic isik yayi -->
  <path d="M128 32 H384 C432 32 472 64 478 106 C452 72 418 54 368 54 H144 C94 54 60 72 34 106 C40 64 80 32 128 32 Z" fill="#FFF3B8" fill-opacity="0.22"/>

  <!-- Katman 1: Arka uzak ekran cam cercevesi -->
  <rect x="88" y="108" width="272" height="212" rx="34" fill="url(#glassBackFill)" stroke="#FFC800" stroke-opacity="0.52" stroke-width="5"/>
  <path d="M118 118 H330" stroke="#FFF2B2" stroke-opacity="0.55" stroke-width="4" stroke-linecap="round"/>
  <circle cx="122" cy="144" r="6" fill="#FFC800" fill-opacity="0.72"/>
  <circle cx="144" cy="144" r="6" fill="#FFE066" fill-opacity="0.48"/>

  <!-- Katman 2: Onde yuzen ikinci sivi cam penceresi -->
  <rect x="152" y="178" width="272" height="220" rx="36" fill="#0B0B0E" fill-opacity="0.56"/>
  <rect x="152" y="178" width="272" height="220" rx="36" fill="url(#glassFrontFill)" stroke="url(#goldStroke)" stroke-width="6"/>
  <path d="M186 190 H390" stroke="#FFF6CC" stroke-opacity="0.78" stroke-width="4.5" stroke-linecap="round"/>

  <!-- Merkez baglanti ve kontrol simgesi (A + baglanti ok/isigi) -->
  <path d="M236 334 L288 232 L340 334" stroke="url(#goldAccent)" stroke-width="24" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M254 304 H322" stroke="#FFE98A" stroke-width="18" stroke-linecap="round"/>
  <circle cx="288" cy="232" r="14" fill="#FFF5C0"/>
</svg>
"""

ADAPTIVE_BG_XML = """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#08080A</color>
</resources>
"""

ADAPTIVE_FG_XML = """<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="512"
    android:viewportHeight="512">
    <path
        android:pathData="M256,80 A176,176 0 1,0 256,432 A176,176 0 1,0 256,80 Z"
        android:fillColor="#24FFC800"/>
    <!-- Katman 1: arka cam cercevesi -->
    <path
        android:pathData="M148,142 H316 A26,26 0 0,1 342,168 V288 A26,26 0 0,1 316,314 H148 A26,26 0 0,1 122,288 V168 A26,26 0 0,1 148,142 Z"
        android:fillColor="#26FFFFFF"
        android:strokeColor="#99FFC800"
        android:strokeWidth="6"/>
    <!-- Katman 2: on cam penceresi -->
    <path
        android:pathData="M196,192 H364 A28,28 0 0,1 392,220 V342 A28,28 0 0,1 364,370 H196 A28,28 0 0,1 168,342 V220 A28,28 0 0,1 196,192 Z"
        android:fillColor="#CC111115"
        android:strokeColor="#FFFFC800"
        android:strokeWidth="8"/>
    <path
        android:pathData="M202,204 H358"
        android:strokeColor="#CCFFF3B8"
        android:strokeWidth="5"
        android:strokeLineCap="round"/>
    <!-- A / baglanti vurgusu -->
    <path
        android:pathData="M236,328 L280,238 L324,328"
        android:strokeColor="#FFFFC800"
        android:strokeWidth="22"
        android:strokeLineCap="round"
        android:strokeLineJoin="round"/>
    <path
        android:pathData="M252,302 H308"
        android:strokeColor="#FFFFE066"
        android:strokeWidth="16"
        android:strokeLineCap="round"/>
    <path
        android:pathData="M280,226 A12,12 0 1,0 280,250 A12,12 0 1,0 280,226 Z"
        android:fillColor="#FFFFF5C0"/>
</vector>
"""

ADAPTIVE_ANYDPI_XML = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@drawable/ic_launcher_foreground"/>
</adaptive-icon>
"""

LAUNCH_BG_XML = """<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:drawable="@color/ic_launcher_background" />
    <item>
        <bitmap
            android:gravity="center"
            android:src="@mipmap/ic_launcher" />
    </item>
</layer-list>
"""

LAUNCH_BG_V21_XML = """<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:drawable="@color/ic_launcher_background" />
    <item>
        <bitmap
            android:gravity="center"
            android:src="@mipmap/ic_launcher" />
    </item>
</layer-list>
"""


def _render_master_icon(size: int = 1024) -> Image.Image:
    """Iki katmanli sari-siyah Glory Glass ikonu yuksek cozunurlukte cizer."""
    s = size
    scale = s / 512.0

    def sc(v: float) -> float:
        return v * scale

    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))

    # 1. Yuvarlatilmis obsidyen taban maskesi
    mask = Image.new("L", (s, s), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle(
        [sc(20), sc(20), sc(492), sc(492)],
        radius=sc(112),
        fill=255,
    )

    bg = Image.new("RGBA", (s, s), (8, 8, 10, 255))
    # Dikey obsidyen gradyani
    bg_draw = ImageDraw.Draw(bg)
    for y in range(s):
        t = y / max(1, s - 1)
        r = int(23 * (1 - t) + 7 * t)
        g = int(23 * (1 - t) + 7 * t)
        b = int(28 * (1 - t) + 9 * t)
        bg_draw.line([(0, y), (s, y)], fill=(r, g, b, 255))

    # Merkez altin-sari cam haloesi
    aura = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    ad = ImageDraw.Draw(aura)
    ad.ellipse([sc(76), sc(44), sc(436), sc(404)], fill=(255, 200, 0, 88))
    aura = aura.filter(ImageFilter.GaussianBlur(radius=sc(52)))
    bg = Image.alpha_composite(bg, aura)

    # Dis parlak sari cam kenari + ust ic isik seridi
    rim = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rim)
    rd.rounded_rectangle(
        [sc(22), sc(22), sc(490), sc(490)],
        radius=sc(110),
        outline=(255, 200, 0, 145),
        width=max(2, round(sc(5))),
    )
    rd.arc(
        [sc(36), sc(28), sc(476), sc(190)],
        start=200,
        end=340,
        fill=(255, 243, 184, 95),
        width=max(2, round(sc(6))),
    )
    bg = Image.alpha_composite(bg, rim)

    # Taban maskesini uygula
    bg.putalpha(ImageChops.multiply(bg.getchannel("A"), mask))
    img = Image.alpha_composite(img, bg)

    # 2. Katman 1: Arka buzlu cam karti
    back_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    bd = ImageDraw.Draw(back_layer)
    bd.rounded_rectangle(
        [sc(88), sc(108), sc(360), sc(320)],
        radius=sc(34),
        fill=(255, 255, 255, 34),
        outline=(255, 200, 0, 145),
        width=max(2, round(sc(5))),
    )
    bd.line(
        [(sc(118), sc(118)), (sc(330), sc(118))],
        fill=(255, 242, 178, 150),
        width=max(2, round(sc(4))),
    )
    bd.ellipse([sc(116), sc(138), sc(128), sc(150)], fill=(255, 200, 0, 195))
    bd.ellipse([sc(138), sc(138), sc(150), sc(150)], fill=(255, 224, 102, 130))
    img = Image.alpha_composite(img, back_layer)

    # 3. Katman 2: Onde yuzen ikinci Liquid Glass penceresi + golge
    shadow = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle(
        [sc(148), sc(184), sc(428), sc(408)],
        radius=sc(36),
        fill=(0, 0, 0, 165),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=sc(16)))
    img = Image.alpha_composite(img, shadow)

    front = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    fd = ImageDraw.Draw(front)
    fd.rounded_rectangle(
        [sc(152), sc(178), sc(424), sc(398)],
        radius=sc(36),
        fill=(18, 18, 22, 205),
        outline=(255, 200, 0, 235),
        width=max(2, round(sc(6))),
    )
    # Ic isik gradyani efekti (ust yari hafif altin parilti)
    sheen = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    shd = ImageDraw.Draw(sheen)
    shd.rounded_rectangle(
        [sc(158), sc(184), sc(418), sc(292)],
        radius=sc(30),
        fill=(255, 224, 102, 42),
    )
    sheen = sheen.filter(ImageFilter.GaussianBlur(radius=sc(8)))
    front = Image.alpha_composite(front, sheen)

    fd = ImageDraw.Draw(front)
    fd.line(
        [(sc(186), sc(190)), (sc(390), sc(190))],
        fill=(255, 246, 204, 210),
        width=max(2, round(sc(4.5))),
    )

    # Merkez parlak sari A/baglanti amblemi
    glow_glyph = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow_glyph)
    gd.line(
        [(sc(236), sc(334)), (sc(288), sc(232)), (sc(340), sc(334))],
        fill=(255, 200, 0, 130),
        width=max(4, round(sc(34))),
        joint="curve",
    )
    glow_glyph = glow_glyph.filter(ImageFilter.GaussianBlur(radius=sc(10)))
    front = Image.alpha_composite(front, glow_glyph)

    fd = ImageDraw.Draw(front)
    fd.line(
        [(sc(236), sc(334)), (sc(288), sc(232)), (sc(340), sc(334))],
        fill=(255, 200, 0, 255),
        width=max(3, round(sc(24))),
        joint="curve",
    )
    # Yuvarlatilmis uclar
    for px, py in [(236, 334), (288, 232), (340, 334)]:
        r = sc(12)
        fd.ellipse([sc(px) - r, sc(py) - r, sc(px) + r, sc(py) + r], fill=(255, 208, 26, 255))
    fd.line(
        [(sc(254), sc(304)), (sc(322), sc(304))],
        fill=(255, 233, 138, 255),
        width=max(2, round(sc(18))),
    )
    for px, py in [(254, 304), (322, 304)]:
        r = sc(9)
        fd.ellipse([sc(px) - r, sc(py) - r, sc(px) + r, sc(py) + r], fill=(255, 233, 138, 255))
    r_top = sc(14)
    fd.ellipse(
        [sc(288) - r_top, sc(232) - r_top, sc(288) + r_top, sc(232) + r_top],
        fill=(255, 245, 192, 255),
    )

    img = Image.alpha_composite(img, front)
    return img


def _write_ico(master: Image.Image, target: Path) -> None:
    """PNG-encoded ICO (16..256px) olusturur; tum Windows surumleri destekler."""
    sizes = [16, 24, 32, 48, 64, 128, 256]
    frames: list[tuple[int, bytes]] = []
    import io

    for sz in sizes:
        resized = master.resize((sz, sz), Image.Resampling.LANCZOS)
        buf = io.BytesIO()
        resized.save(buf, format="PNG")
        frames.append((sz, buf.getvalue()))

    header = struct.pack("<HHH", 0, 1, len(frames))
    offset = 6 + 16 * len(frames)
    entries = bytearray()
    payload = bytearray()
    for sz, png_bytes in frames:
        w = 0 if sz >= 256 else sz
        h = 0 if sz >= 256 else sz
        entries += struct.pack(
            "<BBBBHHII",
            w,
            h,
            0,
            0,
            1,
            32,
            len(png_bytes),
            offset,
        )
        offset += len(png_bytes)
        payload += png_bytes

    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(header + entries + payload)


def main() -> None:
    assets_dir = APP / "assets"
    assets_dir.mkdir(parents=True, exist_ok=True)
    (assets_dir / "logo.svg").write_text(SVG_CONTENT, encoding="utf-8")

    master = _render_master_icon(1024)

    res = APP / "android" / "app" / "src" / "main" / "res"
    android_sizes = {
        "mipmap-mdpi": 48,
        "mipmap-hdpi": 72,
        "mipmap-xhdpi": 96,
        "mipmap-xxhdpi": 144,
        "mipmap-xxxhdpi": 192,
    }
    for folder, px in android_sizes.items():
        out = res / folder / "ic_launcher.png"
        out.parent.mkdir(parents=True, exist_ok=True)
        master.resize((px, px), Image.Resampling.LANCZOS).save(out, format="PNG")

    (res / "values" / "ic_launcher_background.xml").write_text(
        ADAPTIVE_BG_XML, encoding="utf-8"
    )
    (res / "drawable" / "ic_launcher_foreground.xml").write_text(
        ADAPTIVE_FG_XML, encoding="utf-8"
    )
    anydpi = res / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(ADAPTIVE_ANYDPI_XML, encoding="utf-8")
    (res / "drawable" / "launch_background.xml").write_text(
        LAUNCH_BG_XML, encoding="utf-8"
    )
    (res / "drawable-v21" / "launch_background.xml").write_text(
        LAUNCH_BG_V21_XML, encoding="utf-8"
    )

    ico_path = APP / "windows" / "runner" / "resources" / "app_icon.ico"
    _write_ico(master, ico_path)
    print(f"OK: SVG, {len(android_sizes)} Android PNG, adaptive XML ve ICO uretildi.")


if __name__ == "__main__":
    main()
