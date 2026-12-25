require "./spec_helper"
require "../src/burl/phone_engine"
require "../src/burl/phone_pair"

# Plan 187, LINKHOME part 6: a phone that found a computer on its network
# adds from it only when that computer proves the key its answer stated, and
# states a notebook id that begins with the eight of the link.

private def with_found_home(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}.map { |v| {v, ENV[v]?} }
  with_test_db do |db|
    note = Burl::Notes.new(db.db).create(nil, "Review", body: "text")
    gate = Burl::Serve::Gate.new
    key = Burl::Serve::HostKey.generate
    host = Burl::Serve::Host.new(db, gate, log: nil, host_key: key, forks_enabled: true)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
    stable_id = Burl::Notes.new(db.db).find(note.id).not_nil!.stable_id
    begin
      with_scratch_path(".app") do |app|
        Burl::PhoneEngine.home!(app)
        yield host.base_url, gate, notebook, Burl::Serve::HostKeyPair.fingerprint_of(key.pair.public_key), stable_id
      end
    ensure
      host.close
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
    end
  end
end

private def other_than(notebook : String) : String
  notebook.starts_with?("0") ? "11111111" : "00000000"
end

private def pinned? : Bool
  !Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1").nil?
end

private OTHER_KEY = Burl::Serve::HostKeyPair.fingerprint_of(Burl::Serve::HostKey.generate.pair.public_key)

describe "a phone's add from a computer a link's look found" do
  it "lists the notebook of the computer that proves the key and states the id" do
    with_found_home do |url, gate, notebook, key, _|
      offer = Burl::PhoneEngine.offer(url, gate.code, expect: key, notebook_hint: notebook[0, 8])
      offer.titles.map(&.title).should contain("Review")
    end
  end

  # The code is a wrong one: had it been sent, the computer would have
  # refused it, and the sentence would be that refusal's.
  it "sends no code to a computer that holds another key than the answer stated" do
    with_found_home do |url, _, _, _, _|
      expect_raises(Burl::Serve::Client::OtherHost) { Burl::PhoneEngine.offer(url, "000000", expect: OTHER_KEY) }
      expect_raises(Burl::Serve::Client::OtherHost) { Burl::PhoneEngine.pair_meet(url, "000000", expect: OTHER_KEY) }
      pinned?.should be_false
    end
  end

  it "keeps nothing of a computer whose notebook id does not begin with the eight" do
    with_found_home do |url, gate, notebook, key, stable_id|
      other = other_than(notebook)
      expect_raises(Burl::Serve::Client::OtherNotebook) do
        Burl::PhoneEngine.offer(url, gate.code, expect: key, notebook_hint: other)
      end
      expect_raises(Burl::Serve::Client::OtherNotebook) do
        Burl::PhoneEngine.pair_meet(url, gate.code, expect: key, notebook_hint: other)
      end
      with_scratch_path("") do |dir|
        Dir.mkdir(dir)
        expect_raises(Burl::Serve::Client::OtherNotebook) do
          Burl::PhoneEngine.connect(url, gate.code, File.join(dir, "store"), nil, expect: key, notebook_hint: other)
        end
        copy = File.join(dir, "copy.burl")
        expect_raises(Burl::Serve::Client::OtherNotebook) do
          Burl::PhoneEngine.pull_first(url, gate.code, stable_id, copy, expect: key, notebook_hint: other)
        end
        File.exists?(copy).should be_false
      end
      pinned?.should be_false
    end
  end

  # The "not met before" mark is read from what is kept, with no connection.
  it "knows a computer by the key kept for its address, and no other" do
    with_found_home do |url, gate, _, key, _|
      Burl::PhoneEngine.met?(url, key).should be_false
      Burl::PhoneEngine.offer(url, gate.code, expect: key)
      Burl::PhoneEngine.met?(url, key).should be_true
      Burl::PhoneEngine.met?(url, OTHER_KEY).should be_false
      Burl::PhoneEngine.met?("http://192.168.255.254:7373", key).should be_false
    end
  end
end
