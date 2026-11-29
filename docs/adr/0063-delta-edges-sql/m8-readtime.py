"""Time reading child lists under ADR-0063's delta layout against today's full lists.

usage: python3 -I readtime.py copy.burl sN.db N

copy.burl: a .backup of a notebook (today's full lists, the control).
sN.db:     m4-scheme.sql's output for chain N (object_edges with seq -1 bases
           and ADD rows, edge_copies with COPY ops).
Every resolved list is compared with the copy's stored list; any difference
aborts. A cold resolver: no cache between calls, SQLite's page cache warm
(each set is read once untimed first).
"""
import random, sqlite3, statistics, sys, time

copy, scheme, N = sys.argv[1], sys.argv[2], int(sys.argv[3])
c = sqlite3.connect(f"file:{copy}?mode=ro", uri=True)
s = sqlite3.connect(f"file:{scheme}?mode=ro", uri=True)
NOTE1357 = "01a1e7ae19bc78788f9daf161d2fb952"

def full(h):
    return [r[0] for r in c.execute(
        "SELECT child_hash FROM object_edges WHERE parent_hash=? ORDER BY seq", (h,))]

stats = {"rows": 0, "lists": 0}

def resolve(h):
    stats["lists"] += 1
    rows = s.execute("SELECT seq, child_hash FROM object_edges WHERE parent_hash=? ORDER BY seq", (h,)).fetchall()
    stats["rows"] += len(rows)
    if not rows or rows[0][0] != -1:
        return [r[1] for r in rows]
    base = resolve(rows[0][1])
    ops = {seq: ("A", ch) for seq, ch in rows[1:]}
    cps = s.execute("SELECT seq, base_seq, len FROM edge_copies WHERE parent_hash=?", (h,)).fetchall()
    stats["rows"] += len(cps)
    for seq, a, n in cps:
        ops[seq] = ("C", a, n)
    out = []
    for seq in sorted(ops):
        op = ops[seq]
        if op[0] == "A":
            out.append(op[1])
        else:
            out.extend(base[op[1]:op[1] + op[2]])
    return out

def timed(fn, hs):
    for h in hs:  # warm the page cache
        fn(h)
    per = []
    for h in hs:
        t = time.perf_counter(); fn(h); per.append(time.perf_counter() - t)
    return per

def check(hs):
    for h in hs:
        a, b = resolve(h), full(h)
        if a != b:
            sys.exit(f"MISMATCH {h.hex()}: {len(a)} vs {len(b)}")

def ms(x): return f"{x*1000:.3f}"

def report(name, hs):
    check(hs)
    stats["rows"] = stats["lists"] = 0
    d = timed(resolve, hs)
    rows, lists = stats["rows"] / (2 * len(hs)), stats["lists"] / (2 * len(hs))
    f = timed(full, hs)
    print(f"{name}: n={len(hs)} | delta ms p50 {ms(statistics.median(d))} p99 {ms(sorted(d)[int(.99*(len(d)-1))])} "
          f"max {ms(max(d))} total {ms(sum(d))} | full ms p50 {ms(statistics.median(f))} max {ms(max(f))} "
          f"total {ms(sum(f))} | mean rows {rows:.0f} mean lists {lists:.1f}")

parents = [r[0] for r in c.execute("SELECT DISTINCT parent_hash FROM object_edges")]
random.seed(247)
report("random versions", random.sample(parents, 3000))

v1357 = [r[0] for r in c.execute(
    "SELECT hash FROM objects WHERE kind='note' AND substr(body, instr(body, ',32:') + 4, 32)=? ", (NOTE1357,))]
report("every version of note 1357", v1357)

roots = [r[0] for r in c.execute("SELECT hash FROM objects WHERE kind='root' AND hash IN (SELECT parent_hash FROM object_edges)")]
report("every root version", random.sample(roots, min(3000, len(roots))))

live = [r[0] for r in c.execute("""
  WITH RECURSIVE t(h) AS (SELECT hash FROM merkle_roots WHERE kind='live'
    UNION SELECT e.child_hash FROM object_edges e JOIN t ON e.parent_hash=t.h)
  SELECT h FROM t WHERE h IN (SELECT parent_hash FROM object_edges)""")]
report("the whole live tree (every list it holds)", live)
