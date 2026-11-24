#!/usr/bin/env python3
"""Draws the Receiving frames for the router window (plan 1702) as 840x560 SVGs.

Each frame embeds the real golden ui/spec/router-render/golden/router-4s-pairings.png
(the pairings page as built, 840x560), so the title bar, footer, fonts and every
existing control are the program's own pixels. Only the proposed additions are drawn
over it, in the window's own palette (read off the golden: background 245, button
grey 200, accent 102,191,255). The held-forks pages clear the body and draw it, with
the wording of the main app's Held forks panel (app_held_forks.cr:39-48,
golden held-forks-list.png and held-forks-forget-confirm.png).
Usage: gen_receiving.py REPO_ROOT OUTDIR
"""
import base64, os, sys
from xml.sax.saxutils import escape

W, H = 840, 560
BG, TEXT, MUTED = "#f5f5f5", "#444", "#888"
LINE, BTN, BTNL = "#6a6a6a", "#c8c8c8", "#8a8a8a"
ACC, RED, AMBER = "#66bfff", "#d6455d", "#d08a1e"
FONT = "DejaVu Sans, Verdana, sans-serif"


class F:
    def __init__(self, golden, title):
        self.title = title
        with open(golden, "rb") as fh:
            self.b64 = base64.b64encode(fh.read()).decode()
        self.o = []

    def r(self, x, y, w, h, fill="none", stroke=None, sw=1):
        s = f' stroke="{stroke}" stroke-width="{sw}"' if stroke else ""
        self.o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{fill}"{s}/>')

    def t(self, x, y, s, size=13, fill=TEXT, bold=False, anchor="start"):
        b = ' font-weight="bold"' if bold else ""
        self.o.append(f'<text x="{x}" y="{y}" font-family="{FONT}" font-size="{size}" fill="{fill}"{b} text-anchor="{anchor}">{escape(s)}</text>')

    def btn(self, x, y, w, h, label, primary=False):
        self.r(x, y, w, h, ACC if primary else BTN, BTNL, 2)
        self.t(x + w / 2, y + h / 2 + 5, label, 14, TEXT, anchor="middle")

    def tick(self, x, y, on):
        self.r(x, y, 20, 20, "#fff", LINE, 1)
        if on:
            self.o.append(f'<path d="M{x+4} {y+10} L{x+9} {y+15} L{x+16} {y+5}" fill="none" stroke="{TEXT}" stroke-width="2"/>')

    def mark(self, x, y, n):
        self.o.append(f'<circle cx="{x}" cy="{y}" r="10" fill="#d33"/>')
        self.t(x, y + 5, str(n), 12, "#fff", True, "middle")

    def clear_body(self):
        self.r(0, 29, W, 507, BG)

    def dim(self):
        self.o.append(f'<rect x="0" y="29" width="{W}" height="507" fill="#000" fill-opacity="0.35"/>')

    def save(self, d, name):
        body = "\n".join(self.o)
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
               f'width="{W}" height="{H}" viewBox="0 0 {W} {H}"><title>{escape(self.title)}</title>\n'
               f'<image x="0" y="0" width="{W}" height="{H}" xlink:href="data:image/png;base64,{self.b64}"/>\n{body}\n</svg>\n')
        with open(os.path.join(d, name), "w") as fh:
            fh.write(svg)


RX = 410  # the Receiving block, right of the code box (the golden's empty area, x 400..815, y 120..205)


def receiving(f, on, waiting=0, forks=0):
    f.t(RX, 130, "Receiving", 13, TEXT, True)
    f.tick(RX, 138, on)
    f.t(RX + 30, 153, "Let other devices send changes back", 13, TEXT)
    if on:
        f.t(RX, 178, "other devices can send changes back into this notebook", 12, RED)
    else:
        f.t(RX, 178, "Off: a phone can fetch Recipes but not send to it.", 12, MUTED)
    if waiting:
        f.t(RX, 197, f"{waiting} changes wait in Recipes: open it in burl to decide.", 12, AMBER)
    elif on:
        f.t(RX, 197, "Changes that cannot merge wait in Recipes for burl.", 12, MUTED)
    f.btn(546, 59, 130, 28, f"Held forks ({forks})..." if forks else "Held forks...")


def note(f, x, y, lines, muted=False):
    for i, s in enumerate(lines):
        f.t(x, y + i * 16, s, 12, MUTED if muted else TEXT)


def frame_off(g, d):
    f = F(g, "Router window, one notebook's pairings with Receiving off (the default)")
    receiving(f, False)
    f.mark(RX - 15, 124, 1); f.mark(540, 73, 2)
    f.save(d, "router-9a-receiving-off.svg")


def frame_on(g, d):
    f = F(g, "Router window, one notebook's pairings with Receiving on")
    receiving(f, True)
    f.mark(RX - 15, 144, 1); f.mark(RX - 15, 172, 2); f.mark(RX - 15, 191, 3)
    f.save(d, "router-9b-receiving-on.svg")


def frame_waiting(g, d):
    f = F(g, "Router window, Receiving on with changes waiting in the notebook and 2 forks held")
    receiving(f, True, waiting=2, forks=2)
    f.mark(RX - 15, 191, 1); f.mark(540, 73, 2)
    f.save(d, "router-9c-receiving-waiting.svg")


def held_page(f, cards, confirm=None):
    f.clear_body()
    f.t(24, 49, "< Recipes", 12, MUTED)
    f.t(24, 85, "Forks held for Recipes", 20, TEXT, True)
    f.t(24, 113, "Forks served to a phone, newest first. Each keeps its notes from", 13, MUTED)
    f.t(24, 131, "being freed here until it is forgotten. A phone's next Sync retires the", 13, MUTED)
    f.t(24, 149, "fork it holds; one a phone lost stays until you forget it.", 13, MUTED)
    y = 166
    if not cards:
        f.t(24, y + 24, "No forks are held for a phone.", 14, TEXT, True)
        f.t(24, y + 46, "A phone's pull makes one; its next Sync retires it.", 13, MUTED)
    for title, served, holds, newest in cards:
        f.r(24, y, 792, 76, "#fff", LINE, 1)
        f.t(38, y + 26, title, 16, TEXT)
        f.t(38, y + 46, served, 12, MUTED)
        f.t(38, y + 64, holds, 12, AMBER if newest else MUTED)
        f.btn(704, y + 20, 100, 30, "Forget")
        y += 88
    f.btn(704, 486, 112, 32, "Close")


CARDS = [("Welcome", "served 2026-11-19 21:12 · never drained", "holds 293 B · the newest: a phone likely holds it", True),
         ("Second root note", "served 2026-11-18 21:12 · drained 2026-11-18 21:40", "holds 517 B", False)]


def frame_forks(g, d):
    f = F(g, "Router window, the forks held for phones by one notebook")
    held_page(f, CARDS)
    f.mark(14, 85, 1); f.mark(826, 186, 2)
    f.save(d, "router-9d-held-forks.svg")


def frame_forget(g, d):
    f = F(g, "Router window, forgetting one held fork")
    held_page(f, CARDS)
    f.dim()
    f.r(130, 190, 580, 190, BG, LINE, 2)
    f.t(150, 222, "Forget the fork of “Welcome”?", 15, TEXT, True)
    f.t(150, 252, "It frees 293 B here. If a phone still holds this copy, its next Sync", 13)
    f.t(150, 270, "still sends its answers home and pulls a new fork. Forgetting cannot", 13)
    f.t(150, 288, "be undone.", 13)
    f.btn(440, 330, 120, 32, "Cancel"); f.btn(572, 330, 120, 32, "Forget", True)
    f.save(d, "router-9e-held-forks-forget.svg")


def frame_empty(g, d):
    f = F(g, "Router window, no forks held")
    held_page(f, [])
    f.save(d, "router-9f-held-forks-empty.svg")


if __name__ == "__main__":
    root, out = sys.argv[1], sys.argv[2]
    g = os.path.join(root, "ui/spec/router-render/golden/router-4s-pairings.png")
    os.makedirs(out, exist_ok=True)
    for fn in (frame_off, frame_on, frame_waiting, frame_forks, frame_forget, frame_empty):
        fn(g, out)
