#!/usr/bin/env python3
"""DiskKeeper 图标：macOS 圆角方块 + 深蓝渐变 + 彩色环形图（和 App 主视觉一致）+ 中间闪光。
生成 icon.svg，用 Quick Look 渲染 1024 PNG，再用 sips/iconutil 做 AppIcon.icns。
用法：python3 packaging/icon/make-icon.py"""
import math, pathlib, shutil, subprocess, tempfile

HERE = pathlib.Path(__file__).resolve().parent
CX, CY, R, W = 512, 500, 232, 84   # 圆心、半径、环宽（端头圆角各占 W/2）

def arc(a0, a1, color):
    """0 度在正上方，顺时针。"""
    def pt(a):
        t = math.radians(a - 90)
        return CX + R * math.cos(t), CY + R * math.sin(t)
    (x0, y0), (x1, y1) = pt(a0), pt(a1)
    large = 1 if (a1 - a0) > 180 else 0
    return (f'<path d="M{x0:.1f} {y0:.1f} A{R} {R} 0 {large} 1 {x1:.1f} {y1:.1f}" fill="none" '
            f'stroke="{color}" stroke-width="{W}" stroke-linecap="round"/>')

# 四段 = 四类占用；左上留空 = 释放出来的空间。段间隔 30°（端头圆角吃掉 ~21°）。
SEGMENTS = [(18, 110, "g1"), (140, 200, "g2"), (230, 262, "g3"), (292, 316, "g4")]

def sparkle(x, y, s, opacity=1.0):
    return (f'<path transform="translate({x} {y}) scale({s})" opacity="{opacity}" fill="#fff" '
            'd="M0 -100 C8 -30 30 -8 100 0 C30 8 8 30 0 100 C-8 30 -30 8 -100 0 C-30 -8 -8 -30 0 -100Z"/>')

def gradient(gid, a, b):
    return (f'<linearGradient id="{gid}" x1="0" y1="0" x2="1" y2="1">'
            f'<stop offset="0" stop-color="{a}"/><stop offset="1" stop-color="{b}"/></linearGradient>')

SVG = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
<defs>
 <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#3b4bd8"/><stop offset=".55" stop-color="#25219e"/><stop offset="1" stop-color="#170f5c"/>
 </linearGradient>
 <radialGradient id="glow" cx=".5" cy=".42" r=".5">
  <stop offset="0" stop-color="#8fa2ff" stop-opacity=".55"/><stop offset="1" stop-color="#8fa2ff" stop-opacity="0"/>
 </radialGradient>
 <linearGradient id="sheen" x1="0" y1="0" x2="0" y2="1">
  <stop offset="0" stop-color="#fff" stop-opacity=".28"/><stop offset=".5" stop-color="#fff" stop-opacity="0"/>
 </linearGradient>
 {gradient("g1", "#ff8a65", "#ff4d6d")}{gradient("g2", "#ffd166", "#ffab2e")}
 {gradient("g3", "#5ff2c9", "#1fc8a6")}{gradient("g4", "#c79bff", "#9a6bff")}
 <filter id="shadow" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="14" stdDeviation="18" flood-color="#000" flood-opacity=".35"/></filter>
 <filter id="soft" x="-30%" y="-30%" width="160%" height="160%"><feDropShadow dx="0" dy="8" stdDeviation="10" flood-color="#0a0640" flood-opacity=".55"/></filter>
 <clipPath id="sq"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>
</defs>
<g filter="url(#shadow)"><rect x="100" y="100" width="824" height="824" rx="185" fill="url(#bg)"/></g>
<g clip-path="url(#sq)">
 <rect x="100" y="100" width="824" height="824" fill="url(#glow)"/>
 <circle cx="{CX}" cy="{CY}" r="{R}" fill="none" stroke="#fff" stroke-opacity=".10" stroke-width="{W}"/>
 <g filter="url(#soft)">{"".join(arc(a0, a1, f"url(#{g})") for a0, a1, g in SEGMENTS)}</g>
 {sparkle(CX, CY, 1.0)}
 {sparkle(460, 268, .36, .95)}
 <rect x="100" y="100" width="824" height="412" fill="url(#sheen)"/>
</g>
<rect x="101.5" y="101.5" width="821" height="821" rx="184" fill="none" stroke="#fff" stroke-opacity=".18" stroke-width="3"/>
</svg>'''

def main():
    svg = HERE / "icon.svg"
    svg.write_text(SVG)
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["qlmanage", "-t", "-s", "1024", "-o", tmp, str(svg)], check=True, capture_output=True)
        png = HERE / "icon-1024.png"
        shutil.move(pathlib.Path(tmp) / "icon.svg.png", png)
        iconset = pathlib.Path(tmp) / "AppIcon.iconset"
        iconset.mkdir()
        for size in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                px = size * scale
                name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
                subprocess.run(["sips", "-z", str(px), str(px), str(png), "--out", str(iconset / name)],
                               check=True, capture_output=True)
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(HERE.parent / "AppIcon.icns")], check=True)
    print("wrote", png, "and packaging/AppIcon.icns")

if __name__ == "__main__":
    main()
