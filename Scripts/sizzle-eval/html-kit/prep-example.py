#!/usr/bin/env python3
"""EXAMPLE (Copilot Next reel): clean base plates for the 3D scenes: the screenshot with the parts that animate in painted out.
Coordinates are in the 2420x1512 display space used by reel.html (x 2714/2420 for the PNG)."""
from PIL import Image, ImageDraw
import os

HERE = os.path.dirname(os.path.abspath(__file__))
SHOTS = os.path.join(HERE, "..", "shots")
OUT = os.path.join(HERE, "img")
os.makedirs(OUT, exist_ok=True)
K = 2714 / 2420

def box(x0, y0, x1, y1): return [round(x0 * K), round(y0 * K), round(x1 * K), round(y1 * K)]

# @ picker: base without the picker panel and without the typed words
im = Image.open(os.path.join(SHOTS, "03-at-picker.png")).convert("RGB")
im.save(os.path.join(OUT, "at.png"))
base = im.copy(); d = ImageDraw.Draw(base)
d.rectangle(box(832, 708, 2128, 1440), fill=(36, 36, 36))
d.rectangle(box(866, 536, 1252, 594), fill=(41, 41, 41))
base.save(os.path.join(OUT, "at-base.png"))
# picker panel shell: the panel with its tabs and rows painted out (keeps edge, shadow and footer)
panel = im.copy(); d = ImageDraw.Draw(panel)
d.rectangle(box(856, 728, 2104, 808), fill=(36, 36, 36))
d.rectangle(box(851, 812, 2110, 1352), fill=(36, 36, 36))
panel.save(os.path.join(OUT, "at-panel.png"))
# the selected row without its name, so the name can leave the row instead of being copied
row = im.copy(); ImageDraw.Draw(row).rectangle(box(943, 840, 1315, 898), fill=(54, 54, 54))
row.save(os.path.join(OUT, "at-row1.png"))

# Office: base without the PowerPoint window
im = Image.open(os.path.join(SHOTS, "04-office-side-by-side.png")).convert("RGB")
im.save(os.path.join(OUT, "office.png"))
base = im.copy(); d = ImageDraw.Draw(base)
d.rectangle(box(784, 4, 2420, 1508), fill=(31, 31, 31))
d.rectangle(box(144, 939, 696, 1087), fill=(36, 36, 36))  # the deck card lifts off, leaving its spot empty
base.save(os.path.join(OUT, "office-base.png"))
# the window with its first slide painted out, so the slide can lift off it
win = im.copy(); d = ImageDraw.Draw(win)
d.rectangle(box(848, 278, 2350, 1135), fill=(20, 20, 20))
win.save(os.path.join(OUT, "office-win.png"))
print("ok")

# ---------------- the other seven scenes ----------------
def load(name): return Image.open(os.path.join(SHOTS, name)).convert("RGB")
def save(im, name): im.save(os.path.join(OUT, name + ".png"))
def paint(im, *boxes, fill=(36, 36, 36)):
    im = im.copy(); d = ImageDraw.Draw(im)
    for b in boxes: d.rectangle(box(*b), fill=fill)
    return im

# Home: the composer and the three task cards leave their places
im = load("01b-home.png"); save(im, "home")
save(paint(im, (834, 510, 2124, 706), (834, 884, 2124, 1234)), "home-base")

# What's new: the pane slides in; its first card lifts; the card's PR tags pop off the card
im = load("02-whats-new.png"); save(im, "wn")
save(paint(im, (1482, 6, 2420, 1508), fill=(32, 32, 32)), "wn-base")
save(paint(im, (1496, 460, 2398, 808)), "wn-pane")
save(paint(im, (1520, 744, 1842, 782), fill=(31, 31, 31)), "wn-tagless")

# Automations: suggested tiles flip in, the active row lifts and its switch is flipped off
im = load("05-automations.png"); save(im, "auto")
save(paint(im, (606, 860, 2352, 1480), (606, 478, 2344, 566)), "auto-base")
save(paint(im, (2178, 496, 2264, 546)), "auto-row")

# Copilot chat: the answer streams in line by line; the action buttons lift off the bar
im = load("06-copilot-chat.png"); save(im, "chat")
save(paint(im, (788, 384, 2112, 832), (794, 864, 1142, 934)), "chat-base")

# Take an answer anywhere: the menu and its Export submenu over the plain chat
im = load("07-answer-more.png"); save(im, "ans")
save(paint(im, (1280, 348, 1600, 670)), "ans-sub")

# Keyboard first: the dialog drops in; its keycaps are separate keys
im = load("08-shortcuts.png"); save(im, "sc")
save(paint(im, (708, 138, 1712, 1374), fill=(12, 12, 12)), "sc-base")
KEYS_X = [(1399, 1465), (1492, 1559), (1585, 1652)]
KEYS_Y = [(435, 486), (524, 575), (613, 664), (702, 753), (791, 842), (963, 1014), (1052, 1103), (1141, 1192), (1312, 1363)]
save(paint(im, *[(x0, y0, x1, y1) for y0, y1 in KEYS_Y for x0, x1 in KEYS_X]), "sc-dlg")

# Usage: the dialog rises; the used hours extrude into bars, leaving empty cells behind
im = load("09-usage.png"); save(im, "us")
save(paint(im, (628, 158, 1792, 1354), fill=(11, 11, 11)), "us-base")
dlg = im.copy()
empty = im.crop(box(789, 784, 824, 819))  # an unused cell
for r, c in [(0, 16), (1, 8), (2, 5), (2, 6), (2, 18), (5, 10)]:
    x, y = 789 + c * 39.125, 784 + r * 39.3
    dlg.paste(empty.resize((box(x, y, x + 35, y + 35)[2] - box(x, y, x + 35, y + 35)[0], box(x, y, x + 35, y + 35)[3] - box(x, y, x + 35, y + 35)[1])), box(x, y, x + 35, y + 35)[:2])
save(dlg, "us-dlg")
print("ok 2")
