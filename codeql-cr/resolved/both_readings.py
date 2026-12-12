#!/usr/bin/env python3
"""The security queries' rows beside what the compiler resolved (plan 2459, slice 5).

    both_readings.py FINDINGS TREE PROGRAMS.tsv [SPECS.tsv] [--verdicts FILE] [--rows OUT.tsv]

FINDINGS is the findings directory demo/security.sh writes and TREE the
tree's name there (`backend`). PROGRAMS.tsv holds resolved_calls' facts for
the programs built from the tree, and SPECS.tsv its facts for the specs.

Each row of SqlInterpolation and UncheckedPathJoin is matched to the facts
of the same file, line and method name, and read three ways:

  reach   whether the compiler typed the call at all: from a program, only
          from the specs, or not
  call    where the call goes once resolved: the database library, the
          tree's own code, the standard library, a C function
  value   what the pasted value is once it has a type: a constant holding
          text, a constant that is computed, a type that cannot hold text
          of someone's choosing (`closed type`), or one that can (`open type`)

Then it counts what a resolved reading sees and the rows do not: calls that
reach the database library with a pasted value, and program starts.

--verdicts adds a column from a file of someone's reading of the rows, tab
separated: query, file, line, value, verdict. --rows writes every row with
its three readings to OUT.tsv.
"""
import argparse
import collections
import csv
import sys

DB_LIBRARIES = ("lib:db/", "lib:sqlite3/")
STARTS = ("Process.class#run", "Process.class#exec", "Process.class#new", "<Program>#system", "<Program>#`")


def load(path, entry, facts):
    with open(path, encoding="utf-8", errors="replace") as lines:
        for line in lines:
            p = line.rstrip("\n").split("\t")
            key = (p[1], int(p[2]), p[4])
            if p[0] == "call":
                facts["reach"][key].add(entry)
                facts["call"][key].add((p[6], p[7]))
            elif p[0] == "arg":
                facts["arg"][key].add((p[5], p[6], p[7], p[8]))
            elif p[0] == "piece":
                facts["piece"][key].add((p[5], p[7], p[8], p[9], p[10]))


def reach(facts, key):
    entries = facts["reach"].get(key, set())
    return "program" if "program" in entries else "specs only" if entries else "not typed"


def home(target):
    """Where one resolved method lives."""
    if target == "?":
        return "unresolved"
    owner, _, file = target.rpartition("@")
    if file.startswith(DB_LIBRARIES):
        return "database library"
    if file.startswith("src:"):
        return "own code"
    if file.startswith("std:"):
        return "standard library"
    if file.startswith("lib:"):
        return "another library"
    return "C function" if owner.startswith("Lib") else "unresolved"


def goes(facts, key):
    homes = set()
    for _, targets in facts["call"].get(key, ()):
        homes.update(home(t) for t in targets.split(" ; "))
    if len(homes) > 1:
        homes.discard("unresolved")
    return " + ".join(sorted(homes)) or "not typed"


def value(found):
    """found: (type, fixed) of one pasted value in every typed copy of its method."""
    if not found:
        return "not typed"
    if all(fixed == "const:StringLiteral" for _, fixed in found):
        return "constant text"
    if all(fixed.startswith("const:") for _, fixed in found):
        return "constant, computed"
    if all(kind.endswith("|closed") for kind, _ in found):
        return "closed type"
    return "open type"


def sql_rows(findings, tree, facts):
    with open(f"{findings}/{tree}-SqlInterpolation.csv", newline="") as rows:
        for file, line, _scope, call, _why, pasted in csv.reader(rows):
            key = (file, int(line), call)
            found = [(t, fixed) for _, _, t, fixed, text in facts["piece"].get(key, ()) if text == pasted]
            yield "SqlInterpolation", file, int(line), call, pasted, reach(facts, key), goes(facts, key), value(found)


def path_rows(findings, tree, facts):
    with open(f"{findings}/{tree}-UncheckedPathJoin.csv", newline="") as rows:
        for file, line, _scope, how, part in csv.reader(rows):
            key = (file, int(line), how.split(".")[-1])
            found = [(t, "") for index, _, t, text in facts["arg"].get(key, ()) if text == part and index != "0"]
            found += [(t, fixed) for _, _, t, fixed, text in facts["piece"].get(key, ()) if text == part]
            yield "UncheckedPathJoin", file, int(line), how, part, reach(facts, key), goes(facts, key), value(found)


def table(title, counts):
    print(f"\n{title}")
    for key, n in sorted(counts.items()):
        key = key if isinstance(key, tuple) else (key,)
        print("  " + "".join(f"{part:<22}" for part in key) + f"{n:>4}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("findings")
    parser.add_argument("tree")
    parser.add_argument("programs")
    parser.add_argument("specs", nargs="?")
    parser.add_argument("--verdicts")
    parser.add_argument("--rows")
    args = parser.parse_args()

    facts = {name: collections.defaultdict(set) for name in ("reach", "call", "arg", "piece")}
    load(args.programs, "program", facts)
    if args.specs:
        load(args.specs, "specs", facts)

    verdicts = {}
    if args.verdicts:
        with open(args.verdicts, encoding="utf-8") as lines:
            for line in lines:
                query, file, row, pasted, verdict = line.rstrip("\n").split("\t")[:5]
                verdicts[(query, file, int(row), pasted)] = verdict

    rows = list(sql_rows(args.findings, args.tree, facts)) + list(path_rows(args.findings, args.tree, facts))
    for query in ("SqlInterpolation", "UncheckedPathJoin"):
        mine = [r for r in rows if r[0] == query]
        print(f"\n== {query}: {len(mine)} rows on {args.tree}")
        table("typed from", collections.Counter(r[5] for r in mine))
        table("the call goes to", collections.Counter(r[6] for r in mine))
        table("the pasted value is", collections.Counter(r[7] for r in mine))
        if verdicts:
            table("value, against the verdicts", collections.Counter((r[7], verdicts.get(r[:3] + (r[4],), "no verdict")) for r in mine))

    # What resolving sees and the rows do not.
    row_calls = {(r[1], r[2]) for r in rows if r[0] == "SqlInterpolation"}
    unseen = []
    starts = set()
    for key, calls in facts["call"].items():
        homes = {home(t) for _, targets in calls for t in targets.split(" ; ")}
        if "database library" in homes and facts["piece"].get(key) and key[:2] not in row_calls:
            unseen.append(key)
        for _, targets in calls:
            for t in targets.split(" ; "):
                if t.split("@")[0].split(":")[0] in STARTS:
                    starts.add(key[:2])
    print(f"\n== beyond the rows on {args.tree}")
    print(f"  calls that reach the database library with a pasted value and are not a SqlInterpolation row: {len(unseen)}")
    for file, line, name in sorted(unseen):
        print(f"    {file}:{line} {name}")
    print(f"  program starts the compiler resolved: {len(starts)}")
    for file, line in sorted(starts):
        print(f"    {file}:{line}")

    if args.rows:
        with open(args.rows, "w", encoding="utf-8") as out:
            out.write("query\tfile\tline\tcall\tvalue\ttyped from\tcall goes to\tvalue is" + ("\tverdict" if verdicts else "") + "\n")
            for r in sorted(rows):
                extra = ("\t" + verdicts.get(r[:3] + (r[4],), "no verdict")) if verdicts else ""
                out.write("\t".join(str(part) for part in r) + extra + "\n")


if __name__ == "__main__":
    sys.exit(main())
