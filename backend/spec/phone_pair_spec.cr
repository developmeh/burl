require "./spec_helper"
require "../src/burl/phone_pair"

# Plan 1507, SLICE DROID-KEY (note 1561, REVIEW 1625): the phone pairs with
# home once at the desk with today's code, then signs every sync with its
# own key and types no code again. Home is a real Serve host on loopback
# with pairing, receiving and forks on. Both keys are OpenSSL keys behind a
# DeviceSigner: the phone's stands in for its Keystore, and home's for its
# agent, so no ssh-agent is needed. HOME and XDG point into a scratch
# directory, as in phone_sync_spec, so home's pin lands there.

private def ppair_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private class PairHome
  getter db : Burl::Database
  getter host : Burl::Serve::Host
  getter gate : Burl::Serve::Gate
  getter signer : Burl::Identity::DeviceSigner
  getter active : Burl::Note
  property stopped = Set(String).new

  def initialize(@db, @host, @gate, @signer, @active)
  end
end

private def ppair_env(&)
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

private def ppair_home(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
    db.save
    signer = ppair_signer("nixos")
    Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, signer.root) }
    gate = Burl::Serve::Gate.new
    stopped = Set(String).new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
        home_root: -> { signer.root.as(Burl::Identity::Root?) },
        stopped: ->(fingerprint : String) { stopped.includes?(fingerprint) }, pairing: true)
      spec_sign_key!(host, signer)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      home = PairHome.new(db, host, gate, signer, active)
      home.stopped = stopped
      begin
        yield home
      ensure
        host.close
      end
    end
  end
end

private def ppair_answers(db : Burl::Database) : Array(String)
  q = Burl::Notes.new(db.db).all.find { |n| n.title == "Question" }.not_nil!
  BurlMd.questions(q.body).first.answers
end

private def ppair_question(db : Burl::Database) : Int64
  Burl::Notes.new(db.db).all.find { |n| n.title == "Question" }.not_nil!.id
end

# Pull with today's code, as the phone does before it is paired, and pair.
private def ppair_paired(home : PairHome, app : String, phone : Burl::Identity::DeviceSigner) : Burl::PhoneEngine
  path = File.join(app, "phone.burl")
  Burl::PhoneEngine.pull_first(home.host.base_url, home.gate.code, home.active.stable_id, path)
  asking = spec_phone_pair_ask(home.host.base_url, home.gate.code, phone)
  home.host.accept_pair!(asking.ticket.id, home.signer)
  Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("accepted")
  # Published, as the app does on open: an answer returns its page.
  Burl::PhoneEngine.open(path, "Galaxy S24", app).tap(&.publish(File.join(app, "pages")))
end

describe "Burl::PhoneEngine pairing with home (plan 1507, DROID-KEY)" do
  it "asks with today's code, waits for Accept on home, then syncs an answer home with no code" do
    ppair_env do |app|
      ppair_home do |home|
        phone = ppair_signer("Galaxy S24")
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(home.host.base_url, home.gate.code, home.active.stable_id, path)
        Burl::PhoneEngine.paired(app, app).should be_nil

        asking = spec_phone_pair_ask(home.host.base_url, home.gate.code, phone)
        asking.ticket.home.fingerprint.should eq(home.signer.root.fingerprint)
        requests = home.host.pair_requests
        requests.size.should eq(1)
        requests.first.root.name.should eq("Galaxy S24")
        requests.first.root.fingerprint.should eq(phone.root.fingerprint)

        Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("waiting")
        Burl::PhoneEngine.paired(app, app).should be_nil

        home.host.accept_pair!(asking.ticket.id, home.signer)
        Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("accepted")
        paired = Burl::PhoneEngine.paired(app, app).not_nil!
        paired.home_fingerprint.should eq(home.signer.root.fingerprint)
        paired.home_name.should eq("nixos")
        paired.address.should eq(home.host.base_url)
        paired.host_fingerprint.should eq(home.host.host_key.pair.fingerprint)
        Burl::Identity::Link.linked?(home.db.db, home.signer.root.fingerprint, phone.root.fingerprint).should be_true

        engine = Burl::PhoneEngine.open(path, "Galaxy S24", app)
        engine.publish(File.join(app, "pages"))
        begin
          engine.answer(ppair_question(engine.db), 0, 0, true)
          # No code anywhere from here on: the credential is the phone's key.
          synced = engine.sync(home.host.base_url, Burl::PhoneEngine.credential(app, app, phone, home.host.base_url), home.active.stable_id)
          synced.answers.should eq(1)
          engine.pending.should eq(0)
        ensure
          engine.close
        end
        ppair_answers(home.db).should eq(["Yes"])
      end
    end
  end

  it "reads refused when home presses Refuse, and pairs nothing" do
    ppair_env do |app|
      ppair_home do |home|
        phone = ppair_signer("Galaxy S24")
        asking = spec_phone_pair_ask(home.host.base_url, home.gate.code, phone)
        home.host.refuse_pair!(asking.ticket.id)
        Burl::PhoneEngine.pair_poll(app, app, asking, phone).should eq("refused")
        Burl::PhoneEngine.paired(app, app).should be_nil
        Burl::Identity::Link.linked?(home.db.db, home.signer.root.fingerprint, phone.root.fingerprint).should be_false
      end
    end
  end

  it "refuses to ask with a wrong code, and writes nothing on home" do
    ppair_env do |app|
      ppair_home do |home|
        phone = ppair_signer("Galaxy S24")
        wrong = home.gate.code == "000000" ? "111111" : "000000"
        expect_raises(Burl::Serve::Client::Refused) do
          spec_phone_pair_ask(home.host.base_url, wrong, phone)
        end
        home.host.pair_requests.should be_empty
        Burl::PhoneEngine.paired(app, app).should be_nil
      end
    end
  end

  it "has no credential before pairing, so it never signs for a home it is not paired with" do
    ppair_env do |app|
      expect_raises(Burl::PhoneEngine::Refused, /not paired/) do
        Burl::PhoneEngine.credential(app, app, ppair_signer("Galaxy S24"), "http://127.0.0.1:1")
      end
    end
  end

  it "is told it was stopped once home stops it, and its answer waits on the phone" do
    ppair_env do |app|
      ppair_home do |home|
        phone = ppair_signer("Galaxy S24")
        engine = ppair_paired(home, app, phone)
        begin
          engine.answer(ppair_question(engine.db), 0, 0, true)
          home.stopped << phone.root.fingerprint
          expect_raises(Burl::Serve::Client::Stopped) do
            engine.sync(home.host.base_url, Burl::PhoneEngine.credential(app, app, phone, home.host.base_url), home.active.stable_id)
          end
          engine.pending.should eq(1)
          ppair_answers(home.db).should be_empty

          # Started again on home: the same key syncs, still with no code.
          home.stopped.clear
          engine.sync(home.host.base_url, Burl::PhoneEngine.credential(app, app, phone, home.host.base_url), home.active.stable_id)
          engine.pending.should eq(0)
        ensure
          engine.close
        end
        ppair_answers(home.db).should eq(["Yes"])
      end
    end
  end

  it "is refused, not stopped, when its key is not the one home paired with" do
    ppair_env do |app|
      ppair_home do |home|
        phone = ppair_signer("Galaxy S24")
        engine = ppair_paired(home, app, phone)
        begin
          impostor = ppair_signer("Galaxy S24")
          ex = expect_raises(Burl::Serve::Client::Refused) do
            engine.sync(home.host.base_url, Burl::PhoneEngine.credential(app, app, impostor, home.host.base_url), home.active.stable_id)
          end
          ex.should_not be_a(Burl::Serve::Client::Stopped)
        ensure
          engine.close
        end
      end
    end
  end
end

# Plan 1507, SLICE DROID-KEY, AC 3's second half: "the answer's line
# carries the phone's key as its signer". Once paired (Paul, REVIEW 1512
# item 2a: "After that it signs each sync"), the phone signs each answer it
# writes with its own key, as a desktop signs through its agent, and home
# reads that write as the phone's, verified against the key it holds.
private def ppair_signed_writes(db : Burl::Database, fingerprint : String) : Array(String)
  db.db.query_all("SELECT write_id FROM attribution_writes WHERE key_fingerprint = ?", fingerprint, as: String)
end

describe "Burl::PhoneEngine signing its own answers (plan 1507, DROID-KEY AC 3)" do
  it "signs an answer with the phone's key, and home verifies the line as the phone's after a sync" do
    ppair_env do |app|
      ppair_home do |home|
        phone = ppair_signer("Galaxy S24")
        engine = ppair_paired(home, app, phone)
        begin
          engine.answer(ppair_question(engine.db), 0, 0, true, signer: phone)
          on_phone = ppair_signed_writes(engine.db, phone.root.fingerprint)
          on_phone.size.should eq(1)
          Burl::Attribution.verified_author(engine.db.db, on_phone.first).should eq("Galaxy S24")
          engine.sync(home.host.base_url, Burl::PhoneEngine.credential(app, app, phone, home.host.base_url), home.active.stable_id)
        ensure
          engine.close
        end
        at_home = ppair_signed_writes(home.db, phone.root.fingerprint)
        at_home.size.should eq(1)
        Burl::Attribution.verified_author(home.db.db, at_home.first).should eq("Galaxy S24")
        q = Burl::Notes.new(home.db.db).all.find { |n| n.title == "Question" }.not_nil!
        line = Burl::Notes.new(home.db.db).blocks.of(q.id).find { |b| b.text.includes?("[x] Yes") }.not_nil!
        author = Burl::Attribution.line_author(home.db.db, line.stable_id.not_nil!, line.text, line.rich_spans).not_nil!
        author.signed.should be_true
      end
    end
  end

  it "writes an answer unsigned when no signer is given, as before pairing" do
    ppair_env do |app|
      ppair_home do |home|
        phone = ppair_signer("Galaxy S24")
        engine = ppair_paired(home, app, phone)
        begin
          engine.answer(ppair_question(engine.db), 0, 0, true)
          ppair_signed_writes(engine.db, phone.root.fingerprint).should be_empty
        ensure
          engine.close
        end
      end
    end
  end

  it "writes nothing when the phone's key refuses to sign, and leaves no signer behind" do
    ppair_env do |app|
      ppair_home do |home|
        phone = ppair_signer("Galaxy S24")
        engine = ppair_paired(home, app, phone)
        begin
          refusing = Burl::Identity::DeviceSigner.new(phone.root, ->(_d : Bytes) : Bytes { raise "Keystore locked" })
          expect_raises(Burl::Identity::SignRefused) do
            engine.answer(ppair_question(engine.db), 0, 0, true, signer: refusing)
          end
          engine.pending.should eq(0)
          Burl::Attribution.device_signer.should be_nil
          # Control: the same tap with the working key writes.
          engine.answer(ppair_question(engine.db), 0, 0, true, signer: phone)
          engine.pending.should eq(1)
          Burl::Attribution.device_signer.should be_nil
        ensure
          engine.close
        end
      end
    end
  end
end
