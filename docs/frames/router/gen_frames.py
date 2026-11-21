#!/usr/bin/env python3
"""Draws the router frames (plan 1629) as 1280x800 SVGs.

Geometry for frame 0 is read off ui/spec/render/golden/pair-host-paired.png
and pair-host-request.png (the Serve panel at x=420,y=90,w=440). The router
frames reuse its palette and row sizes; they are proposals, not goldens.
Usage: gen_frames.py OUTDIR
"""
import sys, os
from xml.sax.saxutils import escape

W, H = 1280, 800
BG, TEXT, MUTED = "#f4f4f4", "#222", "#888"
LINE, BTN, BTNL = "#8a8a8a", "#c8c8c8", "#6a6a6a"
OK, WARN, BAD = "#2e7d32", "#b26a00", "#b3261e"
WARNBG, WARNLN = "#fff3df", "#e0a030"
ACC = "#66bfff"


class F:
    def __init__(self, title):
        self.o = []
        self.title = title
        self.r(0, 0, W, H, BG)

    def r(self, x, y, w, h, fill="none", stroke=None, sw=1, rx=0):
        s = f' stroke="{stroke}" stroke-width="{sw}"' if stroke else ""
        self.o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}"{s}/>')

    def t(self, x, y, s, size=14, fill=TEXT, bold=False, anchor="start", mono=False):
        fam = "DejaVu Sans Mono, monospace" if mono else "DejaVu Sans, Verdana, sans-serif"
        b = ' font-weight="bold"' if bold else ""
        self.o.append(f'<text x="{x}" y="{y}" font-family="{fam}" font-size="{size}" fill="{fill}"{b} text-anchor="{anchor}">{escape(s)}</text>')

    def line(self, x1, y1, x2, y2, c=LINE):
        self.o.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{c}" stroke-width="1"/>')

    def btn(self, x, y, w, h, label, primary=False, dim=False):
        self.r(x, y, w, h, ACC if primary else BTN, BTNL, 2)
        self.t(x + w / 2, y + h / 2 + 5, label, 14, MUTED if dim else TEXT, anchor="middle")

    def field(self, x, y, w, h, text="", ph=""):
        self.r(x, y, w, h, "#fff", TEXT, 1)
        if text:
            self.t(x + 8, y + h / 2 + 5, text, 14, TEXT, mono=True)
        elif ph:
            self.t(x + 8, y + h / 2 + 5, ph, 14, MUTED)

    def pill(self, x, y, label, color):
        w = 8 * len(label) + 16
        self.r(x, y, w, 20, "#fff", color, 1, 3)
        self.t(x + 8, y + 15, label, 12, color)
        return w

    def mark(self, x, y, n):
        self.o.append(f'<circle cx="{x}" cy="{y}" r="11" fill="#d33" />')
        self.t(x, y + 5, str(n), 13, "#fff", True, "middle")

    def chrome(self, name, foot):
        # window title bar + footer, like the main app's menu and status rows
        self.r(0, 0, W, 30, "#e6e6e6")
        self.line(0, 30, W, 30)
        self.t(14, 20, name, 14, TEXT, True)
        self.r(0, H - 22, W, 22, "#ececec")
        self.line(0, H - 22, W, H - 22)
        self.t(10, H - 7, foot, 12, TEXT)

    def save(self, d, name):
        body = "\n".join(self.o)
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">'
               f'<title>{escape(self.title)}</title>\n{body}\n</svg>\n')
        with open(os.path.join(d, name), "w") as fh:
            fh.write(svg)


def notebook_row(f, x, y, w, name, path, addr, state, color, detail, pend=0, sel=False):
    h = 74
    f.r(x, y, w, h, "#fff", ACC if sel else LINE, 2 if sel else 1)
    f.t(x + 16, y + 26, name, 16, TEXT, True)
    f.t(x + 16, y + 48, path, 12, MUTED, mono=True)
    f.t(x + 16, y + 65, addr, 12, MUTED, mono=True)
    pw = f.pill(x + 330, y + 12, state, color)
    f.t(x + 330, y + 52, detail, 12, MUTED)
    if pend:
        f.pill(x + w - 270, y + 12, f"{pend} waiting to pair", WARN)
    return y + h + 8


def frame0(d):
    f = F("Today: the Serve panel in the main app")
    f.r(0, 0, 380, 780, "#f4f4f4"); f.t(12, 18, "> Welcome", 14, TEXT, True)
    f.r(4, 4, 372, 22, ACC); f.t(12, 20, "> Welcome", 14)
    f.t(28, 44, "Second root note", 14)
    f.line(380, 0, 380, 780)
    f.t(416, 20, "Start here.", 14, MUTED)
    f.r(420, 90, 440, 600, BG, LINE, 1)
    f.r(420, 90, 440, 24); f.t(430, 107, "Serve, pull or send", 14); f.line(420, 114, 860, 114)
    f.t(430, 138, "Starts a server other machines on this network can fetch a copy", 13, MUTED)
    f.t(430, 158, "of this database from. 1 shortcut stays on this machine.", 13, MUTED)
    f.r(430, 174, 22, 22, "#fff", LINE, 1); f.t(458, 190, "Allow connections from other devices on this network (LAN)", 13)
    f.r(430, 200, 22, 22, "#fff", LINE, 1); f.t(458, 215, "Let a device with the code send changes back", 13)
    f.line(430, 237, 850, 237)
    f.t(430, 258, "Address of the host", 13, MUTED); f.field(430, 264, 420, 24)
    f.t(430, 306, "Code it is showing", 13, MUTED); f.field(430, 312, 120, 24)
    f.t(430, 352, "Tab moves between them", 13, MUTED)
    f.t(430, 380, "Admitted without a code", 14, TEXT, True)
    f.r(430, 392, 420, 46, "#fff", LINE, 1); f.t(440, 409, "pauls-mbp", 13); f.t(440, 428, "linked . last synced 14:22 today", 11, MUTED)
    f.btn(730, 402, 110, 24, "Stop")
    f.t(430, 468, "On this network", 14, MUTED, True); f.btn(754, 453, 96, 24, "Look again")
    f.r(430, 484, 420, 135, "#fff", LINE, 1)
    for i, (a, b) in enumerate([("burl on pauls-mbp (Qm9u)", "192.168.1.23:7373"), ("notes on nixos (ab12)", "192.168.1.40:7373"), ("notes on nixos (c7E0)", "192.168.1.57:7373")]):
        f.t(440, 506 + i * 45, a, 13); f.t(440, 524 + i * 45, b, 11, MUTED)
    for x, l in [(430, "Start"), (537, "Pull"), (644, "Send"), (751, "Pair")]:
        f.btn(x, 652, 99, 28, l)
    f.mark(405, 104, 1); f.mark(870, 190, 2); f.mark(870, 410, 3); f.mark(870, 504, 4)
    f.t(890, 160, "1  One panel, one database: the open notebook.", 13)
    f.t(890, 190, "2  Start binds 127.0.0.1:7373; LAN and receive are", 13)
    f.t(890, 207, "    ticked before Start (app_serve.cr:369-390).", 13)
    f.t(890, 410, "3  Stop is machine-wide: stopped.json holds a", 13)
    f.t(890, 427, "    fingerprint, not a notebook (stopped.cr:1-14).", 13)
    f.t(890, 504, "4  Same notebook name twice: only the fingerprint", 13)
    f.t(890, 521, "    suffix tells rows apart (advert.cr:150-155).", 13)
    f.t(890, 560, "Shown with the server stopped, as in golden", 12, MUTED)
    f.t(890, 576, "pair-host-paired.png. Running replaces the top", 12, MUTED)
    f.t(890, 592, "with URL, host fingerprint, code (app_serve.cr:922).", 12, MUTED)
    f.r(0, 778, W, 22, "#ececec"); f.t(70, 793, "scenario.burl - 426.1 KB - 6 notes", 12)
    f.save(d, "router-0-today-serve-panel.svg")


LEFT, TOP, CW = 40, 60, 760


def head(f, running=True, port="7374", lan=True):
    f.t(LEFT, TOP, "Notebooks this router serves", 20, TEXT, True)
    if running:
        f.pill(LEFT + 400, TOP - 16, "service running", OK)
        f.t(LEFT + 540, TOP - 2, (f"nixos:{port}  all interfaces  up 3 d 4 h" if lan else f"127.0.0.1:{port}  this machine only  up 3 d 4 h"), 12, MUTED)
    else:
        f.pill(LEFT + 400, TOP - 16, "service not running", BAD)


def frame1(d):
    f = F("Router window, no notebook attached")
    f.chrome("burl router", "service running on 0.0.0.0:7374 - 0 notebooks")
    head(f)
    f.r(LEFT, TOP + 20, CW, 300, "#fff", LINE, 1)
    f.t(LEFT + CW / 2, TOP + 120, "No notebook is attached.", 18, TEXT, True, "middle")
    f.t(LEFT + CW / 2, TOP + 150, "Attach a .burl file and it is served on this router's one port.", 14, MUTED, anchor="middle")
    f.t(LEFT + CW / 2, TOP + 172, "Nothing is served until you attach one, and nothing leaves this machine", 14, MUTED, anchor="middle")
    f.t(LEFT + CW / 2, TOP + 192, "that a person did not attach.", 14, MUTED, anchor="middle")
    f.btn(LEFT + CW / 2 - 80, TOP + 220, 160, 34, "Attach a notebook...", True)
    f.mark(LEFT + CW / 2 + 100, TOP + 230, 1)
    f.t(840, 100, "1  Attach opens a file chooser, then the form in", 13); f.t(840, 117, "    router-2.", 13)
    f.t(840, 150, "Window and service are two processes: the", 13, MUTED); f.t(840, 167, "window shows the service's state and sends it", 13, MUTED)
    f.t(840, 184, "commands (decision D2 in the review).", 13, MUTED)
    f.t(840, 230, "The pill reads the service, not the window: the", 13, MUTED); f.t(840, 247, "frame for a service that is down is router-6.", 13, MUTED)
    f.save(d, "router-1-empty.svg")


def frame2(d):
    f = F("Router window, attaching a notebook")
    f.chrome("burl router", "service running on 0.0.0.0:7374 - 2 notebooks")
    head(f)
    y = TOP + 20
    y = notebook_row(f, LEFT, y, CW, "Recipes", "/n/recipes/", "~/notes/recipes.burl", "serving", OK, "code 482 913 (21s)")
    y = notebook_row(f, LEFT, y, CW, "Work", "/n/work/", "~/notes/work.burl", "serving", OK, "code 105 774 (21s)")
    f.r(LEFT, y + 6, CW, 250, "#fff", ACC, 2)
    ay = y + 6
    f.t(LEFT + 16, ay + 28, "Attach a notebook", 16, TEXT, True)
    f.t(LEFT + 16, ay + 56, "File", 13, MUTED); f.field(LEFT + 16, ay + 62, 600, 28, "/home/paul/notes/garden.burl")
    f.btn(LEFT + 630, ay + 62, 110, 28, "Choose...")
    f.t(LEFT + 16, ay + 112, "Name on the address", 13, MUTED); f.field(LEFT + 16, ay + 118, 300, 28, "garden")
    f.t(LEFT + 330, ay + 138, "http://nixos:7374/n/garden/", 13, MUTED, mono=True)
    f.t(LEFT + 16, ay + 170, "Attaching opens the file read-only to check it is a burl notebook and read its root.", 12, MUTED)
    f.t(LEFT + 16, ay + 187, "Receiving is off: this notebook can be fetched, and nothing can be sent back into it.", 12, MUTED)
    f.btn(LEFT + 16, ay + 202, 110, 30, "Attach", True); f.btn(LEFT + 136, ay + 202, 110, 30, "Cancel")
    f.mark(LEFT + CW + 14, ay + 76, 1); f.mark(LEFT + CW + 14, ay + 132, 2); f.mark(LEFT + CW + 14, ay + 186, 3)
    f.t(840, 100, "1  The file's own copy is untouched until the", 13); f.t(840, 117, "    service opens it; a file that is not a burl,", 13)
    f.t(840, 134, "    or is already attached, is refused here.", 13)
    f.t(840, 170, "2  The name is the notebook's part of the address,", 13); f.t(840, 187, "    filled from the file name and editable. Two", 13)
    f.t(840, 204, "    notebooks cannot share one (decision D1).", 13)
    f.t(840, 240, "3  Receive and fork routes stay off by default, as", 13); f.t(840, 257, "    they are in `burl-backend serve` (cli.cr:1556-1560).", 13)
    f.t(840, 293, "    The tick for each is on the notebook's own page", 13, MUTED); f.t(840, 310, "    (router-4), never on this form.", 13, MUTED)
    f.save(d, "router-2-attach.svg")


def frame3(d):
    f = F("Router window, the list of attached notebooks and their state")
    f.chrome("burl router", "service running on 0.0.0.0:7374 - 5 notebooks - 1 needs you")
    head(f)
    y = TOP + 20
    rows = [
        ("Recipes", "/n/recipes/", "~/notes/recipes.burl", "serving", OK, "2 keys paired . last sync 14:22", 1),
        ("Work", "/n/work/", "~/notes/work.burl", "serving", OK, "1 key paired . last sync 09:03", 0),
        ("Garden", "/n/garden/", "~/notes/garden.burl", "serving", OK, "no key paired yet", 0),
        ("Archive", "/n/archive/", "~/old/archive.burl", "paused", MUTED, "attached; nothing answers on /n/archive/", 0),
        ("Journal", "/n/journal/", "~/notes/journal.burl", "file missing", BAD, "not found; the others are unaffected", 0),
    ]
    for r in rows:
        y = notebook_row(f, LEFT, y, CW, *r, sel=(r[0] == "Recipes"))
    for i, (lab, dim) in enumerate([("Pairings", False), ("Pause", False), ("Detach", False)]):
        pass
    f.btn(LEFT, y + 6, 190, 30, "Attach a notebook...", True)
    f.btn(LEFT + 200, y + 6, 190, 30, "Copy address")
    f.mark(LEFT + CW + 14, TOP + 56, 1); f.mark(LEFT + CW + 14, TOP + 56 + 82 * 3, 2); f.mark(LEFT + CW + 14, TOP + 56 + 82 * 4, 3)
    f.t(840, 100, "1  Click a row to open its pairings (router-4). The", 13); f.t(840, 117, "    amber pill is the one thing that needs a person:", 13)
    f.t(840, 134, "    a phone is waiting for Accept.", 13)
    f.t(840, 260, "2  Paused: still attached, not answering. A pause", 13); f.t(840, 277, "    is the window's way to stop serving one notebook", 13)
    f.t(840, 294, "    without forgetting it or its pairings.", 13)
    f.t(840, 330, "3  A file that went missing marks its own row only;", 13); f.t(840, 347, "    the service keeps serving the others.", 13)
    f.t(840, 400, "Copy address puts the open row's full address on the", 13, MUTED); f.t(840, 417, "clipboard, for typing into the phone's Add a notebook.", 13, MUTED)
    f.save(d, "router-3-attached-list.svg")


def frame4(d, remove=False):
    f = F("Router window, one notebook's pairings")
    f.chrome("burl router", "service running on 0.0.0.0:7374 - Recipes")
    f.t(LEFT, TOP, "< Notebooks", 13, MUTED)
    f.t(LEFT, TOP + 34, "Recipes", 22, TEXT, True)
    f.pill(LEFT + 110, TOP + 18, "serving", OK)
    f.t(LEFT, TOP + 56, "http://nixos:7374/n/recipes/    ~/notes/recipes.burl", 12, MUTED, mono=True)
    f.t(LEFT, TOP + 96, "Code to pair a new device", 14, TEXT, True)
    f.r(LEFT, TOP + 106, 360, 60, "#fff", LINE, 1)
    f.t(LEFT + 16, TOP + 144, "482 913", 26, TEXT, mono=True); f.t(LEFT + 150, TOP + 142, "changes in 21 s", 12, MUTED)
    f.btn(LEFT + 262, TOP + 124, 88, 26, "Copy")
    f.r(LEFT, TOP + 186, CW, 150, WARNBG, WARNLN, 1)
    f.t(LEFT + 14, TOP + 212, "pauls-pixel asks to pair with Recipes", 15, TEXT, True)
    f.t(LEFT + 14, TOP + 234, "It typed this notebook's code at 14:31, from 192.168.1.61.", 13)
    f.t(LEFT + 14, TOP + 256, "Its words:  village . auto . cover . used . bottom", 13, TEXT, True)
    f.t(LEFT + 14, TOP + 276, "Accept only if that screen shows these words.", 13, MUTED)
    f.btn(LEFT + 14, TOP + 290, 110, 30, "Accept", True); f.btn(LEFT + 134, TOP + 290, 110, 30, "Refuse")
    f.t(LEFT, TOP + 372, "Admitted without a code", 14, TEXT, True)
    f.r(LEFT, TOP + 384, CW, 116, "#fff", LINE, 1)
    for i, (n, d1, st) in enumerate([("pauls-mbp", "linked . last synced 14:22 today", False), ("kitchen-tablet", "stopped . linked 3 weeks ago", True)]):
        yy = TOP + 384 + i * 58
        if i: f.line(LEFT + 1, yy, LEFT + CW - 1, yy)
        f.t(LEFT + 14, yy + 24, n, 14); f.t(LEFT + 14, yy + 44, d1, 12, BAD if st else MUTED)
        f.btn(LEFT + CW - (270 if remove else 130), yy + 14, 110, 28, "Start" if st else "Stop")
        if remove:
            f.btn(LEFT + CW - 150, yy + 14, 130, 28, "Remove link...")
    f.t(LEFT, TOP + 530, "Receiving", 14, TEXT, True)
    f.r(LEFT, TOP + 542, 22, 22, "#fff", LINE, 1); f.t(LEFT + 30, TOP + 558, "Let other devices send changes back: one with the code, or one paired with this host", 13)
    f.r(LEFT, TOP + 570, 22, 22, "#fff", LINE, 1); f.t(LEFT + 30, TOP + 586, "Let a phone ask for a fork (DROID-PULL)", 13)
    f.btn(LEFT + CW - 130, TOP, 130, 30, "Detach...")
    f.mark(LEFT + 380, TOP + 130, 1); f.mark(LEFT + CW + 14, TOP + 200, 2); f.mark(LEFT + CW + 14, TOP + 440, 3); f.mark(LEFT + 700, TOP + 556, 4)
    f.t(840, 100, "1  This notebook's own code. Another notebook's code", 13); f.t(840, 117, "    does not open this one (Paul: per notebook).", 13)
    f.t(840, 230, "2  Accept is pressed here, in the window. The window", 13); f.t(840, 247, "    signs home's half with this user's agent and sends", 13)
    f.t(840, 264, "    it to the service, which holds no key (decision D2).", 13)
    f.t(840, 280, "    A request not answered in 2 minutes is dropped", 13); f.t(840, 297, "    (pair_requests.cr:17).", 13)
    f.t(840, 440, "3  Stop and Start as the main app has them; Stop is", 13); f.t(840, 457, "    for this notebook only (D7 A).", 13)
    f.t(840, 474, "", 13)
    f.t(840, 530, "4  Receive is off until ticked, per notebook.", 13)
    if remove:
        f.mark(LEFT + CW + 14, TOP + 384 + 28, 5)
        f.t(840, 560, "5  Remove link... (D8 B): deletes this key's two link", 13); f.t(840, 577, "    rows from Recipes. router-7 says what it does not do.", 13)
    f.save(d, "router-4r-pairings-remove-link.svg" if remove else "router-4-pairings.svg")


def frame5(d):
    f = F("Router window, detaching a notebook")
    f.chrome("burl router", "service running on 0.0.0.0:7374 - 5 notebooks")
    frame3_body = F("x")
    # dim the list behind
    head(f)
    y = TOP + 20
    for r in [("Recipes", "/n/recipes/", "~/notes/recipes.burl", "serving", OK, "2 keys paired . last sync 14:22", 0),
              ("Work", "/n/work/", "~/notes/work.burl", "serving", OK, "1 key paired . last sync 09:03", 0)]:
        y = notebook_row(f, LEFT, y, CW, *r, sel=(r[0] == "Recipes"))
    f.r(0, 30, W, H - 52, "#000000", None); f.o[-1] = f.o[-1].replace('fill="#000000"', 'fill="#000000" fill-opacity="0.35"')
    f.r(340, 220, 600, 330, BG, LINE, 2)
    f.t(364, 256, "Detach Recipes from this router?", 17, TEXT, True)
    f.t(364, 286, "What happens:", 13, TEXT, True)
    f.t(364, 308, "- /n/recipes/ stops answering at once. A phone mid-sync gets 404.", 13)
    f.t(364, 328, "- The router forgets this notebook and its code.", 13)
    f.t(364, 352, "What does not:", 13, TEXT, True)
    f.t(364, 374, "- ~/notes/recipes.burl is not changed, moved or deleted.", 13)
    f.t(364, 394, "- Its 2 paired keys stay in the file. Attach it again, here or on", 13)
    f.t(364, 411, "  another router, and they still sign in without a code.", 13)
    f.t(364, 435, "- Answers phones sent are already in the file.", 13)
    f.btn(364, 480, 130, 34, "Detach", True); f.btn(504, 480, 110, 34, "Cancel")
    f.mark(924, 236, 1)
    f.t(960, 260, "1  Reached from the notebook's page", 13); f.t(960, 277, "    (router-4, Detach...). Plain words: it", 13)
    f.t(960, 294, "    says what is kept, because the keys", 13); f.t(960, 311, "    outliving the router surprises people.", 13)
    f.save(d, "router-5-detach.svg")


def frame6(d):
    f = F("Router window, the service is not running")
    f.chrome("burl router", "service not running - last seen 14:31")
    head(f, running=False)
    y = TOP + 20
    for r in [("Recipes", "/n/recipes/", "~/notes/recipes.burl", "not serving", BAD, "last known: 2 keys paired", 0),
              ("Work", "/n/work/", "~/notes/work.burl", "not serving", BAD, "last known: 1 key paired", 0)]:
        y = notebook_row(f, LEFT, y, CW, *r)
    f.r(LEFT, y + 10, CW, 190, WARNBG, WARNLN, 1)
    f.t(LEFT + 16, y + 38, "Nothing is serving these notebooks.", 15, TEXT, True)
    f.t(LEFT + 16, y + 62, "The window found no service at /run/user/1000/burl-router.sock.", 13)
    f.t(LEFT + 16, y + 82, "Phones that try now get no answer. Nothing was lost: the list above is", 13)
    f.t(LEFT + 16, y + 99, "read from the router's own settings file, and shows its last known state.", 13)
    f.btn(LEFT + 16, y + 118, 190, 32, "Start the service now", True)
    f.t(LEFT + 220, y + 139, "runs it until you log out or restart", 12, MUTED)
    f.t(LEFT + 16, y + 168, "To keep it running unattended: systemctl --user enable --now burl-router", 12, MUTED, mono=True)
    f.mark(LEFT + CW + 14, y + 130, 1)
    f.t(840, 100, "1  Start the service now runs `burl-backend router`", 13); f.t(840, 117, "    as its own process, not a child the window owns (it must", 13)
    f.t(840, 134, "    outlive the window). The pairing controls are", 13); f.t(840, 151, "    greyed while it is down: a pair request lives in", 13)
    f.t(840, 168, "    the service's memory (pair_requests.cr:14-17).", 13)
    f.save(d, "router-6-service-down.svg")


def frame7(d):
    f = F("Router window, removing a paired key's link from one notebook")
    f.chrome("burl router", "service running on 0.0.0.0:7374 - Recipes")
    f.t(LEFT, TOP, "< Notebooks", 13, MUTED)
    f.t(LEFT, TOP + 34, "Recipes", 22, TEXT, True)
    f.r(0, 30, W, H - 52, "#000000", None)
    f.o[-1] = f.o[-1].replace('fill="#000000"', 'fill="#000000" fill-opacity="0.35"')
    f.r(300, 170, 680, 440, BG, LINE, 2)
    f.t(324, 206, "Remove pauls-mbp's link from Recipes?", 17, TEXT, True)
    f.t(324, 236, "What happens:", 13, TEXT, True)
    f.t(324, 258, "- The two link rows for pauls-mbp are deleted from ~/notes/recipes.burl.", 13)
    f.t(324, 278, "- pauls-mbp can no longer sign in to Recipes without a code.", 13)
    f.t(324, 306, "What does not:", 13, TEXT, True)
    f.t(324, 328, "- Copies of Recipes already made, on pauls-mbp or a phone, keep the link.", 13)
    f.t(324, 348, "- If one of those copies is sent back to Recipes, the link comes back", 13, BAD)
    f.t(324, 366, "  with it, and pauls-mbp can sign in again.", 13, BAD)
    f.t(324, 388, "- Its earlier writes stay in Recipes.", 13)
    f.t(324, 416, "To keep a key out whatever comes back, Stop it instead: Stop is a", 13, MUTED)
    f.t(324, 434, "refusal on this router and is not undone by a copy.", 13, MUTED)
    f.btn(324, 470, 150, 34, "Remove link", True); f.btn(484, 470, 110, 34, "Stop instead"); f.btn(604, 470, 110, 34, "Cancel")
    f.mark(960, 190, 1)
    f.t(1000, 206, "1  Plain words, because removing", 13); f.t(1000, 223, "    reads as revoking and is not.", 13)
    f.save(d, "router-7-remove-link.svg")


def frame8(d):
    f = F("Router window, who can reach the router")
    f.chrome("burl router", "service running on 127.0.0.1:7374 (this machine only) - 2 notebooks")
    head(f, lan=False)
    f.pill(LEFT + 400, TOP - 16, "service running", OK)
    y = TOP + 20
    y = notebook_row(f, LEFT, y, CW, "Recipes", "/n/recipes/", "~/notes/recipes.burl", "serving", OK, "this machine only")
    y = notebook_row(f, LEFT, y, CW, "Work", "/n/work/", "~/notes/work.burl", "serving", OK, "this machine only")
    f.r(LEFT, y + 14, CW, 190, "#fff", ACC, 2)
    by = y + 14
    f.t(LEFT + 16, by + 28, "Who can reach this router", 16, TEXT, True)
    f.r(LEFT + 16, by + 44, 22, 22, "#fff", LINE, 1)
    f.line(LEFT + 20, by + 56, LEFT + 26, by + 62, TEXT); f.line(LEFT + 26, by + 62, LEFT + 36, by + 48, TEXT)
    f.t(LEFT + 46, by + 60, "Allow connections from other devices on this network (LAN)", 14)
    f.t(LEFT + 46, by + 82, "Off, only this machine reaches the router, at 127.0.0.1:7374, and nothing is", 12, MUTED)
    f.t(LEFT + 46, by + 98, "announced on the network. On, a phone or another computer can find and reach it.", 12, MUTED)
    f.r(LEFT + 16, by + 116, CW - 32, 58, WARNBG, WARNLN, 1)
    f.t(LEFT + 28, by + 138, "This takes effect when the service restarts. Notebooks stop answering for a moment.", 13)
    f.btn(LEFT + 28, by + 146, 150, 22, "Restart the service", True)
    f.mark(LEFT + CW + 14, by + 56, 1); f.mark(LEFT + CW + 14, by + 146, 2)
    f.t(840, 100, "Shown with the box ticked and the restart not yet taken:", 13, MUTED)
    f.t(840, by + 56 - 4, "1  Same words as the main app's Serve panel. Unticked is", 13); f.t(840, by + 56 + 13, "    the default: loopback, as ADR-0034 §6 requires.", 13)
    f.t(840, by + 146 - 4, "2  The rows above say \"this machine only\" until the restart", 13); f.t(840, by + 146 + 13, "    is taken. router-1 to router-6 show a router that is on.", 13)
    f.save(d, "router-8-lan-choice.svg")


if __name__ == "__main__":
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for fn in (frame0, frame1, frame2, frame3, frame4, frame5, frame6, frame7):
        fn(out)
    frame8(out)
    frame4(out, remove=True)
