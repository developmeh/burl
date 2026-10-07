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

private def busy_timeout(db : Burl::Database) : Int64
  db.db.using_connection { |conn| conn.scalar("PRAGMA busy_timeout").as(Int64) }
end

describe "WriteTransaction.with_busy_timeout" do
  it "refuses at once inside the scope on a held lock" do
    with_test_db do |db|
      ms = holding_lock(db) do
        refused_ms do
          Burl::WriteTransaction.with_busy_timeout(0) { Burl::WriteTransaction.open(db.db) { } }
        end
      end
      ms.should be < 100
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
          refused_ms { Burl::WriteTransaction.open(db.db) { } }.should be < 100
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
          elapsed_ms do
            expect_raises(Burl::Database::CheckpointBusy) do
              Burl::WriteTransaction.with_busy_timeout(0) { db.save }
            end
          end
        end
        ms.should be < 100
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
          refused_ms do
            Burl::WriteTransaction.with_busy_timeout(0) { guidance.{{verb.id}}(id) }
          end
        end
        ms.should be < 100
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
