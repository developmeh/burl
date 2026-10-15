require "./spec_helper"

# `WriteTransaction.with_busy_timeout` (plan 185's backlog, note 379): a
# write made from inside a frame refuses at once on a held lock, and the
# override is the window's alone. The pool's connections carry
# `busy_timeout=5000` from the connection URI (`Database::BUSY_TIMEOUT_MS`),
# and a connection handed back with the override would make the next
# ordinary write refuse where it should wait -- so these examples hold the
# restore on both of `.open`'s release paths, by the 5 s an ordinary write
# still takes afterwards and by the pragma's own value.
private def holding_lock(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    other.db.exec "BEGIN IMMEDIATE"
    yield
  ensure
    other.db.exec "ROLLBACK"
    other.close
  end
end

private def elapsed_ms(&) : Float64
  t = Time.instant
  yield
  (Time.instant - t).total_milliseconds
end

private def refused_ms(&) : Float64
  elapsed_ms do
    expect_raises(Burl::WriteRefused) { yield }
  end
end

# "Refuses at once" means no busy wait happened, not that the refusal was
# fast. It used to be `< 100` ms, and on 2026-10-11 it failed two
# unrelated full checks (plan 285), both in `checks.burl-coverage` and
# both on `accept!` -- the first guidance verb, the first time that
# write path runs in the suite -- at 217 and 185 ms. kcov traps the first
# execution of every line, so a first call pays for its code being new;
# the three verbs after it share that code. Measured that day on the
# lane: at load 31-57 the at-once refusals took 0.2-2.9 ms without kcov;
# under kcov at load 22, `accept!` took 3.1-8.2 ms and the others
# 0.5-1.8 ms. The magnitude in the full suite was not reproduced.
#
# So two changes, each sufficient against what was measured:
# - `refused_at_once_ms` refuses once, bounded, and times the second,
#   identical refusal, so a one-off cost of running code for the first
#   time (kcov's traps, or anything else of that kind) stays out of the
#   window.
# - The bound is set against the wait, not against how long a refusal
#   takes: under 1 s, a fifth of the ordinary 5 s window. A wait is
#   SQLite's busy handler sleeping out `busy_timeout`, so any wait of
#   1 s or more fails it however loaded the machine is (load only adds
#   time). A wait under 1 s would pass, and none exists to pass: the
#   scope's 0 and the URI's 5000 are the only values set.
# "Waits" examples (`>= BUSY_TIMEOUT_MS - 200`) are the other side: load
# cannot shorten a wait. MUTANT: `apply_busy_timeout` writing 1000 for
# the scope's ms fails every "at once" example below.
AT_ONCE_MS = Burl::Database::BUSY_TIMEOUT_MS / 5

# A refusal timed after an identical warm-up refusal (see above). The
# warm-up is bounded too, by the same 1 s (plan 285's "bounded blind
# spot", lane-285b): a wait on only the FIRST scoped refusal of a
# connection, a lazy initialisation on the write path say, was absorbed
# untimed. kcov's first-run cost, around 200 ms, is well inside it.
private def refused_at_once_ms(&) : Float64
  refused_ms { yield }.should be < AT_ONCE_MS
  refused_ms { yield }
end

private def busy_timeout(db : Burl::Database) : Int64
  db.db.using_connection { |conn| conn.scalar("PRAGMA busy_timeout").as(Int64) }
end

describe "WriteTransaction.with_busy_timeout" do
  it "refuses at once inside the scope on a held lock" do
    with_test_db do |db|
      ms = holding_lock(db) do
        refused_at_once_ms do
          Burl::WriteTransaction.with_busy_timeout(0) { Burl::WriteTransaction.open(db.db) { } }
        end
      end
      ms.should be < AT_ONCE_MS
    end
  end

  # The control for `AT_ONCE_MS`: a scope whose busy_timeout is a real
  # wait as long as the bound refuses no sooner than the bound, so an
  # "at once" example cannot pass while a wait that long happens.
  it "waits at least AT_ONCE_MS inside a scope whose busy_timeout is AT_ONCE_MS" do
    with_test_db do |db|
      ms = holding_lock(db) do
        refused_ms do
          Burl::WriteTransaction.with_busy_timeout(AT_ONCE_MS.to_i) { Burl::WriteTransaction.open(db.db) { } }
        end
      end
      ms.should be >= AT_ONCE_MS
    end
  end

  # The refusal path's restore. MUTANT: without it the second write here
  # refuses at once, as the override's did.
  it "leaves the next ordinary write waiting the full busy_timeout after a refusal" do
    with_test_db do |db|
      holding_lock(db) do
        refused_ms do
          Burl::WriteTransaction.with_busy_timeout(0) { Burl::WriteTransaction.open(db.db) { } }
        end
        refused_ms { Burl::WriteTransaction.open(db.db) { } }.should be >= Burl::Database::BUSY_TIMEOUT_MS - 200
      end
      busy_timeout(db).should eq(Burl::Database::BUSY_TIMEOUT_MS)
    end
  end

  # The scope is the opening fiber's alone (plan 285, lane-busywrites).
  # The UI runs a whole frame inside it, and the serve host's opt-in
  # POST /receive writes from a fiber of its own; a fiber that gets a
  # turn while the frame's scope is open must still wait. MUTANT: a
  # class-wide override makes the other fiber refuse at once.
  it "leaves another fiber's write inside the scope waiting the full busy_timeout" do
    with_test_db do |db|
      holding_lock(db) do
        waited = Channel(Float64).new
        Burl::WriteTransaction.with_busy_timeout(0) do
          spawn do
            ms = elapsed_ms do
              Burl::WriteTransaction.open(db.db) { }
            rescue Burl::WriteRefused
            end
            waited.send(ms)
          end
          waited.receive.should be >= Burl::Database::BUSY_TIMEOUT_MS - 200
          refused_at_once_ms { Burl::WriteTransaction.open(db.db) { } }.should be < AT_ONCE_MS
        end
      end
      busy_timeout(db).should eq(Burl::Database::BUSY_TIMEOUT_MS)
    end
  end

  # The commit path's restore. MUTANT: without it the connection goes back
  # to the pool at 0.
  it "puts the connection's own busy_timeout back after a committed window" do
    with_test_db do |db|
      Burl::WriteTransaction.with_busy_timeout(0) do
        Burl::WriteTransaction.open(db.db) { |conn| conn.exec "INSERT OR IGNORE INTO dictionary (word) VALUES ('busyfreeze')" }
      end
      busy_timeout(db).should eq(Burl::Database::BUSY_TIMEOUT_MS)
    end
  end

  it "restores an outer scope's override when an inner one ends" do
    with_test_db do |db|
      Burl::WriteTransaction.with_busy_timeout(7) do
        Burl::WriteTransaction.with_busy_timeout(0) { }
        Burl::WriteTransaction.open(db.db) { |conn| conn.scalar("PRAGMA busy_timeout").as(Int64).should eq(7) }
      end
      busy_timeout(db).should eq(Burl::Database::BUSY_TIMEOUT_MS)
    end
  end

  # Plan 285 (lane-autosavefreeze): `Database#save`'s WAL checkpoint waits
  # on the busy handler outside `.open`, so the scope reaches it through
  # `.under_override` on the checkpoint's own checked-out connection.
  # Measured before: 5005 ms inside `with_busy_timeout(0)`.
  describe "Database#save's checkpoint" do
    it "refuses at once inside the scope on a held lock" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "N", body: "one")
        db.save
        notes.set_body(note.id, "one two")
        ms = holding_lock(db) do
          # Warmed up first, and that bounded too, as `refused_at_once_ms` does.
          elapsed_ms do
            expect_raises(Burl::Database::CheckpointBusy) do
              Burl::WriteTransaction.with_busy_timeout(0) { db.save }
            end
          end.should be < AT_ONCE_MS
          elapsed_ms do
            expect_raises(Burl::Database::CheckpointBusy) do
              Burl::WriteTransaction.with_busy_timeout(0) { db.save }
            end
          end
        end
        ms.should be < AT_ONCE_MS
      end
    end

    # MUTANT: `.under_override` without its ensure-restore leaves the
    # checkpoint's connection at 0, and this unscoped save refuses at once.
    it "leaves the next ordinary save waiting the full busy_timeout after a scoped refusal" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "N", body: "one")
        db.save
        notes.set_body(note.id, "one two")
        holding_lock(db) do
          expect_raises(Burl::Database::CheckpointBusy) do
            Burl::WriteTransaction.with_busy_timeout(0) { db.save }
          end
          ms = elapsed_ms do
            expect_raises(Burl::Database::CheckpointBusy) { db.save }
          end
          ms.should be >= Burl::Database::BUSY_TIMEOUT_MS - 200
        end
        busy_timeout(db).should eq(Burl::Database::BUSY_TIMEOUT_MS)
      end
    end
  end
end

# Guidance's acceptance and stop rows were bare autocommit statements on
# the pool, so no `WriteTransaction` scope reached them: under a held
# lock they waited the full busy_timeout whatever the caller asked. The
# UI reaches `accept!` (app_guidance.cr's accept gesture); the CLI
# reaches all four. Plan 285, lane-busywrites (coordinator, 2026-10-07):
# each is one statement in one `WriteTransaction.open` window, so a
# frame's scope refuses it at once and the CLI, with no scope, still
# waits.
private def with_guided_note(&)
  with_test_db do |db|
    note = Burl::Notes.new(db.db).create(nil, "Guided", "body")
    guidance = Burl::Guidance.new(db.db)
    guidance.set(note.id, ["a rule"])
    yield db, guidance, note.id
  end
end

describe "Guidance's acceptance and stop writes under a held lock (plan 285)" do
  {% for verb in %w(accept! unaccept! stop! unstop!) %}
    it "refuses {{verb.id}} at once inside a scope" do
      with_guided_note do |db, guidance, id|
        ms = holding_lock(db) do
          refused_at_once_ms do
            Burl::WriteTransaction.with_busy_timeout(0) { guidance.{{verb.id}}(id) }
          end
        end
        ms.should be < AT_ONCE_MS
      end
    end
  {% end %}

  # The CLI's case, and the control that the window is the ordinary one:
  # with no scope the write still waits busy_timeout before refusing.
  it "still waits the full busy_timeout outside any scope" do
    with_guided_note do |db, guidance, id|
      holding_lock(db) do
        refused_ms { guidance.stop!(id) }.should be >= Burl::Database::BUSY_TIMEOUT_MS - 200
      end
    end
  end
end

describe "Archive.archive! under a frame's refuse-at-once scope (plan 285)" do
  it "waits for the lock rather than refusing part way" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Done with", "body")
      notes.archive_section!
      ms = holding_lock(db) do
        elapsed_ms do
          Burl::WriteTransaction.with_busy_timeout(0) { Burl::Archive.archive!(notes, note.id) }
        rescue SQLite3::Exception
        end
      end
      ms.should be >= Burl::Database::BUSY_TIMEOUT_MS - 200
    end
  end
end
