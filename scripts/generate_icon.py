"""Draws the BackSwap icon: a person silhouette in front of a background split into 'old' (grey) and 'new' (colourful) halves."""
import os
from PIL import Image, ImageDraw, ImageFilter

OUT = os.path.join(os.path.dirname(__file__), "..", "BackSwap", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")
S = 2048
# new background: purple -> blue -> teal gradient
grad = Image.linear_gradient("L").resize((S, S))
top, bot = (120, 70, 255), (30, 200, 190)
img = Image.composite(Image.new("RGB", (S, S), bot), Image.new("RGB", (S, S), top), grad).convert("RGBA")
# glow
glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse([S * 0.2, S * 0.1, S * 0.95, S * 0.85], fill=(255, 190, 120, 120))
img = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(160)))
# old background: left half, dark grey, separated by a diagonal swipe
old = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(old)
d.polygon([(0, 0), (S * 0.42, 0), (S * 0.30, S), (0, S)], fill=(38, 42, 54, 255))
img = Image.alpha_composite(img, old)
# swipe line
line = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(line).line([(S * 0.42, 0), (S * 0.30, S)], fill=(255, 255, 255, 230), width=int(S * 0.018))
img = Image.alpha_composite(img, line)
# person silhouette (head + shoulders)
person = Image.new("RGBA", (S, S), (0, 0, 0, 0))
p = ImageDraw.Draw(person)
cx = S * 0.5
p.ellipse([cx - S * 0.13, S * 0.25, cx + S * 0.13, S * 0.51], fill=(255, 255, 255, 255))
p.rounded_rectangle([cx - S * 0.27, S * 0.56, cx + S * 0.27, S * 1.05], radius=int(S * 0.2), fill=(255, 255, 255, 255))
shadow = person.filter(ImageFilter.GaussianBlur(50))
sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
sh.paste(Image.new("RGBA", (S, S), (0, 0, 0, 150)), mask=shadow.split()[3])
img = Image.alpha_composite(img, sh)
img = Image.alpha_composite(img, person)
os.makedirs(os.path.dirname(OUT), exist_ok=True)
img.convert("RGB").resize((1024, 1024), Image.LANCZOS).save(OUT)
print("wrote", OUT)
