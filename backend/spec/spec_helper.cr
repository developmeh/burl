require "spec"
require "file_utils"
require "../src/burl"
require "./support/store"

# Installs `Burl::WriteAudit`'s hook on every database this suite opens
# (ticket #322). Installing is not asserting: nothing is recorded until
# something calls `Burl::WriteAudit.watching`, and `write_audit_spec.cr`
# is what does. It is here rather than there because the hook goes on a
# connection when the pool builds it, which is long before the example
# that wants to watch runs.
Burl::WriteAudit.enabled = true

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

# The bytes a `burl-note-v2` note object was written with (#387): every
# field `burl-note-v3` has except `extension`, the `opt` v3 inserted
# after `format`.
#
# Spelled out rather than derived from `Merkle.serialize_note`, and that
# is the whole point of it. This build can no longer *write* a v2 body,
# so a fixture that shared the current serialiser would silently stop
# being a v2 fixture the day the tag moves again -- a check that tracks
# the thing it is checking, which is the failure #387 is about. These
# bytes are frozen because the format is.
#
# Lives here rather than in `merkle_spec.cr` because two suites need the
# same superseded object: `merkle_spec` to prove the reader accepts it,
# and `history_spec` to prove a revert to a tree containing one now
# succeeds (#479).
def v2_note_body(stable_id : String = "a" * 32,
                 parent_stable_id : String? = nil,
                 sort_key : String = "V1a4kQ",
                 title : String = "Title",
                 format : String = "markdown",
                 icon : String? = nil,
                 rich_spans : String? = nil,
                 blocks : Array(String) = [] of String,
                 children : Array(String) = [] of String) : String
  net = ->(value : String) { "#{value.bytesize}:#{value}," }
  opt = ->(value : String?) { value ? "+#{net.call(value)}" : "-" }
  String.build do |io|
    io << net.call("burl-note-v2")
    io << net.call(stable_id)
    io << opt.call(parent_stable_id)
    io << net.call(sort_key)
    io << net.call(title)
    io << net.call(format)
    # No `extension` here. That absence is the entire fixture.
    io << opt.call(icon)
    io << opt.call(rich_spans)
    io << net.call(blocks.size.to_s)
    blocks.each { |hash| io << net.call(hash) }
    io << net.call(children.size.to_s)
    children.each { |hash| io << net.call(hash) }
  end
end

# Reproduce, in a test database, the damage this repository's own
# `burl.burl` actually carries (#387): a **top-level** note stored under
# the superseded `burl-note-v2` tag, named by a root object that is
# otherwise the tree at `root`. Returns the new root's hash.
#
# Top-level rather than nested because that is where the real one sits --
# `f7c4e393...` is a direct child of the root object of all nine
# `history:` roots that reach it, which is also the position
# `Migrate.live_tree_current?` samples and misses (#439).
#
# The objects are written directly rather than through `Merkle`, because
# `Merkle` cannot produce them: every writer here emits current tags, and
# a fixture that could be built through the front door would not be
# testing anything. `INSERT OR IGNORE` throughout, since a body that
# happens to hash to something already present is the store working
# correctly.
def plant_v2_note_tree(db : Burl::Database, root : String) : String
  store = db.merkle
  children = store.root_children(root)
  first = store.note_object(children.first)
  # A v2 body has nowhere to put an extension, so planting one over a
  # note that has an extension would silently change the note as well as
  # its tag, and the caller's equality would fail for the wrong reason.
  raise "plant_v2_note_tree needs a note with no extension" unless first.extension.nil?

  v2 = v2_note_body(stable_id: first.stable_id, parent_stable_id: first.parent_stable_id,
    sort_key: first.sort_key, title: first.title, format: first.format,
    icon: first.icon, rich_spans: first.rich_spans,
    blocks: first.blocks, children: first.children)
  v2_hash = Burl::Merkle.digest(v2)
  db.db.exec("INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
    v2_hash, v2.bytesize, v2)
  # The same blocks and the same child notes hang off the new object:
  # only the spelling of the note itself has moved.
  db.db.exec(<<-SQL, v2_hash, children.first)
    INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash)
    SELECT ?, seq, child_hash FROM object_edges WHERE parent_hash = ?
    SQL

  restated_children = [v2_hash] + children[1..]
  root_text = Burl::Merkle.serialize_root(restated_children)
  root_hash = Burl::Merkle.digest(root_text)
  db.db.exec("INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'root', ?, ?)",
    root_hash, root_text.bytesize, root_text)
  restated_children.each_with_index do |child, seq|
    db.db.exec(
      "INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)",
      root_hash, seq, child)
  end
  root_hash
end

# --- moved here from `database_spec.cr` (#532) -------------------------
#
# `crystal spec` compiles the whole directory into one program, so a
# non-private top-level `def` in one spec file is visible from every
# other -- and three of them used this one. That is fine for the suite
# and fatal for anything that compiles a single spec file ALONE, which is
# what the mutation runner's affine-first step does:
# `crystal build spec/serve_spec.cr` could not see it and failed with
# `undefined method 'with_file_size_limit' for top-level`.
#
# The `lib LibC` reopening has to come with it, and that is the part the
# helper's name does not advertise: `with_file_size_limit` needs
# `setrlimit`, which Crystal binds nowhere although it binds `getrlimit`
# immediately beside it. Moving "two helpers" is moving a `lib` binding
# into the file every backend spec compiles.
# `setrlimit(2)`, which Crystal's `LibC` does not bind although it binds
# `getrlimit` immediately next to it. Used by exactly one spec below; see
# `#with_file_size_limit` for why the failure it injects is a kernel
# limit rather than a stub.
lib LibC
  RLIMIT_FSIZE = 1

  fun setrlimit(resource : Int, rlim : Rlimit*) : Int
end

# Run the block with any write past `bytes` failing as `EFBIG`, then put
# the limit back.
#
# This is how #223's spec produces a `.burl` write that fails *after* the
# `VACUUM INTO` has already created the file. Both alternatives were
# worse. Filling a real filesystem needs a mount and therefore root. And
# stubbing the three statements between the vacuum and the return would
# assert that the rescue runs while assuming the thing the ticket was
# actually unsure of -- that a failure there is reachable at all.
# `RLIMIT_FSIZE` is the errno a full disk and an exceeded quota both
# deliver, from the kernel, to the unmodified code path.
#
# `SIGXFSZ` has to be ignored for the duration or the process is killed
# instead of the write failing, and both the signal and the limit are
# restored on the way out -- a spec that leaked either would take the
# rest of the suite with it.
def with_file_size_limit(bytes : Int, &)
  saved = LibC::Rlimit.new
  raise "getrlimit failed" unless LibC.getrlimit(LibC::RLIMIT_FSIZE, pointerof(saved)) == 0

  limited = LibC::Rlimit.new
  limited.rlim_cur = bytes.to_u64
  limited.rlim_max = saved.rlim_max
  raise "setrlimit failed" unless LibC.setrlimit(LibC::RLIMIT_FSIZE, pointerof(limited)) == 0

  Signal::XFSZ.ignore
  begin
    yield
  ensure
    LibC.setrlimit(LibC::RLIMIT_FSIZE, pointerof(saved))
    Signal::XFSZ.reset
  end
end

# Give every checkpoint a distinct `created_at`, in insertion order (#544).
#
# `#prune_checkpoints!` keeps the **newest** row per bucket, and
# `created_at` is millisecond-resolution. Two saves inside one
# millisecond tie, and a tie is settled by `name` -- which is
# `"checkpoint:#{UUID.random.hexstring}"`. So which tree survives is a
# coin flip, and an example that needs *"the newest checkpoint survives"*
# to mean anything is asserting a timing accident.
#
# Measured on 2026-09-14, three examples, 40 runs each: **0 failures in
# 120 example-runs** normally, **31** with `synchronous=normal`, and
# **11** once the pruning window functions gained the `, name DESC`
# tiebreak the file's other orderings already had. The residue is this:
# the tiebreak makes the choice deterministic *given the rows*, and the
# rows carry random names.
#
# So the example states the ordering rather than inheriting it from how
# long a commit happens to take. Ten seconds back with 10 ms between
# rows: comfortably inside any `dense_hours` cutoff of 0, and distinct.
#
# **Not a slowdown.** #544's whole point is that these examples assert a
# timing accident; restoring the accident -- a sleep, a coarser clock --
# would be the same defect with a new date on it.
def spread_checkpoint_times(db) : Nil
  db.db.exec(<<-SQL)
    UPDATE merkle_roots
       SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now',
                                 '-' || (10.0 - rowid * 0.01) || ' seconds')
     WHERE kind = 'checkpoint'
  SQL
end
