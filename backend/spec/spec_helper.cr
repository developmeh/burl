require "spec"
require "file_utils"
require "../src/burl"
require "./support/store"
require "./support/busy"
require "./support/todo_lines"
require "./support/on_channel"

# Installs `Burl::WriteAudit`'s hook on every database this suite opens
# (ticket #322). Installing is not asserting: nothing is recorded until
# something calls `Burl::WriteAudit.watching`, and `write_audit_spec.cr`
# is what does. It is here rather than there because the hook goes on a
# connection when the pool builds it, which is long before the example
# that wants to watch runs.
Burl::WriteAudit.enabled = true

# A sharded run (nix/spec-shards.sh, plan 281 SPECSHARD) hands each
# process `SPEC_SPLIT=i%N`, which the runner has already read by the time
# the suite starts. Ten examples start this same binary again to run one
# example (`-e`) in a child; a child that inherited the split would apply
# it to its one-example list and, in every shard but the first, run
# nothing. Measured: identity_atomic_spec's strace witness, at 8 shards,
# found no temporary in its trace. So the split stops at this process.
Spec.before_suite { ENV.delete("SPEC_SPLIT") }

# Puts the environment and `Burl::Attribution`'s process-wide writer,
# identity and device signer back after every example, and forgets the device
# id, which may have been read under the example's own config folder. Every
# backend spec file runs in one binary, so whatever one example sets is otherwise still
# set in the files after it. `PhoneEngine.open` sets HOME, the XDG
# directories, BURL_HOSTNAME and the writer for good, as it must on the
# phone, and a file that called it without undoing all of that made 13
# examples in identity_schema_spec and annotations_mcp_spec fail when they
# ran after it (RESULTS 2083; `process_state_spec.cr`).
# `process_state_spec.cr` runs a block through it, to see what it puts back
# without needing another example to have run.
def restoring_process_state(&)
  env = ENV.to_h
  process = Burl::Attribution.process
  identity = Burl::Attribution.identity
  device_signer = Burl::Attribution.device_signer
  accept_keys = Burl::AcceptSignature.keys
  begin
    yield
  ensure
    ENV.keys.each { |var| ENV.delete(var) unless env.has_key?(var) }
    env.each { |var, value| ENV[var] = value unless ENV[var]? == value }
    Burl::Attribution.process = process
    Burl::Attribution.identity = identity
    Burl::Attribution.device_signer = device_signer
    Burl::AcceptSignature.keys = accept_keys
    Burl::DeviceId.reset!
  end
end

Spec.around_each do |example|
  restoring_process_state { example.run }
end

# The host key an accept is signed with (`Burl::AcceptSignature`) is the
# suite's own, in a folder of its own, so no example reads or makes one in
# the config folder of whoever runs the suite. An example that needs a
# computer with another key, or with none, sets its own and the hook above
# puts this one back.
SPEC_ACCEPT_KEYS = Burl::AcceptSignature::FileKeys.new(
  File.join(File.tempname("bk").tap { |dir| Dir.mkdir_p(dir) }, "serve_host_key_ed25519"))
Burl::AcceptSignature.keys = SPEC_ACCEPT_KEYS

# A press of this computer's for `note_stable_id`, written as
# `Guidance#accept!` writes one, for an example that needs a press naming
# a hash or a counter no accept would give it.
def spec_press!(db : Burl::Database, note_stable_id : String, hash : Bytes, at_counter : Int64? = nil,
                device : String = Burl::DeviceId.current) : Nil
  notebook = db.db.query_one("SELECT id FROM notebook_identity", as: String)
  at = Burl::AcceptSignature.now
  signature = Burl::AcceptSignature.sign(Burl::Guidance.press_claim(notebook, note_stable_id, hash, at_counter, device, at))
  db.db.exec("INSERT OR REPLACE INTO guidance_acceptance (note_stable_id, device, guidance_hash, accepted_at, at_counter, signature) " \
             "VALUES (?, ?, ?, ?, ?, ?)", note_stable_id, device, hash, at, at_counter, signature)
end

# Signs `device`'s recipe accepts as they stand, as `Recipe::Acceptance#accept!`
# signs one, for an example that has to give a row a time, a reach or a
# hash that no accept would.
def spec_sign_recipe_accepts!(db : Burl::Database, device : String = Burl::DeviceId.current) : Nil
  notebook = db.db.query_one("SELECT id FROM notebook_identity", as: String)
  rows = db.db.query_all("SELECT note_stable_id, recipe_hash, reach, accepted_at FROM recipe_acceptance " \
                         "WHERE device = ? AND substr(note_stable_id, 1, 5) != 'line:'", device, as: {String, Bytes, String?, String})
  rows.each do |stable, hash, reach, at|
    signature = Burl::AcceptSignature.sign(Burl::Recipe::Acceptance.claim(notebook, stable, hash, reach, device, at))
    db.db.exec("UPDATE recipe_acceptance SET signature = ? WHERE note_stable_id = ? AND device = ?", signature, stable, device)
  end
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

# `v2_note_body` and `plant_v2_note_tree` lived here (#387, #479) so two
# suites could build a `burl-note-v2` object the current serialiser
# cannot write: `merkle_spec` to prove the reader accepted it, and
# `history_spec` to prove a revert to a tree containing one succeeded.
#
# **Both are gone with #542, and that is a disposition rather than a
# tidy-up.** Migration 21 clears the object store and rebuilds the live
# tree, so a migrated file holds no v2, v3 or v4 object, and
# `.parse_note` reads exactly one tag again. A fixture that plants bytes
# no reader accepts can only assert that they are refused -- which
# `merkle_spec`'s "refuses every superseded note tag, v6 included" does
# directly, off the current serialiser, without a frozen copy of a dead
# format to maintain.
#
# What went with them is named where it was asserted, not only here:
# `Merkle#restated`'s non-identity arm and `history_spec`'s
# "reverts to a tree recorded in a superseded serialisation". See
# `Merkle#restated`'s header for why the method stays.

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
#
# Since plan 281's time-ordered names (`Merkle.checkpoint_name`, Paul
# 2026-11-19), a tie no longer settles at random: the name orders by when
# the checkpoint was made, and checkpoint_names_spec pins that. The
# examples that call this keep it as their premise, stated, and as a
# control that the order holds with distinct times too.
def spread_checkpoint_times(db) : Nil
  db.db.exec(<<-SQL)
    UPDATE merkle_roots
       SET created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now',
                                 '-' || (10.0 - rowid * 0.01) || ' seconds')
     WHERE kind = 'checkpoint'
  SQL
end

# --- #542: hashes are 32-byte BLOBs in SQL and 64 hex characters in
# Crystal -----------------------------------------------------------
#
# Every hash column in the seven tables decision 1 names is `BLOB` now,
# so a spec that reaches past `Merkle` into SQL has to say which
# representation it means. These two are the spec-side half of
# `Merkle.bin`/`Merkle.hex`, and they exist so that a spec reads the
# same way it did before rather than sprouting `.hexstring` at forty
# call sites.
#
# **The direction that matters is `bin`.** A hash bound as a `String`
# into a comparison against a BLOB column does not raise -- it matches
# nothing, and reads exactly like an honest empty result. A spec that
# looks something up by hash and gets nil is the shape to distrust.
def hash_bin(hash : String) : Bytes
  Burl::Merkle.bin(hash)
end

def hash_hex(bytes : Bytes) : String
  Burl::Merkle.hex(bytes)
end

def hash_hex?(bytes : Bytes?) : String?
  Burl::Merkle.hex?(bytes)
end

# The inodes behind this process's open descriptors.
def open_inodes : Array(UInt64)
  Dir.children("/proc/self/fd").compact_map do |fd|
    LibC.stat("/proc/self/fd/#{fd}", out stat).zero? ? stat.st_ino.to_u64 : nil
  end
end

# What used to be the held-files registry bug's production shape (plan
# 285 backlog): renames another notebook onto `db`'s path and asks the
# pool to grow. The new connection would land on the replacement, and
# crystal-db could then close the first, freeing the original's inode
# while the key still named it. The held-key step now refuses that
# connection (BUG note 666's backlog), so the pool keeps its one
# connection on the original and the inode stays open. Returns the
# original's device and inode after asserting all of that.
#
# Callers ask about the key directly (`Database.held_key?`,
# `Instance.holder_of?`) rather than waiting for the kernel to give an
# inode to a new file: whether it does is up to the allocator, and a
# hunt for it failed a full check (no reuse in 4000 tries, 2026-10-17).
def replace_and_refuse_a_new_connection(db : Burl::Database) : {UInt64, UInt64}
  original = Burl::Database.file_key(db.path).not_nil!
  other = "#{db.path}.other"
  Burl::Database.create(other).close
  File.rename(other, db.path)
  held = db.db.pool.checkout
  begin
    expect_raises(Burl::ReplacedRefused) { db.db.pool.checkout }
  ensure
    db.db.pool.release(held)
  end
  db.db.pool.stats.open_connections.should eq(1)
  open_inodes.should contain(original[1])
  original
end

# The account's site (#416, plan 284) is the real `~/.cache/burl/locks` on
# a laptop, where a person's running burl binds its handoff socket. A spec
# that offers a request to "the most recent burl" reads that directory,
# so every spec gets its own account home instead: nothing here can reach
# a burl somebody is using. A spec that wants another sets and restores
# it (`lock_site_spec.cr`).
#
# Inherited by a child process the spec starts (`concurrency_spec.cr`
# re-runs this binary as the second writer): a fresh home per process
# would put the two writers' locks in two places, which is #416 itself.
Burl::Paths.account_home_override = (ENV["BURL_SPEC_ACCOUNT_HOME"] ||= File.tempname("bh").tap { |home| Dir.mkdir_p(home) })

# The same for the environment's cache (plan 284, the lock-file backlog):
# every `Database#save` takes its locks under `XDG_CACHE_HOME`, and with
# none set a spec run on a laptop locked every temporary notebook under
# the person's real `~/.cache/burl/locks` and left the file there -- over
# 900,000 of them by 2026-11-20, about half a million in September alone.
# A run now gets a cache of its own. A spec that sets another, or deletes
# it to read the default, restores this one afterwards
# (`spec_cache_spec.cr` checks it is in place).
# Inherited by a child process for the same reason as the account home.
ENV["XDG_CACHE_HOME"] = (ENV["BURL_SPEC_CACHE"] ||= File.tempname("bc").tap { |cache| Dir.mkdir_p(cache) })

# ADR-0067, HV1: every create and save keeps its version in the note log
# for 30 days, and one a day after that. A spec about what collection,
# compaction frees, rather than about the log, lets
# those versions go first, as their aging out would.
def release_note_log!(db : Burl::Database) : Nil
  db.db.exec "UPDATE note_log SET version = NULL"
end

# Pairing's word check, typed for the person (plan 2583, PF8): the word
# they would read off home's own screen is the one at `home.position` of
# home's five.
def spec_checked(home : Burl::Serve::Client::PairHome) : Burl::Serve::Client::Confirmed
  home.confirm(Burl::Identity::Words.list(home.fingerprint).not_nil![home.position]).not_nil!
end

# Meets home with `code`, types its word and sends the request.
def spec_pair_request(base_url : String, code : String, signer : Burl::Identity::Signs) : Burl::Serve::Client::PairTicket
  Burl::Serve::Client.pair_request(base_url, signer, spec_checked(Burl::Serve::Client.pair_home(base_url, code, met: OnChannel.met(base_url))))
end

# The phone's Pair with the word typed: meets home, then sends.
def spec_phone_pair_ask(base_url : String, code : String, signer : Burl::Identity::Signs) : Burl::PhoneEngine::PairAsking
  checking = Burl::PhoneEngine.pair_meet(base_url, code)
  home = checking.home
  Burl::PhoneEngine.pair_send(checking, Burl::Identity::Words.list(home.fingerprint).not_nil![home.position], signer).not_nil!
end

# Signs `host`'s key as `signer`, its home's root, as "Sign this computer's
# key" does: a pairing and a paired device need it (plan 2622, CH6).
def spec_sign_key!(host : Burl::Serve::Host, signer : Burl::Identity::Signs, made_at : Int64 = Time.utc.to_unix) : Nil
  host.host_statement = Burl::Serve::HostStatement::Held.new(signer.root.fingerprint,
    Burl::Serve::HostStatement.make(signer, host.host_key.pair, made_at))
end

# The request an add's Connect would go on to send, with the word typed;
# nil when Connect found nothing to check.
def spec_phone_send(connected : Burl::PhoneEngine::Connected, signer : Burl::Identity::Signs) : Burl::PhoneEngine::PairAsking?
  checking = connected.checking || return nil
  home = checking.home
  Burl::PhoneEngine.pair_send(checking, Burl::Identity::Words.list(home.fingerprint).not_nil![home.position], signer)
end

# What an archive did to a note in a build up to 1.85: its unreachable
# versions deleted at once, its surviving deltas rewritten first. Files
# written by those builds can still hold an older tree that names a version
# it deleted. Answers how many objects went.
def squash_as_1_85(db : Burl::Database, stable_id : String) : Int32
  reached = -> { db.db.query_all("#{Burl::Merkle::REACHABLE_CTE} SELECT hash FROM reachable", as: Bytes).map(&.hexstring).to_set }
  mine = db.merkle.note_object_hashes(stable_id).to_set
  Burl::EdgeLists.flatten!(db.db, only: reached.call.select { |hash| mine.includes?(hash) }.map(&.hexbytes))
  kept = reached.call
  gone = mine.reject { |hash| kept.includes?(hash) }
  db.db.exec "INSERT INTO object_delete_allowed DEFAULT VALUES"
  gone.each { |hash| db.db.exec "DELETE FROM objects WHERE hash = ?", hash.hexbytes }
  db.db.exec "DELETE FROM object_delete_allowed"
  gone.size
end
