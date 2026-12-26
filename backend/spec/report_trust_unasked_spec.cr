require "./spec_helper"
require "../src/burl/cli"

# REVIEW 3080: a preview of a copy says "not asked" for trust when the copy
# brings a trust record, a link half, a revocation or an agent certificate
# this file lacks and this computer has no key for the notebook. lenovo is
# home; studio-mac is linked with it; Dana is another person. Helpers are
# prefixed `Rtu`/`rtu_`: every backend spec shares one binary.

private class RtuKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root

  def initialize(name : String)
    @key = OpenSSL::PKey::Ed25519.generate
    public_key = @key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def fingerprint : String
    @root.fingerprint
  end

  def sign(statement : Bytes) : Bytes
    @key.sign(Burl::Identity.signed_data(statement))
  end
end

# Runs the block with an identity store whose key for every file is
# `machine`'s, or with no key at all when none is given.
private def rtu_as(machine : RtuKey?, &)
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

private def rtu_trust(db : Burl::Database, signer : RtuKey, subject : RtuKey) : Nil
  Burl::Identity::Trust.record!(db.db, signer, subject.fingerprint, "trusted",
    key: subject.root.public_key, name: subject.root.name)
end

# lenovo's home, linked with studio-mac, and a fork of its note that the
# block changes. With `edit`, a line of the fork is set too. Yields home
# and the fork's path.
private def rtu_copy(lenovo : RtuKey, studio : RtuKey, change : Burl::Database ->, edit : Bool = true, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    plan = notes.create(nil, "Plan", body: "plan line")
    Burl::WriteTransaction.open(home.db) do |conn|
      Burl::Identity.record_root!(conn, lenovo.root)
      Burl::Identity.record_root!(conn, studio.root)
    end
    Burl::Identity::Link.sign_half!(home.db, lenovo, studio.fingerprint)
    Burl::Identity::Link.sign_half!(home.db, studio, lenovo.fingerprint)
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
      yield home, path
    end
  end
end

private def rtu_printed(report : Burl::Import::Report) : Array(String)
  io = IO::Memory.new
  Burl::CLI.render_report(report, "home.burl", "copy.burl", io)
  io.to_s.lines
end

describe "a preview's trust line with no key for the notebook (REVIEW 3080)" do
  it "says not asked when the copy brings a trust record this file lacks" do
    lenovo, studio, dana = RtuKey.new("lenovo"), RtuKey.new("studio-mac"), RtuKey.new("Dana")
    rtu_copy(lenovo, studio, ->(fork : Burl::Database) { rtu_trust(fork, studio, dana); nil }) do |home, path|
      rtu_as(nil) do
        report = home.import_report(path)
        report.trust_unasked.should be_true
        report.identity_trust.should be_empty
        report.trust_line.should eq(Burl::Identity::TrustChanges::NOT_ASKED)
        report.trust_line.should eq("Trust: not asked. This computer has no key for this notebook.")
        rtu_printed(report).count(Burl::Identity::TrustChanges::NOT_ASKED).should eq(1)
      end
    end
  end

  it "says it under nothing to do for a copy whose notes have not changed" do
    lenovo, studio, dana = RtuKey.new("lenovo"), RtuKey.new("studio-mac"), RtuKey.new("Dana")
    change = ->(fork : Burl::Database) { rtu_trust(fork, studio, dana); nil }
    rtu_copy(lenovo, studio, change, edit: false) do |home, path|
      rtu_as(nil) do
        report = home.import_report(path)
        report.nothing_to_do.should be_true
        report.trust_unasked.should be_true
        printed = rtu_printed(report)
        printed.size.should eq(2)
        printed[0].should start_with("nothing to do: ")
        printed[1].should eq(Burl::Identity::TrustChanges::NOT_ASKED)
      end
    end
  end

  it "has no such line when the copy brings none of those rows" do
    lenovo, studio = RtuKey.new("lenovo"), RtuKey.new("studio-mac")
    rtu_copy(lenovo, studio, ->(_fork : Burl::Database) { nil }) do |home, path|
      rtu_as(nil) do
        report = home.import_report(path)
        report.trust_unasked.should be_false
        report.trust_line.should be_nil
        rtu_printed(report).should_not contain(Burl::Identity::TrustChanges::NOT_ASKED)
      end
    end
  end

  it "has no such line with a key, and names the change" do
    lenovo, studio, dana = RtuKey.new("lenovo"), RtuKey.new("studio-mac"), RtuKey.new("Dana")
    rtu_copy(lenovo, studio, ->(fork : Burl::Database) { rtu_trust(fork, studio, dana); nil }) do |home, path|
      rtu_as(lenovo) do
        report = home.import_report(path)
        report.trust_unasked.should be_false
        report.trust_line.should eq("1 trust change(s)")
      end
    end
  end

  it "asks by the tables that can change a level" do
    changes = Burl::Identity::TrustChanges
    columns = ["a"]
    rows = [["x"] of DB::Any]
    %w(trust_records cross_signatures key_revocations alias_certificates).each do |table|
      changes.unasked?({table => {columns, rows}}, nil).should be_true
      changes.unasked?({table => {columns, rows}}, "a key").should be_false
    end
    changes.unasked?({"identity_keys" => {columns, rows}, "runs" => {columns, rows}}, nil).should be_false
  end
end
