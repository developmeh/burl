#!/usr/bin/env python3
"""Proof of ADR-0011's polyglot write rule -- run this, don't just read it.

Builds a .burl (schema.sql + a lean tail), verifies the stock sqlite3 CLI
and unzip both read it, mutates the db until it outgrows the tail (which
the ADR says clobbers it), confirms that clobbering actually happens, then
regenerates the tail per the iron rule (checkpoint WAL -> truncate at the
db's true end -> append a fresh ZIP) and re-verifies both ways again.

Deliberately plain Python + stdlib zipfile/sqlite3, not Crystal: this is
exercising the same "any language, any tool" property the format exists
for, not prototyping burl's own writer.

    python3 backend/db/polyglot_proof.py [output-path.burl]
"""
import io
import os
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
SCHEMA_SQL = os.path.join(HERE, "schema.sql")


def sh(*args, **kw):
    return subprocess.run(args, capture_output=True, text=True, **kw)


def true_db_size(path):
    con = sqlite3.connect(path)
    con.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    page_count, = con.execute("PRAGMA page_count").fetchone()
    page_size, = con.execute("PRAGMA page_size").fetchone()
    con.close()
    return page_count * page_size


def notes_as_markdown(path):
    con = sqlite3.connect(path)
    out = {}
    for note_id, title, body in con.execute("SELECT id, title, body FROM notes ORDER BY id"):
        out[f"notes/{note_id}-{title}.md"] = f"# {title}\n\n{body}\n"
    con.close()
    return out


def regenerate_tail(path):
    """The ADR-0011 iron rule: checkpoint -> truncate at true end -> append
    a fresh ZIP. Never assume an existing tail is still valid."""
    size = true_db_size(path)
    with open(path, "r+b") as f:
        f.truncate(size)

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(
            "README.txt",
            "This is a SQLite database (burl format, ADR-0011).\n"
            "Everything past this ZIP tail's start is a lean-tail export:\n"
            "notes as markdown, mirroring the tree.\n"
            "Open the whole file with any SQLite tool for full data,\n"
            "including attachments (see the sqlar / files tables).\n",
        )
        for name, content in notes_as_markdown(path).items():
            z.writestr(name, content)

    with open(path, "ab") as f:
        f.write(buf.getvalue())

    return size


def verify_sqlite_reads(path, expect_note_count):
    con = sqlite3.connect(path)
    n, = con.execute("SELECT count(*) FROM notes").fetchone()
    con.close()
    assert n == expect_note_count, f"sqlite3 read {n} notes, expected {expect_note_count}"
    print(f"  [ok] python sqlite3: {n} notes")

    r = sh("sqlite3", path, "SELECT count(*) FROM notes;")
    assert r.returncode == 0, r.stderr
    assert int(r.stdout.strip()) == expect_note_count
    print(f"  [ok] stock sqlite3 CLI: {r.stdout.strip()} notes")


def verify_zip_reads(path):
    r = sh("unzip", "-l", path)
    assert r.returncode in (0, 1), r.stderr  # unzip warns (extra bytes before archive) but proceeds
    assert "README.txt" in r.stdout, r.stdout
    print("  [ok] unzip -l lists README.txt + note markdown")

    extract_dir = path + ".extracted"
    shutil.rmtree(extract_dir, ignore_errors=True)
    os.makedirs(extract_dir)
    r = sh("unzip", "-o", "-q", path, "-d", extract_dir)
    assert r.returncode in (0, 1), r.stderr
    readme = open(os.path.join(extract_dir, "README.txt")).read()
    assert "SQLite database" in readme
    print(f"  [ok] unzip extracts cleanly, README content verified ({extract_dir})")
    shutil.rmtree(extract_dir, ignore_errors=True)


def main():
    burl = sys.argv[1] if len(sys.argv) > 1 else os.path.join(tempfile.mkdtemp(prefix="burl-proof-"), "proof.burl")
    if os.path.exists(burl):
        os.remove(burl)

    print(f"== build: fresh db + schema ({burl}) ==")
    con = sqlite3.connect(burl)
    con.executescript(open(SCHEMA_SQL).read())
    con.execute("PRAGMA foreign_keys=ON")
    con.execute("INSERT INTO notes (parent_id, sort_key, title, body) VALUES (NULL, 1.0, 'Root', 'hello')")
    con.execute("INSERT INTO notes (parent_id, sort_key, title, body) VALUES (1, 1.0, 'Child', 'world')")
    con.commit()
    con.close()

    regenerate_tail(burl)
    size_after_build = os.path.getsize(burl)
    print(f"  file size after build+tail: {size_after_build} bytes")

    print("\n== read both ways (build) ==")
    verify_sqlite_reads(burl, expect_note_count=2)
    verify_zip_reads(burl)

    print("\n== mutate: grow the db substantially (forces page growth past the tail) ==")
    con = sqlite3.connect(burl)
    con.execute("PRAGMA foreign_keys=ON")
    big_body = "x" * 200_000
    for i in range(50):
        con.execute(
            "INSERT INTO notes (parent_id, sort_key, title, body) VALUES (NULL, ?, ?, ?)",
            (float(i), f"Bulk {i}", big_body),
        )
    con.commit()
    con.close()
    size_after_mutate = os.path.getsize(burl)
    print(f"  file size after mutation (tail now clobbered): {size_after_mutate} bytes")
    assert size_after_mutate > size_after_build

    print("\n== confirm the tail IS clobbered before regeneration (expected) ==")
    r = sh("unzip", "-l", burl)
    tail_intact = "README.txt" in r.stdout
    print(f"  unzip still finds README.txt: {tail_intact} (expected: False -- growth clobbers the tail)")
    assert not tail_intact, "expected the tail to be clobbered by DB growth, but it wasn't"

    print("\n== regenerate the tail (the iron rule) ==")
    true_size = regenerate_tail(burl)
    print(f"  truncated to true db size {true_size} bytes, appended fresh zip")

    print("\n== read both ways again (post-regeneration) ==")
    verify_sqlite_reads(burl, expect_note_count=52)
    verify_zip_reads(burl)

    print("\nALL CHECKS PASSED")
    os.remove(burl)


if __name__ == "__main__":
    main()
