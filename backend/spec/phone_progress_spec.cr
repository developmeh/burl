require "./spec_helper"
require "digest/sha256"
require "../src/burl/phone_engine"

# Plan 1507, PROGRESS: the pull reports how far it has got and can be
# stopped, for android-sync-running.svg (the helpers below are
# phone_sync_spec's, file-local). Original header:
# Plan 1507, SLICE DROID-PULL: the phone pulls a fork of one note from home
# over HTTP, answers in it, and syncs: send first, then pull a fresh fork
# that retires the one it held. Home is a real Serve host on loopback with
# receiving and forks on. Every example runs with HOME and XDG pointed into
# a scratch directory (`PhoneEngine.home!`), so the client's pin of home
# lands there and never in this machine's own config.

private def with_scratch_env(&)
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

private def with_home_serving(receive : Bool = true, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
    notes.create(nil, "Outside", body: "Not on the phone.")
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil,
        receive_enabled: receive, forks_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield home, host, gate, active
      ensure
        # The unreachable example closes the host itself.
        begin
          host.close
        rescue ex : Exception
          raise ex unless ex.message.try(&.includes?("already closed"))
        end
      end
    end
  end
end

private def answers_at(db : Burl::Database) : Array(String)
  q = Burl::Notes.new(db.db).all.find { |n| n.title == "Question" }.not_nil!
  BurlMd.questions(q.body).first.answers
end

private def question_id(db : Burl::Database) : Int64
  Burl::Notes.new(db.db).all.find { |n| n.title == "Question" }.not_nil!.id
end

private def digest_of(path : String) : String
  Digest::SHA256.new.file(path).final.hexstring
end

describe "Burl::PhoneEngine pull progress and cancel (plan 1507, PROGRESS)" do
  it "reports bytes received, never going back, and ends at the whole file" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        seen = [] of {Int64, Int64}
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path,
          progress: ->(got : Int64, total : Int64) { seen << {got, total}; true })
        seen.size.should be >= 2
        seen.map(&.[0]).should eq(seen.map(&.[0]).sort)
        seen.last[0].should eq(File.size(path))
        seen.map(&.[1]).uniq.should eq([File.size(path)])
      end
    end
  end

  it "stops at the first false: nothing is written where the copy goes, and the listener hears nothing more" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        calls = 0
        expect_raises(Burl::Serve::Client::Cancelled) do
          Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path,
            progress: ->(_got : Int64, _total : Int64) { calls += 1; false })
        end
        calls.should eq(1)
        File.exists?(path).should be_false
        File.exists?("#{path}.pulling").should be_false
        File.exists?("#{path}.pulling.part").should be_false
      end
    end
  end

  it "leaves the copy it already holds exactly as it was when a re-pull is stopped" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        before = digest_of(path)
        expect_raises(Burl::Serve::Client::Cancelled) do
          Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path,
            progress: ->(_got : Int64, _total : Int64) { false })
        end
        digest_of(path).should eq(before)
        File.exists?("#{path}.pulling").should be_false
      end
    end
  end

  # Send comes first (DROID-QUEUE), so a sync whose pull is stopped has
  # already taken its answers home: they are confirmed, the copy is the one
  # the sync began with, and a later sync goes through (the retire-then-
  # lost-pull case, measured 2026-11-19).
  it "stops a sync's pull after the answers are home, keeps the copy, and the next sync works" do
    with_scratch_env do |app|
      with_home_serving do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
          held = engine.held_copy_id
          expect_raises(Burl::Serve::Client::Cancelled) do
            engine.sync(host.base_url, gate.code, active.stable_id,
              progress: ->(_got : Int64, _total : Int64) { false })
          end
          engine.pending.should eq(0)
          answers_at(home).should eq(["Yes"])
          engine.held_copy_id.should eq(held)
          answers_at(engine.db).should eq(["Yes"])
          File.exists?("#{path}.pulling").should be_false

          engine.answer(question_id(engine.db), 0, 1, true)
          engine.sync(host.base_url, gate.code, active.stable_id)
          engine.pending.should eq(0)
          answers_at(home).should eq(["No"])
        ensure
          engine.close
        end
      end
    end
  end

  # Plan 247 slice B (design note 1930, "Up by diff"): the answers go
  # home as the objects of the phone's tree home's fork for it lacks.
  # Predicted: the upload is well under a quarter of the lean copy the
  # phone would have sent, and the answer lands; an older home (no sync
  # routes) gets that lean copy, and the answer lands there too.
  it "sends its answers home by diff, and as its lean copy to an older home" do
    {true, false}.each do |by_diff|
      with_scratch_env do |app|
        with_home_serving do |home, host, gate, active|
          path = File.join(app, "phone.burl")
          Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
          engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
          begin
            engine.publish(File.join(app, "pages"))
            engine.answer(question_id(engine.db), 0, 1, true)
            lean_size = with_scratch_path do |lean|
              Burl::PhoneEngine.lean_copy(engine.db, lean)
              File.size(lean)
            end
            host.sync_enabled = by_diff
            sent = engine.sync(host.base_url, gate.code, active.stable_id).sent.not_nil!
            answers_at(home).should eq(["No"])
            engine.pending.should eq(0)
            if by_diff
              sent.bytes.should be < lean_size // 4
            else
              sent.bytes.should be > lean_size // 2
            end
          ensure
            engine.close
          end
        end
      end
    end
  end
end
