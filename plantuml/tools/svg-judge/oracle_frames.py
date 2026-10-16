# oracle_frames.py --oracle-side <in.svg> <out.svg>: 1.2026.8's SVG with its doubled group
# frames undoubled AS A MULTISET, so a burl page can be compared without de-duplicating
# genuinely identical primitives (svgcmp with no --dedupe-oracle).
#
# 1.2026.8 draws each group frame twice: once before the first participant group
# (`<g><title>`), and again after the lifelines. For each distinct fill="none" rect, e is
# the number of copies before that point and l the number after it. When e == l > 0 the
# rect is a doubled kind: the early copies are dropped, leaving l, so two genuine
# identical frames (e = l = 2) still expect two. Otherwise (e == 0 or l == 0) every copy
# is kept.
#
# One-sided by design: run it on the ORACLE's svg only. Like svgcmp's --dedupe-oracle,
# the flag names its side; any other invocation is refused (usage, exit 2).
#
# This is burl-ff's o8frames2.py (2026-10-14), which note 465's verdicts were read with,
# below the guard unchanged. It replaced o8frames.py, which collapsed every repeat of a
# fill="none" rect and so read two genuine identical frames as one; that older logic was
# what d17346e5 rebuilt from transcript 63cbcff9. See README.md.
import re, sys, collections
if len(sys.argv) != 4 or sys.argv[1] != "--oracle-side":
    sys.stderr.write("usage: oracle_frames.py --oracle-side <in.svg> <out.svg>  (the ORACLE's svg only)\n")
    sys.exit(2)
s = open(sys.argv[2]).read()
cut = s.find('<g><title>')
if cut < 0: cut = len(s)
rects = [(m.start(), m.group(0)) for m in re.finditer(r'<rect[^>]*/>', s) if 'fill="none"' in m.group(0)]
e = collections.Counter(t for p, t in rects if p < cut)
l = collections.Counter(t for p, t in rects if p >= cut)
drop = {p for p, t in rects if p < cut and e[t] == l[t] > 0}
out, last = [], 0
for p, t in rects:
    if p in drop:
        out.append(s[last:p]); last = p + len(t)
out.append(s[last:])
open(sys.argv[3], "w").write("".join(out))
