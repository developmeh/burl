require "./spec_helper"
require "../src/burl/identity_trust_seen"

# REVIEW 3080: the trust levels a person last saw in Identity are kept on
# this computer, one file for each notebook and path, and what stands is
# compared with them. lenovo is home; studio-mac is linked with it; Dana
# and Erin are other people. Helpers are prefixed `Tsn`/`tsn_`: every
# backend spec shares one binary.

private class TsnKey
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

private def tsn_link(db : Burl::Database, a : TsnKey, b : TsnKey) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    Burl::Identity.record_root!(conn, a.root)
    Burl::Identity.record_root!(conn, b.root)
  end
  Burl::Identity::Link.sign_half!(db.db, a, b.fingerprint)
  Burl::Identity::Link.sign_half!(db.db, b, a.fingerprint)
end

private def tsn_trust(db : Burl::Database, signer : TsnKey, subject : TsnKey, level : String) : Nil
  Burl::Identity::Trust.record!(db.db, signer, subject.fingerprint, level,
    key: subject.root.public_key, name: subject.root.name)
end

# An agent's key in `db` under `name`, certified by `certifier`. Answers
# its fingerprint.
private def tsn_agent(db : Burl::Database, name : String, certifier : TsnKey) : String
  public_key = OpenSSL::PKey::Ed25519.generate.raw_public_key
  fingerprint = Burl::Identity.fingerprint(public_key)
  Burl::WriteTransaction.open(db.db) do |conn|
    conn.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'alias')",
      fingerprint, public_key, name)
    signature = certifier.sign(Burl::Identity::Alias.statement(certifier.fingerprint, public_key, name))
    conn.exec(<<-SQL, fingerprint, certifier.fingerprint, name, signature)
      INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature)
      VALUES (?, ?, ?, ?)
      SQL
  end
  fingerprint
end

# lenovo's home, linked with studio-mac, and the kept levels for it in a
# scratch folder. Yields home, the store and the folder.
private def tsn_home(lenovo : TsnKey, studio : TsnKey, &)
  with_test_db do |home|
    tsn_link(home, lenovo, studio)
    with_scratch_path("") do |dir|
      yield home, Burl::Identity::TrustSeen.new(Burl::Identity::Link.notebook_of(home.db).not_nil!, home.path, dir), dir
    end
  end
end

private def tsn_changes(home : Burl::Database, seen : Burl::Identity::TrustSeen, as_key : TsnKey?) : Array(String)
  home.db.using_connection { |conn| seen.changes(conn, as_key.try(&.fingerprint)) }.map(&.row_text)
end

private def tsn_standing(home : Burl::Database, as_key : TsnKey) : Array(Burl::Identity::TrustChanges::Kept)
  home.db.using_connection { |conn| Burl::Identity::TrustChanges.standing(conn, as_key.fingerprint) }
end

describe Burl::Identity::TrustSeen do
  it "says nothing the first time and keeps what stands, then names what changed since" do
    lenovo, studio, dana, erin = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana"), TsnKey.new("Erin")
    tsn_home(lenovo, studio) do |home, seen|
      tsn_trust(home, lenovo, dana, "trusted")
      tsn_changes(home, seen, lenovo).should be_empty
      seen.read(lenovo.fingerprint).not_nil!.map(&.subject).should eq([dana.fingerprint])

      tsn_trust(home, studio, erin, "verified")
      tsn_changes(home, seen, lenovo).should eq([%("Erin" #{erin.short}: verified by studio-mac)])
      # Asking is not looking: it is said again until the look is kept.
      tsn_changes(home, seen, lenovo).should eq([%("Erin" #{erin.short}: verified by studio-mac)])

      seen.saw!(lenovo.fingerprint, tsn_standing(home, lenovo)).should be_true
      tsn_changes(home, seen, lenovo).should be_empty
    end
  end

  it "names a person removed since the look, plain, and one raised or lowered" do
    lenovo, studio, dana, erin = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana"), TsnKey.new("Erin")
    tsn_home(lenovo, studio) do |home, seen|
      tsn_trust(home, lenovo, dana, "trusted")
      tsn_trust(home, lenovo, erin, "verified")
      tsn_changes(home, seen, lenovo).should be_empty

      tsn_trust(home, studio, dana, "none")
      tsn_trust(home, studio, erin, "trusted")
      tsn_changes(home, seen, lenovo).should eq(["Dana #{dana.short}: removed by studio-mac",
                                                 "Erin #{erin.short}: raised to trusted by studio-mac"])
    end
  end

  it "says whose key ended when that is why a level fell" do
    lenovo, studio, dana = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana")
    tsn_home(lenovo, studio) do |home, seen|
      tsn_trust(home, studio, dana, "trusted")
      tsn_changes(home, seen, lenovo).should be_empty
      Burl::Identity::Link.revoke_key!(home.db, lenovo, studio.fingerprint)
      tsn_changes(home, seen, lenovo).should eq(["Dana #{dana.short}: removed, studio-mac's key ended"])
    end
  end

  it "names an agent whose guidance starts or stops counting, by the certified name" do
    lenovo, studio = TsnKey.new("lenovo"), TsnKey.new("studio-mac")
    tsn_home(lenovo, studio) do |home, seen|
      bot = tsn_agent(home, "lane-a", studio)
      tsn_changes(home, seen, lenovo).should be_empty
      Burl::Identity::Trust.record!(home.db, studio, bot, "guidance")
      tsn_changes(home, seen, lenovo).should eq(["lane-a (agent): its guidance counts, by studio-mac"])

      seen.saw!(lenovo.fingerprint, tsn_standing(home, lenovo)).should be_true
      Burl::Identity::Trust.record!(home.db, studio, bot, "none")
      tsn_changes(home, seen, lenovo).should eq(["lane-a (agent): its guidance stops counting, by studio-mac"])
    end
  end

  it "keeps one person's level without taking in a change not yet seen" do
    lenovo, studio, dana, erin = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana"), TsnKey.new("Erin")
    tsn_home(lenovo, studio) do |home, seen|
      tsn_trust(home, lenovo, dana, "verified")
      tsn_changes(home, seen, lenovo).should be_empty

      tsn_trust(home, studio, erin, "trusted")
      tsn_trust(home, lenovo, dana, "trusted")
      now = tsn_standing(home, lenovo).find! { |kept| kept.subject == dana.fingerprint }
      seen.saw_one!(lenovo.fingerprint, dana.fingerprint, now).should be_true
      tsn_changes(home, seen, lenovo).should eq([%("Erin" #{erin.short}: trusted by studio-mac)])

      tsn_trust(home, lenovo, dana, "none")
      seen.saw_one!(lenovo.fingerprint, dana.fingerprint, nil).should be_true
      tsn_changes(home, seen, lenovo).should eq([%("Erin" #{erin.short}: trusted by studio-mac)])
    end
  end

  it "reads nothing and writes nothing with no key for the notebook" do
    lenovo, studio, dana = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana")
    tsn_home(lenovo, studio) do |home, seen, dir|
      tsn_trust(home, lenovo, dana, "trusted")
      tsn_changes(home, seen, nil).should be_empty
      Dir.exists?(dir).should be_false
    end
  end

  it "starts again as seen when the levels are read as another key" do
    lenovo, studio, dana, erin = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana"), TsnKey.new("Erin")
    tsn_home(lenovo, studio) do |home, seen|
      tsn_trust(home, lenovo, dana, "trusted")
      tsn_changes(home, seen, lenovo).should be_empty
      tsn_trust(home, studio, erin, "trusted")
      seen.read(studio.fingerprint).should be_nil
      tsn_changes(home, seen, studio).should be_empty
      seen.read(studio.fingerprint).should_not be_nil
      seen.read(lenovo.fingerprint).should be_nil
    end
  end

  it "keeps a copy of the notebook at another path apart" do
    lenovo, studio, dana = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana")
    tsn_home(lenovo, studio) do |home, seen, dir|
      tsn_changes(home, seen, lenovo).should be_empty
      other = Burl::Identity::TrustSeen.new(Burl::Identity::Link.notebook_of(home.db).not_nil!, "#{home.path}.copy", dir)
      other.read(lenovo.fingerprint).should be_nil
      tsn_trust(home, studio, dana, "trusted")
      tsn_changes(home, other, lenovo).should be_empty
      tsn_changes(home, seen, lenovo).size.should eq(1)
      Dir.children(dir).size.should eq(2)
    end
  end

  it "reads a damaged file as not seen yet, says nothing once, and works from then on" do
    lenovo, studio, dana, erin = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana"), TsnKey.new("Erin")
    tsn_home(lenovo, studio) do |home, seen|
      tsn_trust(home, lenovo, dana, "trusted")
      tsn_changes(home, seen, lenovo).should be_empty
      good = File.read(seen.path)
      [good.rchop, good + "junk\n", good.sub("trusted", "owner"), "", good.sub("SHA256:", "SHA1:")].each do |bad|
        File.write(seen.path, bad)
        seen.read(lenovo.fingerprint).should be_nil
      end
      tsn_trust(home, studio, erin, "trusted")
      tsn_changes(home, seen, lenovo).should be_empty
      File.read(seen.path).should_not eq(good)
      tsn_trust(home, studio, erin, "verified")
      tsn_changes(home, seen, lenovo).should eq(["Erin #{erin.short}: lowered to verified by studio-mac"])
    end
  end

  it "says no, keeps the old file and goes on naming the change when the look cannot be written" do
    lenovo, studio, dana = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana")
    tsn_home(lenovo, studio) do |home, seen, dir|
      tsn_changes(home, seen, lenovo).should be_empty
      kept = File.read(seen.path)
      tsn_trust(home, studio, dana, "trusted")
      # A folder that takes no new file makes the write fail.
      pending!("permissions do not hold this user back") if LibC.getuid == 0
      File.chmod(dir, 0o500)
      begin
        seen.saw!(lenovo.fingerprint, tsn_standing(home, lenovo)).should be_false
        seen.saw_one!(lenovo.fingerprint, dana.fingerprint, nil).should be_false
      ensure
        File.chmod(dir, 0o700)
      end
      File.read(seen.path).should eq(kept)
      Dir.children(dir).size.should eq(1)
      tsn_changes(home, seen, lenovo).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
    end
  end

  it "says nothing and writes nothing while the file is there and cannot be read, and names the change afterwards" do
    lenovo, studio, dana = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana")
    tsn_home(lenovo, studio) do |home, seen|
      pending!("permissions do not hold this user back") if LibC.getuid == 0
      tsn_changes(home, seen, lenovo).should be_empty
      kept = File.read(seen.path)
      tsn_trust(home, studio, dana, "trusted")
      File.chmod(seen.path, 0o000)
      begin
        expect_raises(File::Error) { seen.read(lenovo.fingerprint) }
        expect_raises(File::Error) { tsn_changes(home, seen, lenovo) }
        seen.saw_one!(lenovo.fingerprint, dana.fingerprint, nil).should be_false
      ensure
        File.chmod(seen.path, 0o600)
      end
      File.read(seen.path).should eq(kept)
      tsn_changes(home, seen, lenovo).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
    end
  end

  it "keeps the people named as given and every other entry as it was" do
    lenovo, studio = TsnKey.new("lenovo"), TsnKey.new("studio-mac")
    dana, erin, cy = TsnKey.new("Dana"), TsnKey.new("Erin"), TsnKey.new("Cy")
    tsn_home(lenovo, studio) do |home, seen|
      tsn_trust(home, studio, cy, "trusted")
      tsn_changes(home, seen, lenovo).should be_empty
      tsn_trust(home, studio, dana, "trusted")
      tsn_trust(home, studio, erin, "trusted")
      tsn_trust(home, studio, cy, "none")
      standing = tsn_standing(home, lenovo)
      given = {dana.fingerprint => standing.find { |kept| kept.subject == dana.fingerprint },
               cy.fingerprint   => nil.as(Burl::Identity::TrustChanges::Kept?)}
      seen.saw_some!(lenovo.fingerprint, given).should be_true
      tsn_changes(home, seen, lenovo).should eq([%("Erin" #{erin.short}: trusted by studio-mac)])
      File.delete(seen.path)
      seen.saw_some!(lenovo.fingerprint, given).should be_false
    end
  end

  it "has no limit on how many people it keeps" do
    lenovo = TsnKey.new("lenovo")
    with_scratch_path("") do |dir|
      seen = Burl::Identity::TrustSeen.new("0123456789abcdef0123456789abcdef", "/nowhere/big.burl", dir)
      many = (1..5000).map do |n|
        subject = "SHA256:#{n.to_s.rjust(43, 'A')}"
        Burl::Identity::TrustChanges::Kept.new(subject, "trusted", lenovo.fingerprint, nil)
      end
      seen.saw!(lenovo.fingerprint, many).should be_true
      seen.read(lenovo.fingerprint).not_nil!.size.should eq(5000)
    end
  end

  it "writes a file only its owner can read, with nothing left beside it" do
    lenovo, studio = TsnKey.new("lenovo"), TsnKey.new("studio-mac")
    tsn_home(lenovo, studio) do |home, seen, dir|
      tsn_changes(home, seen, lenovo).should be_empty
      File.info(seen.path).permissions.value.should eq(0o600)
      Dir.children(dir).should eq([File.basename(seen.path)])
    end
  end

  it "has a stamp that moves when a trust record or a revocation lands, and not otherwise" do
    lenovo, studio, dana = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana")
    tsn_home(lenovo, studio) do |home, _seen|
      first = Burl::Identity::TrustSeen.stamp(home.db)
      Burl::Notes.new(home.db).create(nil, "A note", body: "text")
      Burl::Identity::TrustSeen.stamp(home.db).should eq(first)
      tsn_trust(home, studio, dana, "trusted")
      second = Burl::Identity::TrustSeen.stamp(home.db)
      second.should_not eq(first)
      Burl::Identity::Link.revoke_key!(home.db, lenovo, studio.fingerprint)
      Burl::Identity::TrustSeen.stamp(home.db).should_not eq(second)
    end
  end

  it "changes no level, whatever the file holds" do
    lenovo, studio, dana, erin = TsnKey.new("lenovo"), TsnKey.new("studio-mac"), TsnKey.new("Dana"), TsnKey.new("Erin")
    tsn_home(lenovo, studio) do |home, seen|
      tsn_trust(home, lenovo, dana, "verified")
      claimed = [Burl::Identity::TrustChanges::Kept.new(dana.fingerprint, "trusted", lenovo.fingerprint, nil),
                 Burl::Identity::TrustChanges::Kept.new(erin.fingerprint, "trusted", lenovo.fingerprint, nil)]
      seen.saw!(lenovo.fingerprint, claimed).should be_true
      Burl::Identity::Trust.level_of(home.db, dana.fingerprint, lenovo.fingerprint).should eq("verified")
      Burl::Identity::Trust.level_of(home.db, erin.fingerprint, lenovo.fingerprint).should be_nil
      Burl::Identity::Trust.people(home.db, lenovo.fingerprint).map(&.level).should eq(["verified"])
    end
  end
end
