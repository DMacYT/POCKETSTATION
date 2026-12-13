from PIL import Image, ImageDraw, ImageFilter
import math, os

SIZE = 1024
img = Image.new("RGB", (SIZE, SIZE))
px = img.load()
for y in range(SIZE):
    for x in range(SIZE):
        glow = max(0.0, 1.0 - math.sqrt((x-730)**2 + (y-250)**2)/900)
        vignette = 1.0 - 0.20 * (math.sqrt((x-512)**2 + (y-512)**2)/724)
        px[x, y] = (
            int((9 + 18*glow) * vignette),
            int((11 + 13*glow) * vignette),
            int((17 + 16*glow) * vignette)
        )

draw = ImageDraw.Draw(img)
# A clean red pocket-console frame.
draw.rounded_rectangle((132, 170, 892, 854), radius=150, fill=(20, 23, 31), outline=(72, 78, 91), width=12)
draw.rounded_rectangle((174, 212, 850, 812), radius=112, fill=(12, 15, 22))
# Screen.
draw.rounded_rectangle((252, 270, 772, 548), radius=42, fill=(24, 31, 43), outline=(226, 44, 57), width=14)
# Pixel-style horizon / game scene.
draw.rectangle((310, 445, 714, 492), fill=(205, 36, 51))
draw.rectangle((360, 398, 420, 445), fill=(205, 36, 51))
draw.rectangle((464, 350, 524, 445), fill=(205, 36, 51))
draw.rectangle((568, 398, 628, 445), fill=(205, 36, 51))
# D-pad.
cx, cy = 365, 674
draw.rounded_rectangle((cx-34, cy-105, cx+34, cy+105), radius=18, fill=(228, 231, 238))
draw.rounded_rectangle((cx-105, cy-34, cx+105, cy+34), radius=18, fill=(228, 231, 238))
# Action buttons.
draw.ellipse((620, 615, 760, 755), fill=(222, 40, 56))
draw.ellipse((760, 690, 842, 772), fill=(230, 233, 240))
# Small speaker dots.
for i in range(5):
    draw.ellipse((470 + i*36, 692, 484 + i*36, 706), fill=(105, 112, 125))
# Soft red outer accent.
glow = Image.new("RGBA", (SIZE, SIZE), (0,0,0,0))
gd = ImageDraw.Draw(glow)
gd.rounded_rectangle((132,170,892,854), radius=150, outline=(235,40,58,95), width=24)
glow = glow.filter(ImageFilter.GaussianBlur(28))
img = Image.alpha_composite(img.convert("RGBA"), glow)
img = img.convert("RGB").resize((1024,1024), Image.Resampling.LANCZOS)
os.makedirs("POCKETSTATION/Assets.xcassets/AppIcon.appiconset", exist_ok=True)
img.save("POCKETSTATION/Assets.xcassets/AppIcon.appiconset/AppIcon.png", quality=95)
