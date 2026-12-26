require "./spec_helper"
require "../src/burl/mcp"

# REVIEW 3054: `burl_merge_report` names each person or agent whose trust
# level a copy changes, in the terminal report's words, and says when it
# could not ask. lenovo is home; studio-mac is linked with it; Dana and
# Erin are other people. Helpers are prefixed `Mrt`/`mrt_`: every backend
# spec shares one binary.

private class MrtKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root
  getter seed : Bytes

  def initialize(name : String)
    key = OpenSSL::PKey::Ed25519.generate
    @seed = key.raw_private_key
    public_key = key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def fingerprint : String
    @root.fingerprint
  end

  def short : String
    Burl::Identity::TrustChanges.short_key(fingerprint)
  end

  def sign(statement : Bytes) : Bytes
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

# Runs the block with an identity store whose key for every file is
# `machine`'s, or with no key at all when none is given.
private def mrt_as(machine : MrtKey?, &)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    store = Burl::Identity::Store.new(dir)
    if root = machine.try(&.root)
      store.update! { |config| config.global = root; nil }
    end
    saved = Burl::Attribution.identity
    Burl::Attribution.identity = store
    begin
      yield
    ensure
      Burl::Attribution.identity = saved
    end
  end
end

private def mrt_link(db : Burl::Database, a : MrtKey, b : MrtKey) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    Burl::Identity.record_root!(conn, a.root)
    Burl::Identity.record_root!(conn, b.root)
  end
  Burl::Identity::Link.sign_half!(db.db, a, b.fingerprint)
  Burl::Identity::Link.sign_half!(db.db, b, a.fingerprint)
end

private def mrt_trust(db : Burl::Database, signer : MrtKey, subject : MrtKey) : Nil
  Burl::Identity::Trust.record!(db.db, signer, subject.fingerprint, "trusted",
    key: subject.root.public_key, name: subject.root.name)
end

# lenovo's home, linked with studio-mac, and a fork of its note at a
# scratch path that the block changes. With `edit`, a line of the fork is
# set too. Yields the tools over home and the fork's path.
private def mrt_report(lenovo : MrtKey, studio : MrtKey, change : Burl::Database ->, edit : Bool = true, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    plan = notes.create(nil, "Plan", body: "plan line")
    mrt_link(home, lenovo, studio)
    with_scratch_path do |path|
      home.save
      Burl::Fork.write!(home, plan.id, path)
      fork = Burl::Database.open(path)
      begin
        if edit
          blocks = Burl::Blocks.new(fork.db)
          note = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Plan" }
          blocks.set_text(blocks.of(note.id)[0].stable_id, "edited in the fork")
        end
        change.call(fork)
        fork.save
      ensure
        fork.close
      end
      yield Burl::MCP::Tools.new(notes, home), path
    end
  end
end

private def mrt_call(tools, path : String, limit : Int32? = nil) : JSON::Any
  args = limit ? {path: path, limit: limit}.to_json : {path: path}.to_json
  JSON.parse(tools.call("burl_merge_report", JSON.parse(args)))
end

describe "burl_merge_report and the trust levels a copy changes" do
  it "names each one in the terminal report's words" do
    lenovo, studio, dana = MrtKey.new("lenovo"), MrtKey.new("studio-mac"), MrtKey.new("Dana")
    mrt_report(lenovo, studio, ->(fork : Burl::Database) { mrt_trust(fork, studio, dana); nil }) do |tools, path|
      mrt_as(lenovo) do
        answer = mrt_call(tools, path)
        answer["trust_asked"].as_bool.should be_true
        answer["trust"].as_s.should eq("1 trust change(s)")
        answer["trust_count"].as_i.should eq(1)
        answer["trust_rows"].as_a.map(&.as_s).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
        answer["empty"].as_bool.should be_false
      end
    end
  end

  it "has an empty list and no line when it asked and no level changes" do
    lenovo, studio = MrtKey.new("lenovo"), MrtKey.new("studio-mac")
    mrt_report(lenovo, studio, ->(_fork : Burl::Database) { nil }) do |tools, path|
      mrt_as(lenovo) do
        answer = mrt_call(tools, path)
        answer["trust_asked"].as_bool.should be_true
        answer["trust"].raw.should be_nil
        answer["trust_count"].as_i.should eq(0)
        answer["trust_rows"].as_a.should be_empty
      end
    end
  end

  it "says it did not ask when this computer has no key for the notebook, and gives no list" do
    lenovo, studio, dana = MrtKey.new("lenovo"), MrtKey.new("studio-mac"), MrtKey.new("Dana")
    mrt_report(lenovo, studio, ->(fork : Burl::Database) { mrt_trust(fork, studio, dana); nil }) do |tools, path|
      mrt_as(nil) do
        answer = mrt_call(tools, path)
        answer["trust_asked"].as_bool.should be_false
        answer["trust"].as_s.should eq(Burl::MCP::Tools::TRUST_NOT_ASKED)
        answer["trust_count"].raw.should be_nil
        answer["trust_rows"].raw.should be_nil
      end
    end
  end

  it "lists no more rows than the limit, counts them all, and says the listing was cut" do
    lenovo, studio = MrtKey.new("lenovo"), MrtKey.new("studio-mac")
    dana, erin = MrtKey.new("Dana"), MrtKey.new("Erin")
    change = ->(fork : Burl::Database) { mrt_trust(fork, studio, dana); mrt_trust(fork, studio, erin); nil }
    mrt_report(lenovo, studio, change) do |tools, path|
      mrt_as(lenovo) do
        answer = mrt_call(tools, path, limit: 1)
        answer["trust"].as_s.should eq("2 trust change(s)")
        answer["trust_count"].as_i.should eq(2)
        answer["trust_rows"].as_a.size.should eq(1)
        answer["truncated"].as_bool.should be_true

        whole = mrt_call(tools, path)
        whole["trust_rows"].as_a.size.should eq(2)
        whole["truncated"].as_bool.should be_false
      end
    end
  end

  it "names them for a copy whose notes have not changed" do
    lenovo, studio, dana = MrtKey.new("lenovo"), MrtKey.new("studio-mac"), MrtKey.new("Dana")
    change = ->(fork : Burl::Database) { mrt_trust(fork, studio, dana); nil }
    mrt_report(lenovo, studio, change, edit: false) do |tools, path|
      mrt_as(lenovo) do
        answer = mrt_call(tools, path)
        answer["trust_rows"].as_a.map(&.as_s).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
        answer["nothing_to_do"].as_bool.should be_false
      end
    end
  end

  it "says so in the help" do
    text = Burl::MCP::Tools::HELP_TOPICS["tool-details"].gsub(/\s+/, " ")
    text.should contain("trust_rows names each person or agent whose trust level the drain would change")
    text.should contain("trust_asked false")
  end
end
