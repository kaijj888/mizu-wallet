"""Mizu 品牌 v8 —— 简约扁平水滴（Mizu Droplet）。

v7 的问题
---------
v7 是「渐变方底 + 渐变身体 + 白色肚皮 + 睫毛 + 腮红 + 双高光眼睛」，
用户评价「很丑」。核心问题不是某个细节，而是**整体调性错了**：

  1. **信息量过载**。渐变、高光、睫毛、腮红、肚皮、眼神光 —— 六层修饰
     挤在一个图标里。缩到手机桌面尺寸后，只剩一团蓝糊。
     参照对象 MT管理器 / KMKI / WorkBuddy 都是**两三个色块就说完**的形状。
  2. **主体不成立**。「深蓝身体 + 白肚皮」的双色身体，在 48px 下
     白肚皮变成一条糊掉的横带，看不出是角色，更像水母。
  3. **细节在骗自己**。睫毛、高光点这些细节只有放大到 512px 才能看见，
     而用户永远看到的是 48px。

v8 的公式
---------
回到「一个形状 + 一个表情」的极简：

  1. **圆角方底**：Sui 蓝纯色 + 极轻微的斜向渐变（保留品牌识别，但弱化）；
  2. **主体**：一个**单色水滴**，上尖下圆，纯白；
     轮廓比 v7 更胖更短（v7 太瘦长，看起来像「液滴」而不是「角色」）；
  3. **表情**：两个深蓝圆点眼 + 一条微笑弧线，**只有这三个元素**；
     不画睫毛、不画瞳孔高光、不画腮红；
  4. **留白**：水滴占方底约 62%，四周留出干净的呼吸空间；
  5. **零渐变主体**：主体是纯色块，靠「形状 + 表情」识别，
     不靠颜色变化 —— 这是 MT管理器那种 logo 看着舒服的根本原因。

为什么这样用户会喜欢
--------------------
「简约卡通」讨喜的关键是**一眼能认出来**。v7 需要 3 秒才能看出是只水滴，
v8 需要 0.3 秒：一个圆头圆脑的白色小水滴在笑。
MT管理器的绿色方块、KMKI 的几何色块、WorkBuddy 的圆润图标，
共同点都是「形状本身够有辨识度，不需要靠细节撑」。

跑法：python3 tool/gen_brand.py
输出：assets/brand/logo.png（512 透明底，App 内用）
      assets/brand/logo_foreground.png（自适应图标前景）
      assets/brand/logo_full.png（1024）
      assets/app_icon.png（1024 桌面图标）
      assets/app_icon_foreground.png
      android/.../mipmap-*/ic_launcher.png
"""

import math
import os

from PIL import Image, ImageDraw

SS = 4          # 超采样倍数
BASE = 1024     # 基础分辨率

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)

# ---------------------------------------------------------------- 品牌色 ----
# 方底：Sui 蓝。渐变弱化到「几乎看不出」，只为避免死板的纯色。
GRAD_TOP = (74, 158, 255)      # #4A9EFF
GRAD_BOTTOM = (28, 92, 214)    # #1C5CD6

# 自适应图标前景用纯色（透明底，自适应图标会自己加背景）
BODY_BLUE = (36, 106, 232)     # #246AE8

WHITE = (255, 255, 255)
INK = (14, 40, 92)             # 深蓝黑：眼睛与嘴


def mix(c1, c2, t):
    return tuple(int(round(c1[i] + (c2[i] - c1[i]) * t)) for i in range(3))


def squircle_points(size, exponent=5.0, steps=512):
    """超椭圆（iOS 风格连续圆角）圆角方轮廓 —— 保留 v7 的品牌识别度。"""
    a = size / 2
    pts = []
    for i in range(steps):
        t = 2.0 * math.pi * (i / steps)
        ct, st = math.cos(t), math.sin(t)
        x = a * math.copysign(abs(ct) ** (2.0 / exponent), ct)
        y = a * math.copysign(abs(st) ** (2.0 / exponent), st)
        pts.append((x + a, y + a))
    return pts


def drop_outline(cx, cy, w, h):
    """水滴轮廓：**明显的尖顶** + 饱满下腹。

    v7 的轮廓太瘦长（高宽比接近 1.3），缩到 48px 看起来像液滴/滤芯，
    不像角色。v8 第一版又矫枉过正变成纯蛋形，丢了「水」的身份。
    这里取中间值：总高宽比 ~1.15，但**顶部保留一个清晰的尖**，
    尖顶收得干脆，下腹饱满 —— 一眼是「水滴」，不是「鸡蛋」。
    """
    top = (cx, cy - h * 0.500)
    bc_y = cy + h * 0.150          # 底部圆弧的圆心 y
    r = w * 0.480                  # 半宽
    ry = h * 0.330                 # 底部半高

    def bez(p0, p1, p2, p3, steps=64):
        out = []
        for i in range(steps + 1):
            t = i / steps
            u = 1 - t
            x = u ** 3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t ** 3 * p3[0]
            y = u ** 3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t ** 3 * p3[1]
            out.append((x, y))
        return out

    # 左侧：尖顶 → 肩部。控制点往内收，让尖顶收得干脆。
    left = bez(
        top,
        (cx - w * 0.180, cy - h * 0.415),
        (cx - r * 0.975, cy - h * 0.145),
        (cx - r, bc_y),
    )
    arc = []
    for i in range(73):
        t = math.pi - math.pi * (i / 72)
        arc.append((cx + r * math.cos(t), bc_y + ry * math.sin(t)))
    right = bez(
        (cx + r, bc_y),
        (cx + r * 0.975, cy - h * 0.145),
        (cx + w * 0.180, cy - h * 0.415),
        top,
    )
    return left + arc + right


def draw_drop(d, cx, cy, w, h, color):
    d.polygon(drop_outline(cx, cy, w, h), fill=color)


def draw_face(d, cx, cy, size, ink=INK):
    """两个圆点眼 + 一条微笑弧线。**只有这三个元素**。

    v7 的睫毛、瞳孔高光、腮红全部去掉 —— 那些是 512px 才看得见的细节，
    而用户永远看到的是 48px，48px 下它们只会变成噪点。
    """
    eye_r = size * 0.058
    eye_dx = size * 0.098
    eye_y = cy - size * 0.045

    for sx in (-1, 1):
        ex = cx + sx * eye_dx
        d.ellipse([ex - eye_r, eye_y - eye_r, ex + eye_r, eye_y + eye_r], fill=ink)

    # 微笑弧线：沿抛物线铺一串小圆点（比 draw.arc 更可控，缩放不糊）
    #
    # 方向（图像坐标系 y 向下增大）：
    #   嘴角 y 小（高）→ 中点 y 大（低）= ∪ 形 = 笑脸
    #   反过来（中间高）是 ∩ 形 = 哭脸
    # 这里 y = mouth_y + depth*(1-u)：u 在两端为 1（y 小，嘴角高），
    # 中点 u 为 0（y 大，最低），正好是 ∪ 形。
    mouth_y = cy + size * 0.062
    mouth_w = size * 0.092
    depth = size * 0.046
    for i in range(23):
        t = i / 22.0
        x = cx - mouth_w + 2 * mouth_w * t
        u = (2 * t - 1) ** 2
        y = mouth_y + depth * (1 - u)
        r = size * 0.0165
        d.ellipse([x - r, y - r, x + r, y + r], fill=ink)


def diagonal_gradient(size, c_top, c_bottom):
    img = Image.new("RGB", (size, size))
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = (x / max(1, size - 1) * 0.45 + y / max(1, size - 1) * 0.55)
            px[x, y] = mix(c_top, c_bottom, t)
    return img


def build_icon(size, body_scale=1.0):
    """圆角方底 + 白色水滴 + 表情。"""
    S = size * SS
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    bg = diagonal_gradient(S, GRAD_TOP, GRAD_BOTTOM).convert("RGBA")
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).polygon(squircle_points(S), fill=255)
    bg.putalpha(mask)
    img.alpha_composite(bg)

    d = ImageDraw.Draw(img)
    cx = S / 2
    cy = S * 0.515
    drop_w = S * 0.560 * body_scale
    drop_h = S * 0.760 * body_scale
    draw_drop(d, cx, cy, drop_w, drop_h, WHITE)
    draw_face(d, cx, cy, S * body_scale, ink=INK)

    return img.resize((size, size), Image.LANCZOS)


def build_foreground(size, body_scale=1.0, drop_color=WHITE):
    """自适应图标前景：透明底 + **白色**水滴。

    Android 自适应图标会把内容裁成圆形/方形，主体必须留足安全边距，
    所以这里主体比普通图标更小。

    ⚠️ v9 改动：之前前景画的是**蓝色**水滴，配深色背景层
    （#1B3355→#07090D），结果桌面上的 App 图标是「深底 + 深蓝主体」，
    看起来灰扑扑的，用户反馈「app 的 logo 灰灰的」。

    现在改成：**背景层 = 品牌蓝渐变**（和 logo.png 一样），
    前景层 = **白色水滴**。拼出来和 App 内的 logo.png 完全一致。
    """
    S = size * SS
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = S / 2
    cy = S * 0.515
    drop_w = S * 0.420 * body_scale
    drop_h = S * 0.570 * body_scale
    draw_drop(d, cx, cy, drop_w, drop_h, drop_color)
    draw_face(d, cx, cy, S * 0.75 * body_scale, ink=INK)
    return img.resize((size, size), Image.LANCZOS)


def build_adaptive_background(size):
    """自适应图标的背景层：品牌蓝斜向渐变（与 logo.png 一致）。"""
    S = size * SS
    img = diagonal_gradient(S, GRAD_TOP, GRAD_BOTTOM).convert("RGBA")
    return img.resize((size, size), Image.LANCZOS)


def save_all():
    os.makedirs("assets/brand", exist_ok=True)

    build_icon(512).save("assets/brand/logo.png")
    build_foreground(1024).save("assets/brand/logo_foreground.png")
    build_icon(1024).save("assets/brand/logo_full.png")
    build_icon(1024).save("assets/app_icon.png")
    build_foreground(1024, body_scale=0.94).save("assets/app_icon_foreground.png")

    densities = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}

    # 旧版（API < 26）直接用整张图：圆角方底 + 白水滴。
    for dens, px in densities.items():
        d = f"android/app/src/main/res/mipmap-{dens}"
        os.makedirs(d, exist_ok=True)
        build_icon(px).save(f"{d}/ic_launcher.png")

    # 自适应图标（API >= 26）：背景层 = 品牌蓝渐变，前景层 = 白色水滴。
    #
    # 两者拼出来的效果和 logo.png 一致 ——
    # 用户反馈「app 的 logo 灰灰的」就是因为之前前景是深蓝水滴配深黑背景。
    #
    # 尺寸必须严格按自适应图标规范：108dp 画布，
    # 只有中心 72dp（圆形遮罩保证可见 66dp）会被看到，
    # 所以主体要缩在中间，边缘留足安全边距。
    adaptive = {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}
    for dens, px in adaptive.items():
        dd = f"android/app/src/main/res/drawable-{dens}"
        os.makedirs(dd, exist_ok=True)
        build_foreground(px, body_scale=0.80).save(f"{dd}/ic_launcher_foreground.png")
        build_adaptive_background(px).save(f"{dd}/ic_launcher_bg.png")

    # 基础 drawable/ 兜底（无密度限定时用）。
    os.makedirs("android/app/src/main/res/drawable", exist_ok=True)
    build_foreground(108, body_scale=0.80).save(
        "android/app/src/main/res/drawable/ic_launcher_foreground.png"
    )
    build_adaptive_background(108).save(
        "android/app/src/main/res/drawable/ic_launcher_bg.png"
    )

    print("brand assets regenerated (v9 — 品牌蓝底 + 白水滴，桌面图标与 App 内一致)")


if __name__ == "__main__":
    save_all()
