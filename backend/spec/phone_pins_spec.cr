require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/phone_pair"

# When the phone drops the pin of a home's address (phone_pins.cr): with the
# last kept pairing, or the last notebook held by the pin alone, that uses it.

private def pins_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private def pins_env(&)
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

private def pins_dir(app : String, name : String) : String
  File.join(app, name).tap { |dir| Dir.mkdir_p(dir) }
end

# Keeps a pairing with `root`'s home at `url` and has the notebook in `dir`
# use it.
private def pins_record(app : String, dir : String, root : Burl::Identity::Root, key : Burl::Serve::HostKey, url : String) : Burl::PhoneEngine::Paired
  paired = Burl::PhoneEngine::Paired.new(root.fingerprint, root.name, root.public_key, key.fingerprint, url, Time.utc, Random::Secure.hex(16))
  Burl::PhoneEngine.keep_record!(app, paired)
  Burl::PhoneEngine.bind!(pins_dir(app, dir), paired, app)
  paired
end

private def pins_pin(url : String) : String?
  Burl::Serve::KnownHosts.fingerprint_for(URI.parse(url).host.not_nil!)
end

private PINS_ONE = "http://192.0.2.7:7373"
private PINS_TWO = "http://192.0.2.8:7373"

describe "Forget and the pin of home's address" do
  it "keeps the pin while another kept pairing is at that address, and drops it with the last one" do
    pins_env do |app|
      key = Burl::Serve::HostKey.generate
      home = pins_signer("nixos").root
      one = pins_record(app, "nb1", home, key, PINS_ONE)
      two = pins_record(app, "nb2", home, key, PINS_ONE)
      Burl::Serve::KnownHosts.check!(PINS_ONE, key.fingerprint)
      Burl::PhoneEngine.forget!(app, one.key)
      pins_pin(PINS_ONE).should eq(key.fingerprint)
      Burl::PhoneEngine.forget!(app, two.key)
      pins_pin(PINS_ONE).should be_nil
    end
  end

  it "keeps the pin and the new-key line while a notebook that names no pairing pulls from that address" do
    pins_env do |app|
      key, elsewhere = Burl::Serve::HostKey.generate, Burl::Serve::HostKey.generate
      kept = pins_record(app, "nb1", pins_signer("nixos").root, key, PINS_ONE)
      Burl::Serve::KnownHosts.check!(PINS_ONE, key.fingerprint)
      Burl::Serve::KnownHosts.check!(PINS_TWO, elsewhere.fingerprint)
      Burl::Serve::KnownHostKeys.meet!(PINS_ONE, Burl::Serve::Client::Identity.new(key.key, key.fingerprint, "nixos", nil,
        key.pair.public_key), nil).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      at = ->(name : String, url : String) { Burl::PhoneEngine::NotebookAt.new(pins_dir(app, name), url) }
      Burl::PhoneEngine.forget!(app, kept.key, [at.call("nb1", PINS_ONE), at.call("by code", PINS_ONE)])
      pins_pin(PINS_ONE).should eq(key.fingerprint)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7").not_nil!.fingerprint.should eq(key.pair.fingerprint)

      # The control: a notebook at another address, and the one just unpaired, keep no pin.
      Burl::PhoneEngine.keep_record!(app, kept)
      Burl::PhoneEngine.forget!(app, kept.key, [at.call("nb1", PINS_ONE), at.call("by code", PINS_TWO)])
      pins_pin(PINS_ONE).should be_nil
      pins_pin(PINS_TWO).should eq(elsewhere.fingerprint)
    end
  end
end

# Pins PINS_ONE, where the notebook "paired" has a pairing and `names` were
# added by code.
private def pins_books(names : Array(String), &)
  pins_env do |app|
    key = Burl::Serve::HostKey.generate
    paired = pins_record(app, "paired", pins_signer("nixos").root, key, PINS_ONE)
    books = ["paired"].concat(names).to_h { |name| {name, Burl::PhoneEngine::NotebookAt.new(pins_dir(app, name), PINS_ONE)} }
    Burl::Serve::KnownHosts.check!(PINS_ONE, key.fingerprint)
    yield app, paired, books
  end
end

describe "removing a notebook from the phone, and the pin of its address" do
  it "drops the pin when the pairing is forgotten first and the notebook added by code goes last" do
    pins_books(["by code"]) do |app, paired, books|
      Burl::PhoneEngine.forget!(app, paired.key, books.values)
      pins_pin(PINS_ONE).should_not be_nil
      Burl::PhoneEngine.release_pin!(app, PINS_ONE, [books["paired"]])
      pins_pin(PINS_ONE).should be_nil
    end
  end

  it "drops the pin when the notebook goes first and the pairing is forgotten last" do
    pins_books(["by code"]) do |app, paired, books|
      Burl::PhoneEngine.release_pin!(app, PINS_ONE, [books["paired"]])
      pins_pin(PINS_ONE).should_not be_nil
      Burl::PhoneEngine.forget!(app, paired.key, [books["paired"]])
      pins_pin(PINS_ONE).should be_nil
    end
  end

  it "keeps the pin of a notebook whose kept pairing has no computer at that address, until that pairing is forgotten" do
    pins_books(["elsewhere"]) do |app, paired, books|
      other = pins_record(app, "elsewhere", pins_signer("laptop").root, Burl::Serve::HostKey.generate, PINS_TWO)
      Burl::PhoneEngine.forget!(app, paired.key, books.values)
      pins_pin(PINS_ONE).should_not be_nil

      # The control: with that pairing gone too, the notebook holds no pin.
      Burl::PhoneEngine.forget!(app, other.key, books.values)
      Burl::PhoneEngine.release_pin!(app, PINS_ONE, [books["elsewhere"]])
      pins_pin(PINS_ONE).should be_nil
    end
  end

  it "keeps the pin while a third notebook added by code is there" do
    pins_books(["by code", "third"]) do |app, paired, books|
      Burl::PhoneEngine.forget!(app, paired.key, books.values)
      Burl::PhoneEngine.release_pin!(app, PINS_ONE, [books["paired"], books["third"]])
      pins_pin(PINS_ONE).should_not be_nil
    end
  end
end

describe "a home whose host key changed" do
  it "is met as a new one at its address once its pairing is forgotten, and stopped until then" do
    pins_env do |app|
      key, changed = Burl::Serve::HostKey.generate, Burl::Serve::HostKey.generate
      paired = pins_record(app, "nb1", pins_signer("nixos").root, key, PINS_ONE)
      Burl::Serve::KnownHosts.check!(PINS_ONE, key.fingerprint)
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { Burl::Serve::KnownHosts.check!(PINS_ONE, changed.fingerprint) }
      Burl::PhoneEngine.forget!(app, paired.key, [Burl::PhoneEngine::NotebookAt.new(File.join(app, "nb1"), PINS_ONE)])
      Burl::Serve::KnownHosts.check!(PINS_ONE, changed.fingerprint).should eq(Burl::Serve::KnownHosts::Verdict::Pinned)
    end
  end

  it "is still held to its kept new key when it answers with the old key it had" do
    pins_env do |app|
      key = Burl::Serve::HostKey.generate
      other = Burl::Serve::HostKeyPair.generate
      paired = pins_record(app, "nb1", pins_signer("nixos").root, key, PINS_ONE)
      met = ->(pair : Burl::Serve::HostKeyPair) do
        Burl::Serve::KnownHosts.check!(PINS_ONE, key.fingerprint)
        Burl::Serve::KnownHostKeys.meet!(PINS_ONE,
          Burl::Serve::Client::Identity.new(key.key, key.fingerprint, "nixos", nil, pair.public_key), nil)
      end
      met.call(key.pair).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      Burl::PhoneEngine.forget!(app, paired.key)
      pins_pin(PINS_ONE).should be_nil
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { met.call(other) }
    end
  end
end

describe "KnownHosts.unpin!" do
  it "drops every line of one host, in any spelling, and no other line" do
    with_scratch_path(".known") do |known|
      File.write(known, "# mine\nnixos.local SHA256:a\n\nNIXOS.local SHA256:b\n192.0.2.8 SHA256:a\n")
      2.times do
        Burl::Serve::KnownHosts.unpin!("nixos.local", known)
        File.read(known).should eq("# mine\n\n192.0.2.8 SHA256:a\n")
      end
    end
  end
end
