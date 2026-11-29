require "./spec_helper"
require "../src/burl/phone_engine"

# The phone compacts its own file (plan 247 slice B2, design note 1930).
# Under the diff sync the file lives on and gains home's history at every
# sync, so `PhoneEngine#compact` runs home's gate and compaction on it.
# Home is a real Serve host on loopback. Helpers are prefixed `pcs_`, since
# every backend spec shares one binary.

private def pcs_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous_process = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous_process
    end
  end
end

private def pcs_home(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "one")
    notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
    notes.create(nil, "Outside", body: "Not on the phone.")
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, host_key: Burl::Serve::HostKey.generate,
        receive_enabled: true, forks_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield home, host, gate, active
      ensure
        host.close
      end
    end
  end
end

private def pcs_question(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == "Question" }.not_nil!
end

private def pcs_answers(db : Burl::Database) : Array(String)
  BurlMd.questions(pcs_question(db).body).first.answers
end

private def pcs_body(db : Burl::Database, stable_id : String) : String
  db.db.query_one("SELECT body FROM notes WHERE stable_id = ?", stable_id, as: String)
end

# Every object a root reaches, read through `Merkle#edges_of`, so a list
# stored as a delta is resolved against its base (slice C). Raises when an
# object or a delta's base is missing.
private def pcs_read_whole!(db : Burl::Database, hash : String) : Int32
  seen = Set(String).new
  stack = [hash]
  until stack.empty?
    current = stack.pop
    next unless seen.add?(current)
    raise "#{current} is not stored" unless db.merkle.object_kind(current)
    stack.concat(db.merkle.edges_of(current))
  end
  seen.size
end

describe "Burl::PhoneEngine#compact (plan 247, slice B2)" do
  # Predicted: a compaction between two diff syncs changes nothing either
  # side sees. The phone's second answer replaces its first at home, home's
  # edit made between the syncs reaches the phone, and every root left on
  # the phone reads whole.
  it "lets both sides' edits land across a compaction between two syncs" do
    pcs_env do |app|
      pcs_home do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(pcs_question(engine.db).id, 0, 0, true)
          engine.sync(host.base_url, gate.code, active.stable_id)
          pcs_answers(home).should eq(["Yes"])
          # The fixture fired: the diff sync brought home's history.
          engine.db.db.scalar("SELECT count(*) FROM merkle_roots WHERE reason = 'synced'").as(Int64).should be > 0

          Burl::Notes.new(home.db).set_body(active.id, "one\nchanged at home")
          home.save
          engine.compact(force: true).compacted?.should be_true

          engine.answer(pcs_question(engine.db).id, 0, 1, true)
          engine.sync(host.base_url, gate.code, active.stable_id)
          engine.pending.should eq(0)
          pcs_answers(home).should eq(["No"])
          pcs_answers(engine.db).should eq(["No"])
          pcs_body(engine.db, active.stable_id).should eq("one\nchanged at home")

          engine.compact(force: true)
          engine.db.merkle.roots.each { |root| pcs_read_whole!(engine.db, root.hash) }
        ensure
          engine.close
        end
      end
    end
  end

  # The hazard this slice carries. A sync whose send reached home and whose
  # pull did not leaves the phone on the copy it had, and home's next drain
  # of that copy merges against the tree it consumed at the send. It finds
  # that tree among the roots the phone's copy names. The app compacts when
  # it leaves the screen, which can fall between the two syncs. A compaction
  # that dropped that tree would make the drain merge the changed answer
  # against the older fork root, and home would read [Yes, No]
  # (phone_progress_spec, the failure 1dce254db fixed in the upload).
  # Predicted: with home's own retention, home reads [No].
  it "keeps the root home's next drain needs when a sync's pull was cut off" do
    pcs_env do |app|
      pcs_home do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          Burl::Notes.new(home.db).set_body(active.id, "one\nchanged at home")
          home.save
          engine.sync(host.base_url, gate.code, active.stable_id)
          # The fixture fired: the diff sync brought home's history.
          engine.db.db.scalar("SELECT count(*) FROM merkle_roots WHERE reason = 'synced'").as(Int64).should be > 0

          engine.publish(File.join(app, "pages"))
          engine.answer(pcs_question(engine.db).id, 0, 0, true)
          held = engine.held_copy_id
          expect_raises(Burl::Serve::Client::Cancelled) do
            engine.sync(host.base_url, gate.code, active.stable_id,
              progress: ->(_got : Int64, _total : Int64) { false })
          end
          pcs_answers(home).should eq(["Yes"])
          # The fixture fired: the phone is still on the copy home drained.
          engine.held_copy_id.should eq(held)

          engine.compact(force: true).compacted?.should be_true
          engine.answer(pcs_question(engine.db).id, 0, 1, true)
          engine.sync(host.base_url, gate.code, active.stable_id)
          engine.pending.should eq(0)
          pcs_answers(home).should eq(["No"])
        ensure
          engine.close
        end
      end
    end
  end

  # Predicted: a copy with nothing reclaimable is left as it is: the gate
  # says "nothing to compact" and the file's bytes do not change.
  it "leaves a clean copy untouched" do
    pcs_env do |app|
      pcs_home do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.compact(force: true)
          engine.db.save
          before = File.read(path).to_slice
          outcome = engine.compact
          outcome.state.should eq(Burl::Serve::Compaction::NOTHING)
          File.read(path).to_slice.should eq(before)
        ensure
          engine.close
        end
      end
    end
  end

  # Predicted: a compaction cut off before its VACUUM is refused and leaves
  # the copy readable with its live note, and the next call compacts. Here
  # a reader holding the WAL cuts it off: the prunes and the collection
  # have run, and the VACUUM cannot take the file. A process killed or
  # frozen mid-VACUUM is the other way to be cut off, and SQLite rolls that
  # VACUUM back whole. This fixture is too small to free a page, so the
  # retry is forced and the claim is that it runs, not that it shrinks.
  it "is refused when cut off, leaves the copy readable, and compacts on the next call" do
    pcs_env do |app|
      pcs_home do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          5.times do |i|
            Burl::Notes.new(home.db).set_body(active.id, "one\nhome edit #{i}")
            home.save
            engine.sync(host.base_url, gate.code, active.stable_id)
          end
          holding_a_read_mark(path) do
            # The fixture fired: the refusal is the VACUUM's, not the gate's.
            engine.compact(force: true).state.should eq("another process is reading the file")
          end
          engine.close
          reopened = Burl::Database.open(path)
          begin
            pcs_body(reopened, active.stable_id).should eq("one\nhome edit 4")
          ensure
            reopened.close
          end
          engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
          engine.compact(force: true).compacted?.should be_true
          engine.db.needs_compaction?.should be_false
          pcs_body(engine.db, active.stable_id).should eq("one\nhome edit 4")
        ensure
          engine.close
        end
      end
    end
  end

  # Predicted: home's history roots that the phone's compaction thinned are
  # never sent back. Home records the phone as holding them, so the next
  # sync, after a home edit, brings only the new versions. Ten syncs with no
  # edit after it leave the phone's roots and edge rows as they were.
  it "never gets back a home root its compaction thinned, and ten quiet syncs change nothing" do
    pcs_env do |app|
      pcs_home do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          4.times do |i|
            Burl::Notes.new(home.db).set_body(active.id, "one\nhome edit #{i}")
            home.save
          end
          engine.sync(host.base_url, gate.code, active.stable_id)
          synced = -> { engine.db.db.query_all("SELECT name FROM merkle_roots WHERE reason = 'synced'", as: String).to_set }
          before = synced.call
          # Thinned as a week later would thin them: every checkpoint past
          # its dense window, collapsed to its bucket's newest.
          later = (Time.utc + 7.days).to_s("%Y-%m-%dT%H:%M:%S.%LZ")
          engine.db.compact!(checkpoint_dense_hours: 0, checkpoint_now: later)
          thinned = before - synced.call
          # The fixture fired: the compaction thinned some of home's roots.
          thinned.empty?.should be_false

          Burl::Notes.new(home.db).set_body(active.id, "one\nafter the thinning")
          home.save
          engine.sync(host.base_url, gate.code, active.stable_id)
          (synced.call & thinned).should be_empty
          pcs_body(engine.db, active.stable_id).should eq("one\nafter the thinning")

          roots = engine.db.db.query_all("SELECT name || ' ' || hex(hash) FROM merkle_roots ORDER BY name", as: String)
          edges = engine.db.db.scalar("SELECT count(*) FROM object_edges").as(Int64)
          10.times { engine.sync(host.base_url, gate.code, active.stable_id) }
          engine.db.db.query_all("SELECT name || ' ' || hex(hash) FROM merkle_roots ORDER BY name", as: String).should eq(roots)
          engine.db.db.scalar("SELECT count(*) FROM object_edges").as(Int64).should eq(edges)
        ensure
          engine.close
        end
      end
    end
  end

  # Slice B's bound: after a week of syncs and edits, the phone's file stays
  # within 10% of home's for the same notes. A week of hourly syncs runs in
  # seconds here, so each side's checkpoint and history roots are moved back
  # to the simulated hour they belong to, and the thinning that saves and
  # compactions do reads those times. The roots made before the week (the
  # fixture's and the first fork's) are moved to before its first hour:
  # left at the real time, they sort as the newest, and the diff sync takes
  # each note's oldest version as the delta base for the next, which the
  # store declines, so the phone keeps full lists (burl-deltaedges,
  # 2026-11-28). Home holds only the forked notes and one short note beside
  # them. Both files are compacted last, home by `#compact!` and the phone
  # by `#compact`, so the sizes compare stores, not freelists. PCS_WEEK sets
  # the hours (default 168), and the sizes print with PCS_SIZES=1.
  it "keeps the phone's file within 10% of home's after a week of syncs and edits" do
    hours = (ENV["PCS_WEEK"]? || "168").to_i
    pcs_env do |app|
      pcs_home do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        start = Time.utc
        mark = start.to_s("%Y-%m-%dT%H:%M:%S.%LZ")
        backdate = ->(db : Burl::Database, at : Time, own_only : Bool) do
          db.db.exec(<<-SQL, at.to_s("%Y-%m-%dT%H:%M:%S.%LZ"), mark)
            UPDATE merkle_roots SET created_at = ?
            WHERE created_at >= ? AND kind IN ('checkpoint', 'history')
            #{own_only ? "AND reason IS NOT 'synced'" : ""}
            SQL
        end
        before_the_week = (start - (hours + 1).hours).to_s("%Y-%m-%dT%H:%M:%S.%LZ")
        {home.db, engine.db.db}.each do |db|
          db.exec "UPDATE merkle_roots SET created_at = ? WHERE kind IN ('checkpoint', 'history')", before_the_week
        end
        begin
          engine.publish(File.join(app, "pages"))
          notes = Burl::Notes.new(home.db)
          hours.times do |hour|
            at = start - (hours - hour).hours
            notes.append_body(active.id, "home, hour #{hour}")
            home.save
            backdate.call(home, at, false)
            engine.answer(pcs_question(engine.db).id, 0, (hour // 24) % 2, true) if hour % 24 == 12
            engine.sync(host.base_url, gate.code, active.stable_id)
            backdate.call(engine.db, at + 30.minutes, true)
            engine.compact
          end
          # The fixture fired: home's history reached the phone, both sides
          # hold the same note, and the phone's answers reached home.
          engine.db.db.scalar("SELECT count(*) FROM merkle_roots WHERE reason = 'synced'").as(Int64).should be > 10
          pcs_body(engine.db, active.stable_id).should eq(pcs_body(home, active.stable_id))
          pcs_answers(home).should eq(pcs_answers(engine.db)) if hours > 12

          home.compact!
          engine.compact(force: true).compacted?.should be_true
          home_bytes = File.size(home.path)
          phone_bytes = File.size(path)
          if ENV["PCS_SIZES"]?
            STDERR.puts "PCS week of #{hours} h: home #{home_bytes} B, phone #{phone_bytes} B, " \
                        "ratio #{(phone_bytes / home_bytes).round(3)}; roots home " \
                        "#{home.db.scalar("SELECT count(*) FROM merkle_roots").as(Int64)}, phone " \
                        "#{engine.db.db.scalar("SELECT count(*) FROM merkle_roots").as(Int64)}"
          end
          phone_bytes.should be <= (home_bytes * 1.10).to_i64
        ensure
          engine.close
        end
      end
    end
  end
end
