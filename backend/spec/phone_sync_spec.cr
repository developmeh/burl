require "./spec_helper"
require "../src/burl/phone_engine"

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

# `host_key`: a second home on 127.0.0.1 must offer the first one's key, or
# the client's pin refuses it before anything else is asked (the same
# machine serving another notebook, as a router does).
private def with_home_serving(receive : Bool = true, host_key : Burl::Serve::HostKey = Burl::Serve::HostKey.generate, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
    notes.create(nil, "Outside", body: "Not on the phone.")
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, host_key: host_key,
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

describe "Burl::PhoneEngine pulling from home (plan 1507, DROID-PULL)" do
  it "pulls a fork, answers in it, and a sync sends the answer home and retires the old fork" do
    with_scratch_env do |app|
      with_home_serving do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        first = Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.held_copy_id.should eq(first.copy_id)
          titles = Burl::Notes.new(engine.db.db).all.map(&.title)
          titles.should contain("Question")
          titles.should_not contain("Outside")

          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)

          synced = engine.sync(host.base_url, gate.code, active.stable_id)
          synced.sent.not_nil!.conflict_count.should eq(0)
          # The first fork is retired by the NEXT pull, never by the one
          # that replaces it (v1.76.0's stranding): home holds both for now.
          synced.forked.not_nil!.retired.should be_nil
          engine.held_copy_id.should eq(synced.forked.not_nil!.copy_id)

          answers_at(home).should eq(["Yes"])
          answers_at(engine.db).should eq(["Yes"]) # the fresh fork carries it back
          home.db.scalar("SELECT count(*) FROM published_copies").as(Int64).should eq(2)

          # Home changes the part, so this sync pulls (F5-B keeps a current
          # copy and pulls nothing), and that pull retires the first fork.
          Burl::Notes.new(home.db).set_body(active.id, "Changed at home.")
          again = engine.sync(host.base_url, gate.code, active.stable_id)
          again.forked.not_nil!.retired.should eq("#{first.copy_id} forgotten")
          home.db.scalar("SELECT count(*) FROM published_copies").as(Int64).should eq(2)
        ensure
          engine.close
        end
      end
    end
  end

  it "pins home on the first pull, inside the app's own config" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, File.join(app, "phone.burl"))
        known = File.join(app, "config", "burl", "known_hosts")
        File.exists?(known).should be_true
        File.read(known).should contain("127.0.0.1")
      end
    end
  end

  it "keeps the copy and its answer when home cannot be reached, and pulls nothing" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          held = engine.held_copy_id
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
          host.close
          expect_raises(Burl::Serve::Client::Error) do
            engine.sync(host.base_url, gate.code, active.stable_id)
          end
          engine.held_copy_id.should eq(held)
          answers_at(engine.db).should eq(["Yes"])
          File.exists?("#{path}.pulling").should be_false
        ensure
          engine.close
        end
      end
    end
  end

  # REVIEW 1578 Q4: the picker's list, from the home just pinned.
  it "offers home's titles and counts, from the key it pins" do
    with_scratch_env do |_app|
      with_home_serving do |_home, host, gate, active|
        offer = Burl::PhoneEngine.offer(host.base_url, gate.code)
        offer.fingerprint.should eq(host.host_key.pair.fingerprint)
        offer.titles.map { |t| {t.id, t.title, t.count} }.first.should eq({active.stable_id, "Active", 2})
        offer.titles.map(&.title).should eq(["Active", "Question", "Outside"])
        Burl::Serve::KnownHosts.check!(host.base_url, offer.fingerprint, Burl::Serve::KnownHosts.path)
          .should eq(Burl::Serve::KnownHosts::Verdict::Matched)
      end
    end
  end

  # REVIEW 2026 item 4 (Paul: A): the phone's pick screen shows the host
  # key's five words, and home's Serve panel shows the same ones under
  # `host`, so the two can be compared word for word.
  it "offers the pinned host key's five words, the ones home's Serve panel shows" do
    with_scratch_env do |_app|
      with_home_serving do |_home, host, gate, _active|
        offer = Burl::PhoneEngine.offer(host.base_url, gate.code)
        words = Burl::Identity::Words.for(host.host_key.pair.fingerprint)
        words.should_not be_nil
        offer.words.should eq(words)
      end
    end
  end

  it "offers no words for a fingerprint Words cannot read, so the phone falls back" do
    Burl::PhoneEngine::Offer.new("SHA256:short", [] of Burl::Serve::Client::Title).words.should be_nil
  end

  it "refuses titles proved by a key other than the one it pinned" do
    with_scratch_env do |_app|
      with_home_serving do |_home, host, gate, _active|
        other = Burl::Serve::HostKey.generate
        stranger = Burl::Serve::Client::Identity.new(other.key, other.fingerprint)
        expect_raises(Burl::Serve::Client::Unverified) do
          Burl::Serve::Client.titles(host.base_url, gate.code, stranger)
        end
      end
    end
  end
end

# Plan 1507, SLICE DROID-QUEUE: answers wait on the phone until home says it
# merged them, every sync sends first, and no pull replaces a copy while an
# answer waits (Paul, REVIEW 1512 item 4). Two answers here are Yes, then
# No: a {single} question changes its choice, and each tap is one write.
describe "Burl::PhoneEngine keeping answers home has not confirmed (plan 1507, DROID-QUEUE)" do
  it "counts nothing waiting in a copy it has just pulled" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        Burl::PhoneEngine.pending_at(path).should eq(0)
        File.exists?("#{path}#{Burl::PhoneEngine::QUEUE_SUFFIX}").should be_true
      end
    end
  end

  it "keeps two answers waiting through an unreachable sync and a restart" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
          engine.answer(question_id(engine.db), 0, 1, true)
          engine.pending.should eq(2)
          host.close
          expect_raises(Burl::Serve::Client::Error) do
            engine.sync(host.base_url, gate.code, active.stable_id)
          end
          engine.pending.should eq(2)
        ensure
          engine.close
        end
        # The app force-closed and opened again.
        reopened = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          reopened.pending.should eq(2)
          answers_at(reopened.db).should eq(["No"])
        ensure
          reopened.close
        end
      end
    end
  end

  # Home is reached and then turns the send away (receiving is off here),
  # so the failure comes after the phone has identified home, at the step
  # the confirmation must follow (mutant: confirming before the send).
  it "keeps the answers waiting when home turns the send away" do
    with_scratch_env do |app|
      with_home_serving(receive: false) do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
          expect_raises(Burl::Serve::Client::Error) do
            engine.sync(host.base_url, gate.code, active.stable_id)
          end
          engine.pending.should eq(1)
          answers_at(engine.db).should eq(["Yes"])
        ensure
          engine.close
        end
      end
    end
  end

  # FIX F1 (desk test 1639): Cancel stops a sync during its send, not only
  # during the pull. The hook is asked as the body goes out; answering
  # false raises Cancelled, home merges nothing, the answer still waits,
  # and nothing is pulled. The control is the same sync with a hook that
  # always goes on, which merges the answer: so the hook is really asked
  # during the send, and the cancel, not the hook, is what stops it.
  it "stops during the send when the sending hook says so, and the answer still waits" do
    with_scratch_env do |app|
      with_home_serving do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
          asked = 0
          pulled = 0
          ex = expect_raises(Burl::Serve::Client::Cancelled) do
            engine.sync(host.base_url, gate.code, active.stable_id,
              progress: ->(_got : Int64, _total : Int64) { pulled += 1; true },
              sending: ->(_done : Int64, _total : Int64) { asked += 1; false })
          end
          ex.message.should eq(Burl::PhoneEngine::SEND_CANCELLED)
          asked.should eq(1)
          pulled.should eq(0)
          engine.pending.should eq(1)
          answers_at(home).should be_empty
          answers_at(engine.db).should eq(["Yes"])

          sent = 0
          engine.sync(host.base_url, gate.code, active.stable_id,
            sending: ->(done : Int64, total : Int64) { sent = done; done <= total })
          sent.should be > 0
          engine.pending.should eq(0)
          answers_at(home).should eq(["Yes"])
        ensure
          engine.close
        end
      end
    end
  end

  it "confirms the answers once home has merged them, and counts none after the sync" do
    with_scratch_env do |app|
      with_home_serving do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
          engine.answer(question_id(engine.db), 0, 1, true)
          synced = engine.sync(host.base_url, gate.code, active.stable_id)
          synced.answers.should eq(2)
          synced.sent.not_nil!.conflict_count.should eq(0)
          engine.pending.should eq(0)
          answers_at(home).should eq(["No"])
          answers_at(engine.db).should eq(["No"])
        ensure
          engine.close
        end
      end
    end
  end

  it "refuses a pull while an answer waits, and the answer stays in the copy" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
        ensure
          engine.close
        end
        expect_raises(Burl::PhoneEngine::Waiting, "1 answer waits on this phone") do
          Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        end
        kept = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          answers_at(kept.db).should eq(["Yes"])
          kept.pending.should eq(1)
        ensure
          kept.close
        end
      end
    end
  end

  # The guard itself, reached past pull_first's early check: every path that
  # replaces a copy goes through `replace!`, so this is the line the rule
  # rests on (mutant: rule:pullguard).
  it "will not move a fresh fork over a copy whose answer waits" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
        ensure
          engine.close
        end
        fresh = "#{path}.pulling"
        Burl::Serve::Client.fork(host.base_url, gate.code, active.stable_id, fresh)
        expect_raises(Burl::PhoneEngine::Waiting) do
          Burl::PhoneEngine.replace!(fresh, path)
        end
        File.exists?(fresh).should be_false
        kept = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          answers_at(kept.db).should eq(["Yes"])
        ensure
          kept.close
        end
      end
    end
  end

  it "counts this phone's writes as waiting in a copy with no baseline beside it" do
    with_scratch_env do |app|
      with_home_serving do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        File.delete("#{path}#{Burl::PhoneEngine::QUEUE_SUFFIX}")
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.pending.should eq(0)
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
          engine.pending.should eq(1)
        ensure
          engine.close
        end
      end
    end
  end
end

private def served_forks(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM merkle_roots WHERE name LIKE 'fork:%' AND reason = :r",
    Burl::Fork::SERVED_REASON).as(Int64)
end

# Plan 1507, F5-A (Paul on 1643: "A now, then B once measured"; F8 folded
# in). A sync asks home first: `/roots` before any upload, so a copy that
# shares no history is refused in a second rather than after its whole
# upload (83 MB and 27 s at the desk, 1639); a copy with nothing waiting
# sends nothing and retires its fork by its root; and a home that says it
# takes nothing back is refused before any byte when answers wait. Each
# example counts the send hook's calls, the probe for "nothing was sent".
describe "Burl::PhoneEngine asking home first (plan 1507, F5-A)" do
  # Each sync retires, by its root, the copy the sync before it replaced
  # (never the held one; v1.76.0's stranding), so home holds at most two.
  it "sends nothing when nothing waits, and still retires the fork it replaced" do
    with_scratch_env do |app|
      with_home_serving do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          replaced = nil.as(String?)
          3.times do |round|
            # Home changes the part, so the copy is not current (F5-B would
            # keep it) and a fork is pulled, which is when retire must work.
            Burl::Notes.new(home.db).set_body(active.id, "The subtree the phone holds, round #{round}.")
            held = engine.held_copy_id.not_nil!
            sends = 0
            synced = engine.sync(host.base_url, gate.code, active.stable_id,
              sending: ->(_done : Int64, _total : Int64) { sends += 1; true })
            sends.should eq(0)
            synced.sent.should be_nil
            synced.forked.not_nil!.retired.should eq(replaced.try { |id| "#{id} forgotten" })
            served_forks(home).should be <= 2
            replaced = held
          end
          # The control: with an answer waiting the copy is sent, and the
          # sending hook is the probe that sees it.
          engine.answer(question_id(engine.db), 0, 0, true)
          sends = 0
          engine.sync(host.base_url, gate.code, active.stable_id,
            sending: ->(_done : Int64, _total : Int64) { sends += 1; true })
          sends.should be > 0
          answers_at(home).should eq(["Yes"])
          served_forks(home).should be <= 2
        ensure
          engine.close
        end
      end
    end
  end

  it "refuses a copy with no history in common with home before sending anything" do
    with_scratch_env do |app|
      with_home_serving do |_first, first_host, first_gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(first_host.base_url, first_gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
          with_home_serving(host_key: first_host.host_key) do |other, other_host, other_gate, other_active|
            sends = 0
            ex = expect_raises(Burl::Serve::Client::Refused) do
              engine.sync(other_host.base_url, other_gate.code, other_active.stable_id,
                sending: ->(_done : Int64, _total : Int64) { sends += 1; true })
            end
            ex.refusal.should eq("no-common-root")
            ex.message.not_nil!.should contain("Nothing was sent")
            sends.should eq(0)
            answers_at(other).should be_empty
          end
          engine.pending.should eq(1)
        ensure
          engine.close
        end
      end
    end
  end

  it "refuses as receive-off before any byte when answers wait and home takes none back" do
    with_scratch_env do |app|
      with_home_serving(receive: false) do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.answer(question_id(engine.db), 0, 0, true)
          sends = 0
          ex = expect_raises(Burl::Serve::Client::Refused) do
            engine.sync(host.base_url, gate.code, active.stable_id,
              sending: ->(_done : Int64, _total : Int64) { sends += 1; true })
          end
          ex.refusal.should eq("receive-off")
          sends.should eq(0)
          engine.pending.should eq(1)
          answers_at(home).should be_empty
        ensure
          engine.close
        end
      end
    end
  end
end

# Released v1.76.0, Paul's live home log (2026-11-22 01:54): a sync with
# nothing to send retired the fork the phone HELD in the same /fork request
# that built the next one, before its body was delivered. The download
# broke, the phone kept its copy, and home had already forgotten that
# copy's pin: the one tree they shared. The next sync's ask-first found no
# common root, and the phone asked Paul for a fresh copy. The phone now
# retires the copy it replaced on its previous pull, never the one it
# holds, so a pull that breaks leaves the held copy syncable. Here a pull
# hook that says stop is the broken download.
describe "Burl::PhoneEngine keeping its copy syncable when a pull breaks (v1.76.0 stranding)" do
  # The phone said "Nothing was sent." whenever a sync failed, and the answers
  # go up before the pull (plan 1507, BUG FORKREASON).
  it "says what had gone up when the sync fails after it, and nothing when nothing had" do
    with_scratch_env do |app|
      with_home_serving do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        stop = ->(_got : Int64, _total : Int64) { false }
        begin
          engine.publish(File.join(app, "pages"))
          Burl::Notes.new(home.db).set_body(active.id, "Changed at home, step 1.")
          expect_raises(Burl::Serve::Client::Cancelled) { engine.sync(host.base_url, gate.code, active.stable_id, progress: stop) }
          engine.sent_answers.should be_nil

          engine.answer(question_id(engine.db), 0, 0, true)
          expect_raises(Burl::Serve::Client::Cancelled) { engine.sync(host.base_url, gate.code, active.stable_id, progress: stop) }
          engine.sent_answers.should eq(1)
          engine.pending.should eq(0)
          answers_at(home).should eq(["Yes"])

          # The next failure starts afresh.
          expect_raises(Burl::Serve::Client::Cancelled) { engine.sync(host.base_url, gate.code, active.stable_id, progress: stop) }
          engine.sent_answers.should be_nil

          # A send that stops part-way has sent nothing.
          engine.answer(question_id(engine.db), 0, 1, true)
          expect_raises(Burl::Serve::Client::Cancelled) { engine.sync(host.base_url, gate.code, active.stable_id, sending: stop) }
          engine.sent_answers.should be_nil
        ensure
          engine.close
        end
      end
    end
  end

  it "syncs again after an empty sync's pull breaks, and retires each replaced copy a sync later" do
    with_scratch_env do |app|
      with_home_serving do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        first = Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          Burl::Notes.new(home.db).set_body(active.id, "Changed at home, step 1.") # so this sync pulls (F5-B)
          # A good sync replaces the first copy; nothing is retired yet.
          engine.sync(host.base_url, gate.code, active.stable_id)
          held = engine.held_copy_id.not_nil!
          held.should_not eq(first.copy_id)

          Burl::Notes.new(home.db).set_body(active.id, "Changed at home, step 2.") # so this sync pulls (F5-B)
          # The empty sync whose download breaks: the held copy must survive it.
          expect_raises(Burl::Serve::Client::Cancelled) do
            engine.sync(host.base_url, gate.code, active.stable_id,
              progress: ->(_got : Int64, _total : Int64) { false })
          end
          engine.held_copy_id.should eq(held)

          Burl::Notes.new(home.db).set_body(active.id, "Changed at home, step 3.") # so this sync pulls (F5-B)
          # And the next sync works, rather than finding no common root. The
          # broken sync already retired the copy the good one replaced (safe:
          # the phone no longer held it), so this one finds it gone.
          synced = engine.sync(host.base_url, gate.code, active.stable_id)
          engine.held_copy_id.should_not eq(held)
          synced.forked.not_nil!.retired.not_nil!.should end_with("no fork by that id at this host")
          # Three: the held copy (retired by the next pull), the new one, and
          # the fork the broken pull built that never reached the phone. The
          # phone never learned that one's id or root, so it cannot retire
          # it: one orphan per broken download, which `burl-backend forget`
          # releases. Home can drop these itself once a fork records its
          # holder (ADR-0059's migration; plan 1507 backlog).
          served_forks(home).should eq(3)
        ensure
          engine.close
        end
      end
    end
  end
end

# Plan 1507, F5-B, option D (note 1652; Paul: "why can't the home and phone
# just exchange their hash tables"). With nothing to send and nothing
# changed at home, the copy is still what a fresh fork would be: the sync
# keeps it, and home builds no fork and sends nothing. The pull hook is
# the probe for "nothing downloaded"; the control is the same sync once
# home changes a note in the part, which pulls.
describe "Burl::PhoneEngine keeping a copy home says is current (plan 1507, F5-B)" do
  it "keeps the copy when home has not changed, and pulls once it has" do
    with_scratch_env do |app|
      with_home_serving do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          held = engine.held_copy_id
          2.times do
            pulled = 0
            synced = engine.sync(host.base_url, gate.code, active.stable_id,
              progress: ->(_got : Int64, _total : Int64) { pulled += 1; true })
            synced.forked.should be_nil
            pulled.should eq(0)
            engine.held_copy_id.should eq(held)
            served_forks(home).should eq(1)
          end

          Burl::Notes.new(home.db).set_body(active.id, "Changed at home.")
          pulled = 0
          synced = engine.sync(host.base_url, gate.code, active.stable_id,
            progress: ->(_got : Int64, _total : Int64) { pulled += 1; true })
          # The first pull since pull_first retires nothing yet: the copy it
          # replaced is retired by the pull after it (v1.76.0's stranding fix).
          synced.forked.not_nil!.retired.should be_nil
          pulled.should be > 0
          Burl::Notes.new(engine.db.db).all.find! { |n| n.title == "Active" }.body.should eq("Changed at home.")
        ensure
          engine.close
        end
      end
    end
  end
end
