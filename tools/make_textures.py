"""Draws Onyx's app icon and a small test pack (original art, 16x16).

The test pack is laid out like a Java resource pack and is only used by the Simulator
check in CI. It is never put in the app: players import their own Minecraft Java files.

Run: python3 tools/make_textures.py
"""
import random
from PIL import Image, ImageDraw

import os
OUT = "tools/testpack/assets/minecraft/textures/block"
os.makedirs(OUT, exist_ok=True)
# Java stores these in grey and the game tints them, so the test pack does too.
GREY = {"grass_block_top", "oak_leaves", "water_still"}
S = 16


def noisy(base, spread, seed, alpha=255):
    r = random.Random(seed)
    img = Image.new("RGBA", (S, S))
    for y in range(S):
        for x in range(S):
            k = r.uniform(-spread, spread)
            img.putpixel((x, y), tuple(max(0, min(255, int(c + k))) for c in base) + (alpha,))
    return img


def speckle(img, colors, count, seed, size=1):
    r = random.Random(seed)
    for _ in range(count):
        x, y = r.randrange(S), r.randrange(S)
        c = r.choice(colors)
        for dy in range(size):
            for dx in range(size):
                img.putpixel(((x + dx) % S, (y + dy) % S), c + (255,))
    return img


def save(name, img):
    if name in GREY:
        a = img.getchannel("A")
        g = img.convert("L").point(lambda v: min(255, int(v * 1.6))).convert("RGBA")
        g.putalpha(a)
        g.save(f"{OUT}/{name}.png")
    else:
        img.save(f"{OUT}/{name}.png")


grass_top = speckle(noisy((92, 168, 70), 14, 1), [(70, 140, 52), (120, 190, 90)], 30, 2)
save("grass_block_top", grass_top)
dirt = speckle(noisy((128, 90, 60), 12, 3), [(100, 70, 45), (150, 110, 78)], 26, 4)
save("dirt", dirt)

side = dirt.copy()
r = random.Random(5)
for x in range(S):
    depth = 3 + r.randrange(3)
    for y in range(depth):
        side.putpixel((x, y), grass_top.getpixel((x, y)))
save("grass_block_side", side)

snow = speckle(noisy((236, 242, 248), 6, 6), [(220, 228, 240)], 12, 7)
save("snow", snow)
snow_side = dirt.copy()
for x in range(S):
    for y in range(3 + r.randrange(2)):
        snow_side.putpixel((x, y), snow.getpixel((x, y)))
save("grass_block_snow", snow_side)

stone = noisy((122, 124, 128), 10, 8)
d = ImageDraw.Draw(stone)
rr = random.Random(9)
for _ in range(5):
    x, y = rr.randrange(S), rr.randrange(S)
    d.line([(x, y), (x + rr.randrange(2, 5), y + rr.randrange(-1, 2))], fill=(104, 106, 110, 255))
save("stone", stone)

save("sand", speckle(noisy((222, 206, 150), 9, 10), [(204, 186, 128), (236, 224, 172)], 24, 11))
save("gravel", speckle(noisy((130, 124, 120), 20, 12), [(96, 90, 88), (160, 154, 150), (110, 100, 92)], 40, 13, 2))

# Water: soft vertical ripples, translucent.
water = Image.new("RGBA", (S, S))
for y in range(S):
    for x in range(S):
        v = 8 * (((x + y * 2) // 3) % 2)
        water.putpixel((x, y), (40 + v, 96 + v, 200 + v // 2, 175))
save("water_still", water)

# Log bark: vertical stripes.
log = Image.new("RGBA", (S, S))
rb = random.Random(14)
for x in range(S):
    shade = rb.choice([0, -14, 8, -6])
    for y in range(S):
        k = rb.randrange(-6, 6)
        log.putpixel((x, y), (104 + shade + k, 76 + shade + k, 48 + shade // 2 + k, 255))
save("oak_log", log)

# Log end: rings.
top = Image.new("RGBA", (S, S))
for y in range(S):
    for x in range(S):
        dist = max(abs(x - 7.5), abs(y - 7.5))
        if dist > 6.5:
            c = log.getpixel((x, y))[:3]
        else:
            ring = int(dist) % 2
            c = (186, 148, 96) if ring == 0 else (160, 124, 78)
        top.putpixel((x, y), c + (255,))
save("oak_log_top", top)

# Leaves: clumpy with see-through holes.
leaves = Image.new("RGBA", (S, S), (0, 0, 0, 0))
rl = random.Random(15)
for y in range(S):
    for x in range(S):
        if rl.random() < 0.82:
            g = rl.randrange(110, 165)
            leaves.putpixel((x, y), (int(g * 0.38), g, int(g * 0.3), 255))
save("oak_leaves", leaves)

# Planks: four boards with seams.
planks = noisy((176, 136, 84), 8, 16)
dp = ImageDraw.Draw(planks)
for y in (3, 7, 11, 15):
    dp.line([(0, y), (15, y)], fill=(122, 90, 52, 255))
for i, y in enumerate((0, 4, 8, 12)):
    x = (5, 12, 2, 9)[i]
    dp.line([(x, y), (x, y + 2)], fill=(132, 98, 58, 255))
save("oak_planks", planks)

# Cobblestone: rounded lumps.
cobble = Image.new("RGBA", (S, S), (82, 82, 86, 255))
dc = ImageDraw.Draw(cobble)
rc = random.Random(17)
for cx, cy in [(3, 3), (10, 2), (14, 7), (6, 8), (2, 13), (10, 12), (15, 14)]:
    rad = rc.randrange(3, 5)
    g = rc.randrange(120, 150)
    dc.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=(g, g, g + 4, 255), outline=(70, 70, 74, 255))
save("cobblestone", cobble)

save("bedrock", speckle(noisy((60, 60, 62), 30, 18), [(20, 20, 22), (110, 110, 112)], 50, 19, 2))

# Glass: clear with a frame and a glint.
glass = Image.new("RGBA", (S, S), (0, 0, 0, 0))
dg = ImageDraw.Draw(glass)
dg.rectangle([0, 0, 15, 15], outline=(210, 236, 244, 255))
dg.line([(3, 9), (9, 3)], fill=(230, 248, 255, 200))
dg.line([(5, 11), (11, 5)], fill=(230, 248, 255, 140))
save("glass", glass)


def ore(name, color, seed):
    img = stone.copy()
    ro = random.Random(seed)
    for _ in range(6):
        x, y = ro.randrange(1, 14), ro.randrange(1, 14)
        for dx, dy in [(0, 0), (1, 0), (0, 1), (1, 1)]:
            if ro.random() < 0.85:
                img.putpixel((x + dx, y + dy), color + (255,))
    save(name, img)


ore("coal_ore", (34, 34, 36), 20)
ore("iron_ore", (214, 170, 132), 21)

sst = noisy((214, 196, 140), 6, 22)
save("sandstone_top", sst)
save("sandstone_bottom", noisy((200, 182, 128), 8, 23))
ss = noisy((214, 196, 140), 6, 24)
dss = ImageDraw.Draw(ss)
dss.line([(0, 3), (15, 3)], fill=(186, 166, 112, 255))
dss.line([(0, 12), (15, 12)], fill=(186, 166, 112, 255))
save("sandstone", ss)

bricks = Image.new("RGBA", (S, S), (170, 168, 160, 255))
db = ImageDraw.Draw(bricks)
rb2 = random.Random(25)
for row in range(4):
    y0 = row * 4
    off = 0 if row % 2 == 0 else 4
    for bx in range(-1, 3):
        x0 = bx * 8 + off
        c = (150 + rb2.randrange(-14, 14), 70 + rb2.randrange(-8, 8), 56, 255)
        db.rectangle([x0, y0, x0 + 6, y0 + 2], fill=c)
save("bricks", bricks)

# App icon: an isometric grass cube on a dark onyx background.
ICON = 1024
icon = Image.new("RGB", (ICON, ICON), (18, 18, 24))
di = ImageDraw.Draw(icon)
for i in range(ICON):
    shade = int(18 + 22 * i / ICON)
    di.line([(0, i), (ICON, i)], fill=(shade, shade, shade + 8))
cx, cy, s = 512, 520, 300


def face(tex, quad, dark):
    t = tex.convert("RGB").resize((256, 256), Image.NEAREST)
    t = Image.eval(t, lambda v: int(v * dark))
    # Map the square texture onto the quad with a perspective transform.
    w, h = icon.size
    coeffs = find_coeffs(quad, [(0, 0), (256, 0), (256, 256), (0, 256)])
    warped = t.transform((w, h), Image.PERSPECTIVE, coeffs, Image.NEAREST)
    mask = Image.new("L", (w, h), 0)
    ImageDraw.Draw(mask).polygon(quad, fill=255)
    icon.paste(warped, (0, 0), mask)


def find_coeffs(dst, src):
    import numpy as np
    m = []
    for (x, y), (u, v) in zip(dst, src):
        m.append([x, y, 1, 0, 0, 0, -u * x, -u * y])
        m.append([0, 0, 0, x, y, 1, -v * x, -v * y])
    a = np.array(m, dtype=float)
    b = np.array([c for p in src for c in p], dtype=float)
    return np.linalg.solve(a, b).tolist()


top_q = [(cx, cy - s), (cx + s, cy - s // 2), (cx, cy), (cx - s, cy - s // 2)]
left_q = [(cx - s, cy - s // 2), (cx, cy), (cx, cy + s), (cx - s, cy + s // 2)]
right_q = [(cx, cy), (cx + s, cy - s // 2), (cx + s, cy + s // 2), (cx, cy + s)]
face(grass_top, top_q, 1.0)
face(side, left_q, 0.78)
face(side, right_q, 0.6)
icon.save("App/Assets.xcassets/AppIcon.appiconset/icon-1024.png")
icon.resize((512, 512), Image.LANCZOS).save("/tmp/onyx-icon-preview.png")
print("textures + icon written")
