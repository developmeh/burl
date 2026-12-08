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

# A busy_timeout that is a real wait (a fifth of the ordinary 5 s), for
# the control below: a scope set to it refuses no sooner than it, so a
# wait that long cannot pass for "at once". The "at once" examples no
# longer time anything (`#refused_at_once`, plan 281 LOADBOUNDS); this
# file's timed bounds -- `< 100` ms, then `< AT_ONCE_MS` with a warm-up --
# each flaked under load. Waits (`>=`) stay timed: load cannot shorten one.
AT_ONCE_MS = Burl::Database::BUSY_TIMEOUT_MS / 5

# "Refused at once", asserted without a clock (plan 281 LOADBOUNDS):
# the error is raised AND the window began at busy_timeout 0, on
# WriteTransaction's own witness (`.last_scoped_begin`). Every timed
# bound this file had flaked under box load; a write that began at 0
# cannot have waited, however loaded the machine. MUTANT: the scope's
# `with_busy_timeout(0)` removed fails every "at once" example below.
# The witness records the value asked for; that the connection really
# runs at it is the next example's, read inside the window.
private def refused_at_once(error : T.class, &) forall T
  Burl::WriteTransaction.forget_last_scoped_begin!
  expect_raises(error) { yield }
  Burl::WriteTransaction.last_scoped_begin.should eq({Fiber.current, 0})
end

private def busy_timeout(db : Burl::Database) : Int64
  db.db.using_connection { |conn| conn.scalar("PRAGMA busy_timeout").as(Int64) }
end

describe "WriteTransaction.with_busy_timeout" do
  it "runs the window at the scope's busy_timeout, read inside it" do
    # The witness above records what `apply_busy_timeout` asked for; this
    # reads what the connection really has, so a PRAGMA written wrong
    # fails here without a clock (plan 281 LOADBOUNDS).
    with_test_db do |db|
      seen = nil.as(Int64?)
      Burl::WriteTransaction.with_busy_timeout(0) do
        Burl::WriteTransaction.open(db.db) { |conn| seen = conn.scalar("PRAGMA busy_timeout").as(Int64) }
      end
      seen.should eq(0)
      busy_timeout(db).should eq(Burl::Database::BUSY_TIMEOUT_MS)
    end
  end

  it "refuses at once inside the scope on a held lock" do
    with_test_db do |db|
      holding_lock(db) do
        refused_at_once(Burl::WriteRefused) do
          Burl::WriteTransaction.with_busy_timeout(0) { Burl::WriteTransaction.open(db.db) { } }
        end
      end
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
  it "leaves the next ordinary write waiting the full busy_timeout after a refusal", tags: "busy_wait" do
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
  it "leaves another fiber's write inside the scope waiting the full busy_timeout", tags: "busy_wait" do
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
          refused_at_once(Burl::WriteRefused) { Burl::WriteTransaction.open(db.db) { } }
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
        # `.under_override` applies the scope's 0 through the same
        # `apply_busy_timeout`, so the witness covers this path too.
        holding_lock(db) do
          refused_at_once(Burl::Database::CheckpointBusy) do
            Burl::WriteTransaction.with_busy_timeout(0) { db.save }
          end
        end
      end
    end

    # MUTANT: `.under_override` without its ensure-restore leaves the
    # checkpoint's connection at 0, and this unscoped save refuses at once.
    it "leaves the next ordinary save waiting the full busy_timeout after a scoped refusal", tags: "busy_wait" do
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
        holding_lock(db) do
          refused_at_once(Burl::WriteRefused) do
            Burl::WriteTransaction.with_busy_timeout(0) { guidance.{{verb.id}}(id) }
          end
        end
      end
    end
  {% end %}

  # The CLI's case, and the control that the window is the ordinary one:
  # with no scope the write still waits busy_timeout before refusing.
  it "still waits the full busy_timeout outside any scope", tags: "busy_wait" do
    with_guided_note do |db, guidance, id|
      holding_lock(db) do
        refused_ms { guidance.stop!(id) }.should be >= Burl::Database::BUSY_TIMEOUT_MS - 200
      end
    end
  end
end

describe "Archive.archive! under a frame's refuse-at-once scope (plan 285)" do
  it "waits for the lock rather than refusing part way", tags: "busy_wait" do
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
