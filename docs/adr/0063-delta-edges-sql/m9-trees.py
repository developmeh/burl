exec(open("m8-readtime.py").read().split("parents = ")[0])
def tree(rootname):
    return [r[0] for r in c.execute("""
      WITH RECURSIVE t(h) AS (SELECT hash FROM merkle_roots WHERE name=?
        UNION SELECT e.child_hash FROM object_edges e JOIN t ON e.parent_hash=t.h)
      SELECT h FROM t WHERE h IN (SELECT parent_hash FROM object_edges)""", (rootname,))]
cps = [r[0] for r in c.execute("SELECT name FROM merkle_roots WHERE kind='checkpoint' ORDER BY created_at")]
for label, name in (("oldest checkpoint", cps[0]), ("middle checkpoint", cps[len(cps)//2]), ("newest checkpoint", cps[-1])):
    report(f"whole tree at the {label}", tree(name))
