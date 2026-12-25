require "./spec_helper"
require "../src/burl/cli"

# REVIEW 3054: a copy's report names each person or agent whose trust level
# is different after it lands, and the result of taking it carries the same
# rows. lenovo is home; studio-mac is linked with it; Dana is another
# person; stranger is a computer nobody here is linked with. Each signs
# with a raw Ed25519 key, as a key file would. Helpers are prefixed
# `Tcr`/`tcr_`: every backend spec shares one binary.

private class TcrKey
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

# Runs the block with an identity store set by the block given to it.
private def tcr_store(setup : Burl::Identity::Config ->, &)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    store = Burl::Identity::Store.new(dir)
    store.update! { |config| setup.call(config) }
    saved = Burl::Attribution.identity
    Burl::Attribution.identity = store
    begin
      yield
    ensure
      Burl::Attribution.identity = saved
    end
  end
end

# Runs the block reading as `machine` for every file.
private def tcr_as(machine : TcrKey, &)
  root = machine.root
  tcr_store(->(config : Burl::Identity::Config) { config.global = root; nil }) { yield }
end

private def tcr_roots(db : Burl::Database, *machines : TcrKey) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    machines.each { |m| Burl::Identity.record_root!(conn, m.root) }
  end
end

private def tcr_link(db : Burl::Database, a : TcrKey, b : TcrKey) : Nil
  tcr_roots(db, a, b)
  Burl::Identity::Link.sign_half!(db.db, a, b.fingerprint)
  Burl::Identity::Link.sign_half!(db.db, b, a.fingerprint)
end

private def tcr_trust(db : Burl::Database, signer : TcrKey, subject : TcrKey, level : String) : Nil
  Burl::Identity::Trust.record!(db.db, signer, subject.fingerprint, level,
    key: subject.root.public_key, name: subject.root.name)
end

# An agent's key in `db` under `name`, certified by `certifier` when one
# is given. Answers its fingerprint.
private def tcr_agent(db : Burl::Database, name : String, certifier : TcrKey? = nil) : String
  public_key = OpenSSL::PKey::Ed25519.generate.raw_public_key
  fingerprint = Burl::Identity.fingerprint(public_key)
  Burl::WriteTransaction.open(db.db) do |conn|
    conn.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'alias')",
      fingerprint, public_key, name)
    if certifier
      signature = certifier.sign(Burl::Identity::Alias.statement(certifier.fingerprint, public_key, name))
      conn.exec(<<-SQL, fingerprint, certifier.fingerprint, name, signature)
        INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature)
        VALUES (?, ?, ?, ?)
        SQL
    end
  end
  fingerprint
end

# lenovo's home with a note. Yields home and the note's id.
private def tcr_home(&)
  with_test_db do |home|
    plan = Burl::Notes.new(home.db).create(nil, "Plan", body: "plan line")
    yield home, plan.id
  end
end

# A fork of the note at `path`, changed by the block. With `edit`, a line
# of it is set to `edit` too, so the copy's notes differ from home's.
private def tcr_fork(home : Burl::Database, note_id : Int64, path : String,
                     edit : String? = "edited in the fork", &) : Nil
  home.save
  Burl::Fork.write!(home, note_id, path)
  fork = Burl::Database.open(path)
  begin
    if text = edit
      blocks = Burl::Blocks.new(fork.db)
      note = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Plan" }
      blocks.set_text(blocks.of(note.id)[0].stable_id, text)
    end
    yield fork
    fork.save
  ensure
    fork.close
  end
end

private def tcr_rows(report : Burl::Import::Report) : Array(String)
  report.identity_trust.map(&.row_text)
end

private def tcr_level(db : Burl::Database, home : TcrKey, subject : String) : String?
  Burl::Identity::Trust.level_of(db.db, subject, home.fingerprint)
end

describe "a copy's report names whose trust level changes" do
  it "names a person a linked computer added as trusted, in quotes when the key is new here" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) { |fork| tcr_trust(fork, studio, dana, "trusted") }
        tcr_as(lenovo) do
          report = home.import_report(path)
          tcr_rows(report).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
          report.trust_line.should eq("1 trust change(s)")
          report.identity_trust.first.gains_trusted?.should be_true
          report.empty?.should be_false
          tcr_level(home, lenovo, dana.fingerprint).should be_nil

          result = home.import_from!(path)
          result.identity_trust.map(&.row_text).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
          tcr_level(home, lenovo, dana.fingerprint).should eq("trusted")
        end
      end
    end
  end

  it "draws a name this file already held without quotes, and says verified" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      tcr_roots(home, dana)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) { |fork| tcr_trust(fork, studio, dana, "verified") }
        tcr_as(lenovo) do
          report = home.import_report(path)
          tcr_rows(report).should eq(["Dana #{dana.short}: verified by studio-mac"])
          report.identity_trust.first.gains_trusted?.should be_false
        end
      end
    end
  end

  it "says raised, lowered and removed for a person this file already trusts" do
    lenovo, studio = TcrKey.new("lenovo"), TcrKey.new("studio-mac")
    up, down, gone = TcrKey.new("Ana"), TcrKey.new("Ben"), TcrKey.new("Cy")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      tcr_trust(home, lenovo, up, "verified")
      tcr_trust(home, lenovo, down, "trusted")
      tcr_trust(home, lenovo, gone, "trusted")
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) do |fork|
          tcr_trust(fork, studio, up, "trusted")
          tcr_trust(fork, studio, down, "verified")
          tcr_trust(fork, studio, gone, "none")
        end
        tcr_as(lenovo) do
          report = home.import_report(path)
          tcr_rows(report).should eq([
            "Ana #{up.short}: raised to trusted by studio-mac",
            "Ben #{down.short}: lowered to verified by studio-mac",
            "Cy #{gone.short}: removed by studio-mac",
          ])
          report.trust_line.should eq("3 trust change(s)")
          # One pass over many keys reads what one key at a time reads,
          # before the copy lands and after.
          keys = [up, down, gone, studio, lenovo].map(&.fingerprint)
          2.times do
            many = Burl::Identity::Trust.standings(home.db, keys, lenovo.fingerprint)
            keys.each { |key| many[key][0].should eq(tcr_level(home, lenovo, key)) }
            home.import_from!(path)
          end
          Burl::Identity::Trust.standings(home.db, keys, lenovo.fingerprint)[gone.fingerprint].should eq({nil, studio.fingerprint})
        end
      end
    end
  end

  it "has no row for a record that does not count here, or that leaves the level as it is" do
    lenovo, studio, stranger = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("stranger")
    dana, eve = TcrKey.new("Dana"), TcrKey.new("Eve")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      tcr_trust(home, lenovo, dana, "trusted")
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) do |fork|
          # By a computer this one is not linked with.
          tcr_roots(fork, stranger)
          tcr_trust(fork, stranger, eve, "trusted")
          # The level Dana already has.
          tcr_trust(fork, studio, dana, "trusted")
          # A signature that does not verify.
          fork.db.exec(<<-SQL, studio.fingerprint, eve.fingerprint, Bytes.new(64, 7_u8))
            INSERT INTO trust_records (signer_fingerprint, subject_fingerprint, level, counter, signature)
            VALUES (?, ?, 'trusted', 9, ?)
            SQL
        end
        tcr_as(lenovo) do
          report = home.import_report(path)
          tcr_rows(report).should be_empty
          report.trust_line.should be_nil
        end
      end
      # The presence control: such a copy with one record that counts.
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) { |fork| tcr_trust(fork, studio, eve, "trusted") }
        tcr_as(lenovo) { tcr_rows(home.import_report(path)).size.should eq(1) }
      end
    end
  end

  it "names nobody with identity off" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) { |fork| tcr_trust(fork, studio, dana, "trusted") }
        tcr_store(->(_config : Burl::Identity::Config) { nil }) do
          tcr_rows(home.import_report(path)).should be_empty
          home.import_from!(path).identity_trust.should be_empty
        end
      end
    end
  end

  it "reads the levels as the key pinned for the home file, in the report too" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) { |fork| tcr_trust(fork, studio, dana, "trusted") }
        root = lenovo.root
        file = home.path
        tcr_store(->(config : Burl::Identity::Config) { config.pin!(file, root); nil }) do
          tcr_rows(home.import_report(path)).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
        end
      end
    end
  end

  it "names the people a link half in the copy makes count" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      # Home holds its own half and studio-mac's record; the copy brings
      # studio-mac's half.
      tcr_roots(home, lenovo, studio)
      Burl::Identity::Link.sign_half!(home.db, lenovo, studio.fingerprint)
      tcr_trust(home, studio, dana, "trusted")
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) do |fork|
          Burl::Identity::Link.sign_half!(fork.db, studio, lenovo.fingerprint)
        end
        tcr_as(lenovo) do
          tcr_level(home, lenovo, dana.fingerprint).should be_nil
          report = home.import_report(path)
          tcr_rows(report).should eq(["Dana #{dana.short}: trusted by studio-mac"])
          report.identity_links.size.should eq(1)
        end
      end
    end
  end

  it "says whose key ended when the copy ends the key that gave a level" do
    lenovo, studio, laptop, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("laptop-2"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      tcr_link(home, lenovo, laptop)
      tcr_link(home, laptop, studio)
      tcr_trust(home, studio, dana, "trusted")
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) do |fork|
          Burl::Identity::Link.revoke_key!(fork.db, laptop, studio.fingerprint)
        end
        tcr_as(lenovo) do
          tcr_level(home, lenovo, dana.fingerprint).should eq("trusted")
          report = home.import_report(path)
          tcr_rows(report).should eq(["Dana #{dana.short}: removed, studio-mac's key ended"])
        end
      end
    end
  end

  it "names an agent by the name one of your computers certified, and has no row for a tick on a key nobody of yours certified" do
    lenovo, studio = TcrKey.new("lenovo"), TcrKey.new("studio-mac")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      with_scratch_path do |path|
        certified = bare = ""
        tcr_fork(home, note_id, path) do |fork|
          certified = tcr_agent(fork, "lane-a", studio)
          bare = tcr_agent(fork, "lane-b")
          Burl::Identity::Trust.record!(fork.db, studio, certified, "guidance")
          # A tick for a key that only a row calls an agent's reads as nothing.
          notebook = Burl::Identity::Link.notebook_of(fork.db).not_nil!
          signature = studio.sign(Burl::Identity::Trust.statement(notebook, studio.fingerprint, bare, "guidance", 1_i64))
          fork.db.exec(<<-SQL, studio.fingerprint, bare, signature)
            INSERT INTO trust_records (signer_fingerprint, subject_fingerprint, level, counter, signature)
            VALUES (?, ?, 'guidance', 1, ?)
            SQL
        end
        tcr_as(lenovo) do
          report = home.import_report(path)
          tcr_rows(report).should eq([
            "lane-a (agent): its guidance counts, by studio-mac",
          ])
          report.identity_trust.none?(&.gains_trusted?).should be_true
          home.import_from!(path)
        end
        with_scratch_path do |later|
          tcr_fork(home, note_id, later, edit: "edited again") do |fork|
            Burl::Identity::Trust.record!(fork.db, studio, certified, "none")
          end
          tcr_as(lenovo) do
            tcr_rows(home.import_report(later)).should eq(["lane-a (agent): its guidance stops counting, by studio-mac"])
          end
        end
      end
    end
  end

  it "carries the rows in the result of a copy whose notes have not changed" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path, edit: nil) { |fork| tcr_trust(fork, studio, dana, "trusted") }
        tcr_as(lenovo) do
          result = home.import_from!(path)
          result.identity_trust.map(&.row_text).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
          result.identity_trust.first.sync_text.should eq(%("Dana" #{dana.short} trusted by studio-mac))
          result.identity_trust.first.sync_text(named: false).should eq("#{dana.short} trusted by studio-mac")
          tcr_level(home, lenovo, dana.fingerprint).should eq("trusted")
        end
      end
    end
  end

  it "names them in the report of a copy whose notes have not changed, which is then more than nothing to do" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path, edit: nil) { |fork| tcr_trust(fork, studio, dana, "trusted") }
        tcr_as(lenovo) do
          report = home.import_report(path)
          tcr_rows(report).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
          report.nothing_to_do.should be_false
          report.notes.should be_empty
          report.blocks.should be_empty
          tcr_level(home, lenovo, dana.fingerprint).should be_nil
          home.import_from!(path).nothing_to_do.should be_false
        end
      end
      # With identity off such a copy is nothing to do, as before.
      with_scratch_path do |path|
        tcr_fork(home, note_id, path, edit: nil) { |fork| tcr_trust(fork, studio, TcrKey.new("Eve"), "trusted") }
        tcr_store(->(_config : Burl::Identity::Config) { nil }) do
          home.import_report(path).nothing_to_do.should be_true
        end
      end
    end
  end

  it "names them beside a run record in a copy whose notes have not changed" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path, edit: nil) do |fork|
          tcr_trust(fork, studio, dana, "trusted")
          fork.db.exec "INSERT INTO recipe_runs (recipe_stable_id, scheduled_for, device, outcome, ran_at, recipe_hash, detail) " \
                       "VALUES ('rid', '2026-11-26T07:00', 'studio', 'ran', '2026-11-26T07:00:01.000Z', x'01', '')"
        end
        tcr_as(lenovo) do
          report = home.import_report(path)
          report.runs.should eq(1)
          tcr_rows(report).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
          report.trust_line.should eq("1 trust change(s)")
        end
      end
    end
  end

  it "asks nothing for a copy that arrives over the network, and the records land" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) { |fork| tcr_trust(fork, studio, dana, "trusted") }
        tcr_as(lenovo) do
          home.import_from!(path, from_network: true).identity_trust.should be_empty
          tcr_level(home, lenovo, dana.fingerprint).should eq("trusted")
        end
      end
    end
  end

  it "names an agent's key raised past guidance as the agent, in a person's words" do
    lenovo, studio = TcrKey.new("lenovo"), TcrKey.new("studio-mac")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      agent = tcr_agent(home, "lane-a", studio)
      Burl::Identity::Trust.record!(home.db, studio, agent, "guidance")
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) do |fork|
          # No burl writes this level for an agent's key; a copy can hold it.
          notebook = Burl::Identity::Link.notebook_of(fork.db).not_nil!
          signature = studio.sign(Burl::Identity::Trust.statement(notebook, studio.fingerprint, agent, "trusted", 2_i64))
          fork.db.exec(<<-SQL, studio.fingerprint, agent, signature)
            INSERT INTO trust_records (signer_fingerprint, subject_fingerprint, level, counter, signature)
            VALUES (?, ?, 'trusted', 2, ?)
            SQL
        end
        tcr_as(lenovo) do
          tcr_level(home, lenovo, agent).should eq("guidance")
          report = home.import_report(path)
          tcr_rows(report).should eq(["lane-a (agent): raised to trusted by studio-mac"])
          report.identity_trust.first.gains_trusted?.should be_true
        end
      end
    end
  end

  it "quotes a name the copy gives a key this file held only as an agent's" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      home.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, 'lane-d', 'alias')",
        dana.fingerprint, dana.root.public_key)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) do |fork|
          fork.db.exec("DELETE FROM identity_keys WHERE fingerprint = ? AND kind = 'alias'", dana.fingerprint)
          tcr_trust(fork, studio, dana, "trusted")
        end
        tcr_as(lenovo) do
          tcr_rows(home.import_report(path)).should eq([%("Dana" #{dana.short}: trusted by studio-mac)])
        end
      end
    end
  end

  it "names a level that falls when a copy brings the key that makes a held revocation count" do
    lenovo, studio, laptop, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("laptop-2"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      tcr_link(home, lenovo, laptop)
      tcr_link(home, laptop, studio)
      tcr_trust(home, studio, dana, "trusted")
      Burl::Identity::Link.revoke_key!(home.db, laptop, studio.fingerprint)
      # Home holds the revocation and not the key of the computer that made it.
      home.db.exec("DELETE FROM identity_keys WHERE fingerprint = ?", laptop.fingerprint)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) { |fork| tcr_roots(fork, laptop) }
        tcr_as(lenovo) do
          tcr_level(home, lenovo, dana.fingerprint).should eq("trusted")
          tcr_rows(home.import_report(path)).should eq(["Dana #{dana.short}: removed, studio-mac's key ended"])
        end
      end
    end
  end

  it "names everybody when a copy brings the key that makes a held revocation of this computer's key count" do
    lenovo, laptop, dana, eve = TcrKey.new("lenovo"), TcrKey.new("laptop-2"), TcrKey.new("Dana"), TcrKey.new("Eve")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, laptop)
      tcr_trust(home, lenovo, dana, "trusted")
      tcr_trust(home, lenovo, eve, "verified")
      Burl::Identity::Link.revoke_key!(home.db, laptop, lenovo.fingerprint)
      home.db.exec("DELETE FROM identity_keys WHERE fingerprint = ?", laptop.fingerprint)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) { |fork| tcr_roots(fork, laptop) }
        tcr_as(lenovo) do
          tcr_level(home, lenovo, dana.fingerprint).should eq("trusted")
          tcr_rows(home.import_report(path)).should eq([
            "Dana #{dana.short}: removed, this computer's key ended",
            "Eve #{eve.short}: removed, this computer's key ended",
          ])
        end
      end
    end
  end

  it "prints the trust line and its rows in the terminal's report" do
    lenovo, studio, dana = TcrKey.new("lenovo"), TcrKey.new("studio-mac"), TcrKey.new("Dana")
    tcr_home do |home, note_id|
      tcr_link(home, lenovo, studio)
      with_scratch_path do |path|
        tcr_fork(home, note_id, path) { |fork| tcr_trust(fork, studio, dana, "trusted") }
        home.save
        tcr_as(lenovo) do
          printed = IO::Memory.new
          Burl::CLI.render_report(home.import_report(path), home.path, path, printed)
          printed.to_s.should contain(%(1 trust change(s)\n  trust  "Dana" #{dana.short}: trusted by studio-mac\n))
        end
      end
    end
  end
end

describe Burl::Identity::TrustChanges do
  it "cuts a key to its first four and last three characters, without SHA256:" do
    Burl::Identity::TrustChanges.short_key("SHA256:1YRWabcdefghijklmnopqrstuvwxyz0123456789+8LM").should eq("1YRW...8LM")
  end

  it "says a plain name without its key in the footer's words" do
    change = Burl::Identity::TrustChanges::Change.new("Dana", "1YRW...8LM", false, false, nil, "trusted", "studio-mac")
    change.sync_text.should eq("Dana trusted by studio-mac")
    change.row_text.should eq("Dana 1YRW...8LM: trusted by studio-mac")
  end
end
