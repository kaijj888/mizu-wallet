#!/usr/bin/env python3
"""生成 README 展示图：hero / showcase / sponsor / suins / token-market。

用法:  python3 tool/gen_readme_images.py
依赖:  Pillow, qrcode  (pip install pillow qrcode)
字体:  默认用 /tmp/mizu_fonts 与系统字体；缺失时可在下面的 FONTS 里改路径。

注意：sponsor.png 里的地址与 README 的赞助地址逐字一致（66 字符，含 0x），
      二维码内容也是这个地址；生成脚本自带一致性校验。
"""
from __future__ import annotations

import os
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont
import qrcode

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs", "images")
PREVIEW = os.path.join(ROOT, "tool", "preview", "out")

SPONSOR_ADDRESS = "0x243b9802c44cd41024dfa3082e72681e9736d7b4338de9890d78d1aabdbae1a3"

# 颜色（与 App 深色主题同源）
BG_TOP = (7, 11, 20)
BG_BOTTOM = (12, 22, 42)
CARD = (14, 21, 38)
CARD_BORDER = (42, 56, 88)
ACCENT = (90, 160, 255)
GOLD = (247, 201, 98)
TEXT = (240, 245, 255)
TEXT_DIM = (154, 168, 194)

FONTS = {
    "zh_bold": ["/tmp/mizu_fonts/NotoSansSC-Bold.otf",
                "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"],
    "zh": ["/tmp/mizu_fonts/NotoSansSC-Regular.otf",
           "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"],
    "latin_black": ["/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/Roboto-Black.ttf",
                    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"],
    "latin_bold": ["/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf",
                   "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"],
    "latin": ["/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf",
              "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"],
    "mono_bold": ["/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf",
                  "/usr/share/fonts/truetype/noto/NotoSansMono-Bold.ttf"],
}


def font(kind: str, size: int) -> ImageFont.FreeTypeFont:
    for p in FONTS[kind]:
        if os.path.exists(p):
            return ImageFont.truetype(p, size)
    raise FileNotFoundError(f"字体缺失: {kind} -> {FONTS[kind]}")


def background(w: int, h: int, glow=None) -> Image.Image:
    """深色竖向渐变 + 可选蓝色光晕 (cx, cy, radius, color)。"""
    img = Image.new("RGB", (w, h), BG_TOP)
    grad = Image.new("L", (1, h))
    for y in range(h):
        grad.putpixel((0, y), int(255 * y / max(1, h - 1)))
    top = Image.new("RGB", (w, h), BG_TOP)
    bot = Image.new("RGB", (w, h), BG_BOTTOM)
    img = Image.composite(bot, top, grad.resize((w, h)))
    if glow:
        cx, cy, r, col = glow
        layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=col)
        layer = layer.filter(ImageFilter.GaussianBlur(r // 2))
        img = Image.alpha_composite(img.convert("RGBA"), layer).convert("RGB")
    return img


def rounded(im: Image.Image, radius: int) -> Image.Image:
    mask = Image.new("L", im.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, im.width, im.height), radius, fill=255)
    out = im.convert("RGBA")
    out.putalpha(mask)
    return out


def phone(source: Image.Image, height: int, radius: int = 20) -> Image.Image:
    w = round(source.width * height / source.height)
    im = source.convert("RGB").resize((w, height), Image.LANCZOS)
    im = rounded(im, radius)
    draw = ImageDraw.Draw(im)
    draw.rounded_rectangle((0, 0, w - 1, height - 1), radius, outline=(52, 68, 98, 255), width=2)
    return im


def chip(draw: ImageDraw.ImageDraw, x: int, y: int, label: str, f, fg, bg=None) -> int:
    pad_x, pad_y = 18, 9
    l, t, r, b = draw.textbbox((0, 0), label, font=f)
    tw, th = r - l, b - t
    w, h = tw + pad_x * 2, th + pad_y * 2
    draw.rounded_rectangle((x, y, x + w, y + h), h // 2,
                           fill=bg or (22, 34, 60), outline=(52, 74, 118), width=1)
    draw.text((x + pad_x, y + pad_y - t), label, font=f, fill=fg)
    return x + w


def shot(name: str) -> Image.Image:
    return Image.open(os.path.join(PREVIEW, name)).convert("RGB")


# ---------------------------------------------------------------- hero
def make_hero() -> None:
    W, H = 1400, 540
    img = background(W, H, glow=(1090, 80, 260, (48, 104, 235, 120)))
    draw = ImageDraw.Draw(img)

    # 左侧 logo
    logo = Image.open(os.path.join(ROOT, "assets", "brand", "logo.png")).convert("RGBA")
    logo = rounded(logo.resize((196, 196), Image.LANCZOS), 42)
    img.paste(logo, (64, 112), logo)

    # 标题区
    draw.text((300, 84), "Mizu", font=font("latin_black", 120), fill=TEXT)
    draw.text((306, 232), "Sui 自托管钱包", font=font("zh_bold", 38), fill=TEXT)
    x_en = 306 + int(draw.textlength("Sui 自托管钱包", font=font("zh_bold", 38))) + 14
    draw.text((x_en, 241), "· Self-custodial Sui Wallet", font=font("latin_bold", 25), fill=TEXT_DIM)

    draw.text((306, 300), "原生签名 · 区块浏览器 · Move 工坊 · Cetus 兑换 · SuiNS 域名",
              font=font("zh", 21), fill=TEXT_DIM)

    x = 306
    fchip = font("latin_bold", 17)
    for label in ("Android", "Flutter", "Sui", "MIT License"):
        x = chip(draw, x, 356, label, fchip, TEXT) + 12

    draw.text((306, 442), "Keys never leave your device  ·  私钥永不离开设备",
              font=font("zh", 19), fill=(120, 140, 174))

    # 右侧两台手机（真实截图）
    p1 = phone(shot("readme_explorer.png"), 416)
    p2 = phone(shot("readme_swap.png"), 416)
    px = 1400 - 40 - p2.width - 16 - p1.width
    img.paste(p1, (px, 62), p1)
    img.paste(p2, (px + p1.width + 16, 62), p2)

    img.save(os.path.join(OUT, "hero.png"), optimize=True)


# ---------------------------------------------------------------- showcase
def make_showcase() -> None:
    W, H = 1400, 890
    img = background(W, H, glow=(1150, 520, 380, (40, 86, 200, 70)))
    draw = ImageDraw.Draw(img)

    draw.text((64, 36), "界面预览", font=font("zh_bold", 36), fill=TEXT)
    wx = 64 + int(draw.textlength("界面预览", font=font("zh_bold", 36))) + 14
    draw.text((wx, 44), "· Screenshots", font=font("latin_bold", 28), fill=TEXT_DIM)
    draw.text((64, 90), "示例数据 · Demo data — 实际数值以链上为准 / On-chain values may differ",
              font=font("zh", 17), fill=(120, 140, 174))

    items = [
        ("readme_swap.png", "兑换 · Swap"),
        ("readme_explorer.png", "区块链浏览器 · Explorer"),
        ("readme_launchpad.png", "打狗平台 · Launchpad (WIP)"),
        ("readme_dapp.png", "DApp 浏览器 · DApp Browser"),
    ]
    h = 640
    ims = [phone(shot(f), h) for f, _ in items]
    gap = 24
    total = sum(i.width for i in ims) + gap * (len(ims) - 1)
    x = (W - total) // 2
    y = 138
    for im, (_, label) in zip(ims, items):
        img.paste(im, (x, y), im)
        size = 19
        while size > 13 and draw.textlength(label, font=font("zh_bold", size)) > im.width - 6:
            size -= 1
        draw.text((x, y + h + 16), label, font=font("zh_bold", size), fill=TEXT)
        x += im.width + gap

    img.save(os.path.join(OUT, "showcase.png"), optimize=True)


# ---------------------------------------------------------------- sponsor
def make_sponsor() -> None:
    W, H = 1400, 670
    img = background(W, H, glow=(1080, 150, 300, (210, 150, 40, 70)))
    draw = ImageDraw.Draw(img)

    draw.text((64, 44), "SUPPORT OPEN SOURCE", font=font("latin_bold", 18), fill=GOLD)
    draw.text((64, 78), "赞助 Mizu", font=font("zh_bold", 54), fill=TEXT)
    wx = 64 + int(draw.textlength("赞助 Mizu", font=font("zh_bold", 54))) + 16
    draw.text((wx, 94), "· Sponsor", font=font("latin_bold", 40), fill=GOLD)

    # 地址卡片：两行等宽大字
    card = (56, 176, 1044, 430)
    draw.rounded_rectangle(card, 24, fill=CARD, outline=CARD_BORDER, width=2)
    inner_x = card[0] + 34
    max_w = (card[2] - card[0]) - 68
    half = len(SPONSOR_ADDRESS) // 2  # 33 / 33
    line1, line2 = SPONSOR_ADDRESS[:half], SPONSOR_ADDRESS[half:]
    assert line1 + line2 == SPONSOR_ADDRESS

    size = 48
    while size > 30 and draw.textlength(line1, font=font("mono_bold", size)) > max_w:
        size -= 2
    f_addr = font("mono_bold", size)
    draw.text((inner_x, 205), line1, font=f_addr, fill=(255, 255, 255))
    draw.text((inner_x, 205 + size + 20), line2, font=f_addr, fill=(255, 255, 255))
    draw.text((inner_x, 366), "网络：Sui Mainnet  ·  仅 SUI / SUI only",
              font=font("zh_bold", 25), fill=GOLD)

    # 二维码
    qr = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_M, border=2, box_size=10)
    qr.add_data(SPONSOR_ADDRESS)
    qr.make(fit=True)
    qimg = qr.make_image(fill_color="black", back_color="white").convert("RGB")
    qsize = 232
    qimg = qimg.resize((qsize, qsize), Image.NEAREST)
    qimg = rounded(qimg, 18)
    qx, qy = 1104, 184
    img.paste(qimg, (qx, qy), qimg)
    draw.text((qx + qsize // 2, qy + qsize + 14), "扫码赞助 · Scan to sponsor",
              font=font("zh", 17), fill=TEXT_DIM, anchor="ma")

    draw.text((64, 500), "转账前请再次核对地址，链上转账不可撤销。",
              font=font("zh_bold", 26), fill=TEXT)
    draw.text((64, 546), "Always verify the address before sending. On-chain transfers are irreversible.",
              font=font("latin", 21), fill=TEXT_DIM)
    draw.text((64, 608), "仅接收 Sui 主网 SUI · SUI on Sui Mainnet only",
              font=font("zh", 18), fill=(120, 140, 174))

    path = os.path.join(OUT, "sponsor.png")
    img.save(path, optimize=True)

    # 二维码自检：解出来必须等于赞助地址
    try:
        import cv2
        import numpy as np
        data = cv2.QRCodeDetector().detectAndDecode(np.array(img.convert("RGB"))[:, :, ::-1])[0]
        assert data == SPONSOR_ADDRESS, f"二维码内容不符: {data!r}"
        print("QR 校验通过:", data)
    except ImportError:
        print("提示: 未安装 cv2，跳过二维码解码校验")


# ---------------------------------------------------------------- 其他配图
def make_extras() -> None:
    # SuiNS 域名详情：取 domains.png 右半屏（域名详情页）
    dom = shot("domains.png")
    w, h = dom.size
    right = dom.crop((w // 2, 0, w, h))
    target_h = 1260
    right = right.resize((round(right.width * target_h / right.height), target_h), Image.LANCZOS)
    right.save(os.path.join(OUT, "suins.png"), optimize=True)

    # 代币详情 · 市场深度卡片（原图）
    Image.open(os.path.join(PREVIEW, "market_pools.png")).convert("RGB").save(
        os.path.join(OUT, "token-market.png"), optimize=True)


def main() -> None:
    os.makedirs(OUT, exist_ok=True)
    make_hero()
    make_showcase()
    make_sponsor()
    make_extras()
    for f in ("hero.png", "showcase.png", "sponsor.png", "suins.png", "token-market.png"):
        p = os.path.join(OUT, f)
        print(f"{f}: {os.path.getsize(p) // 1024} KB")


if __name__ == "__main__":
    sys.exit(main())
