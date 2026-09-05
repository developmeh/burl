require "spec"
require "file_utils"
require "../src/burl"
require "./support/store"

# Every write this suite performs, checked for a `Burl::WriteTransaction`
# window around it (ticket #322).
#
# `Burl::WriteAudit`'s own header carries the argument for asking SQLite
# rather than grepping the source. What belongs here is why the arming
# and the assertion are two separate places: the audit records, and this
# is the only thing that reads. A violation is attributed to the example
# that caused it, with the backtrace of the write itself, which is the
# whole difference between "something in `backend/` writes bare" and a
# file and a line.
#
# It cannot see a write path no example exercises, which is the honest
# cost of a runtime guard against a static one. What makes that a cost
# rather than a hole is that this suite already reaches every mutator in
# `backend/src/burl/` -- but nothing enforces that it goes on doing so,
# and a new writer with no spec is invisible to this in exactly the way
# #205's scenarios with no `.rules` were invisible.
Burl::WriteAudit.enabled = true

Spec.after_each do
  violations = Burl::WriteAudit.violations
  unless violations.empty?
    report = violations.map(&.to_s).join("\n  ")
    Burl::WriteAudit.clear
    fail "write outside a Burl::WriteTransaction window (#322):\n  #{report}"
  end
  Burl::WriteAudit.clear
end

# Every spec gets its own throwaway `.burl` file rather than an in-memory
# SQLite connection -- `Burl::Database.create` is what actually applies
# schema.sql (via the raw sqlite3_exec bootstrapping path) and sets the
# per-connection pragmas, so specs exercising that path catch what a bare
# `DB.open("sqlite3::memory:")` would not.
def with_test_db(&)
  path = File.tempname("burl-spec", ".burl")
  db = Burl::Database.create(path)
  begin
    yield db
  ensure
    db.close
    File.delete(path) if File.exists?(path)
  end
end

# The blocks a planted note needs, derived from the note's own stable id
# so two databases plant *the same* blocks.
#
# Since ticket #40 a block's identity is inside the note's content hash,
# which makes "two devices hold the same note" a stronger statement than
# it was: they have to agree on the note's lines, not merely on its text.
# Two devices that have exchanged a note do agree; two that independently
# typed the same words do not, and nothing should paper over the
# difference -- so a spec that wants the first case has to plant it, and a
# `#restore` given no blocks re-splits the body and mints fresh ids, which
# is the honest answer for an import and the wrong one for a peer.
def planted_blocks(note_id : Int64, stable_id : String, body : String) : Array(Burl::Blocks::Block)
  previous : String? = nil
  Burl::Blocks.split(body).map_with_index do |text, i|
    previous = Burl::SortKey.key_between(previous, nil, "planted-device")
    Burl::Blocks::Block.new(
      id: 0_i64, note_id: note_id, ordinal: previous.not_nil!,
      # Derived from the note's whole stable id, not a prefix of it: a
      # spec tree where every leaf's id starts with the same letter is
      # normal, and a prefix would have every leaf's first block claiming
      # the same identity.
      text: text, rich_spans: nil, stable_id: "#{stable_id}-block-#{i}")
  end
end

# A scratch path that does not exist yet, removed afterwards -- what the
# export/copy specs need, since every one of those methods refuses to
# overwrite whatever is already at its destination.
#
# `rm_rf`, not `File.delete`: "Export Markdown..." writes a whole
# directory to its path, and a spec that failed halfway through one would
# otherwise leave a tree behind in `/tmp`.
def with_scratch_path(extension : String = ".burl", &)
  path = File.tempname("burl-spec-scratch", extension)
  FileUtils.rm_rf(path)
  begin
    yield path
  ensure
    FileUtils.rm_rf(path)
  end
end

# Replays a whole SQL script into a brand-new SQLite file, the way a user
# handed a `.sql` export would (`sqlite3 new.db < export.sql`).
#
# The raw `sqlite3_exec` dance, and the reason it has to be raw, are in
# `support/store.cr`. It lives there rather than here so the playground
# harness (`spec/playground/`) can use it without requiring `spec` -- see
# that file's header for why dragging the spec runner into `play.cr` is
# not an option.
def replay_sql_script(sql : String, into path : String) : Nil
  Burl::Support.replay_sql_script(sql, into: path)
end

# Every hash the store *names* is a hash the store *has* -- the half of the
# tree's integrity `Merkle#consistent?` does not answer. The query, and the
# long explanation of what SQLite does and does not police here, are in
# `support/store.cr` beside it, shared with the playground harness for the
# same reason.
def dangling_object_refs(db : Burl::Database) : Array(String)
  Burl::Support.dangling_object_refs(db)
end

# A peer holding the database's write lock and nothing else, the way
# another burl process holds it between its `BEGIN` and its `COMMIT`.
#
# A raw handle rather than a second `Burl::Database`: what has to be
# arranged is a lock *held across* the block, and every `Burl::Notes`
# mutator finishes its transaction before it returns. `busy_timeout=0` on
# this side keeps the arranging instant -- it is the *other* handle's
# five-second wait that the specs using this are about.
#
# Here rather than in `concurrency_spec.cr`, where it started, because
# two files need it since #315: that one asks what a refused write does
# to a `Burl::Database`, and `mcp_spec.cr` asks what the same refusal
# tells the model.
def holding_the_write_lock(path : String, &)
  handle = uninitialized LibSQLite3::SQLite3
  code = LibSQLite3.open_v2(path, pointerof(handle),
    SQLite3::Flag::READWRITE, nil)
  raise SQLite3::Exception.new(handle) unless code.zero?
  begin
    LibSQLite3.exec(handle,
      "PRAGMA busy_timeout=0;BEGIN IMMEDIATE;", nil, nil, nil)
    yield
  ensure
    LibSQLite3.exec(handle, "COMMIT;", nil, nil, nil)
    LibSQLite3.close(handle)
  end
end

# The *reader* counterpart, and a different lock entirely (ticket #320).
#
# `holding_the_write_lock` above stops other writers. This stops nobody's
# writes and stops a **checkpoint**: a `DEFERRED` transaction that has
# read holds its WAL read mark until it commits, and SQLite will not copy
# frames out from behind a mark somebody is still reading. That is the
# state a second burl-ui, a `burl-mcp` peer mid-query or a `sqlite3`
# session somebody left open puts a `.burl` into, and the one under which
# ADR-0011's "a saved `.burl` carries everything" was quietly false.
#
# `busy_timeout=0` on this side for the same reason as above: arranging
# it is instant, and the wait under test belongs to the other handle --
# here, the five seconds `wal_checkpoint(TRUNCATE)` spends on SQLite's
# busy handler before it gives up and reports `busy=1`.
#
# A raw handle rather than a second `Burl::Database`, and `BEGIN` rather
# than `BEGIN IMMEDIATE`: what has to be arranged is a read mark *held
# across* the block, and every `Burl::Notes` read closes its transaction
# before it returns.
def holding_a_read_mark(path : String, &)
  handle = uninitialized LibSQLite3::SQLite3
  code = LibSQLite3.open_v2(path, pointerof(handle),
    SQLite3::Flag::READWRITE, nil)
  raise SQLite3::Exception.new(handle) unless code.zero?
  begin
    LibSQLite3.exec(handle,
      "PRAGMA busy_timeout=0;BEGIN;SELECT count(*) FROM notes;", nil, nil, nil)
    yield
  ensure
    LibSQLite3.exec(handle, "COMMIT;", nil, nil, nil)
    LibSQLite3.close(handle)
  end
end
