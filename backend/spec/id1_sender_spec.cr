require "./spec_helper"
# `IdentitySpecAgent`, a real OpenSSH agent per machine.
require "./identity_spec"

# Plan 411, SLICE ID1-SENDER (note 1108): a copy that comes home names its
# sender by its machine's key. The Mac signs its copy's live root
# (`Identity::RootSign.sign_live!`), and home records the sender under the
# Mac root's fingerprint when that signature holds, and under the copy's
# lineage token when it does not. Helpers are prefixed `i1s_`, since every
# backend spec shares one binary.

private class I1sMachine
  getter agent : IdentitySpecAgent
  getter root : Burl::Identity::Root
  getter store : Burl::Identity::Store
  getter host : String

  def initialize(@host : String)
    @agent = IdentitySpecAgent.new
    key = @agent.keygen("ed25519", "burl_ed25519")
    @agent.add(key)
    @root = @agent.root(key, @host)
    @store = @agent.store
    root = @root
    @store.update! { |config| config.global = root }
  end

  def acting(&)
    saved_identity = Burl::Attribution.identity
    saved_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
    Burl::Attribution.identity = @store
    ENV[Burl::Attribution::HOST_ENV_VAR] = @host
    begin
      yield
    ensure
      Burl::Attribution.identity = saved_identity
      saved_host ? (ENV[Burl::Attribution::HOST_ENV_VAR] = saved_host) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
    end
  end

  def writer : Burl::Attribution::Writer
    Burl::Attribution::Writer.new(@host, "ui", @host)
  end

  def close : Nil
    @agent.close
  end
end

private def i1s_machines(&)
  lenovo = I1sMachine.new("lenovo")
  mac = I1sMachine.new("pauls-mbp")
  begin
    yield lenovo, mac
  ensure
    lenovo.close
    mac.close
  end
end

# Home on lenovo, with Alpha; a copy published for the Mac.
private def i1s_home(lenovo : I1sMachine, &)
  with_scratch_path do |home_path|
    home = Burl::Database.create(home_path)
    begin
      lenovo.acting { Burl::Notes.new(home.db, writer: lenovo.writer).create(nil, "Alpha", body: "one") }
      home.save
      yield home
    ensure
      home.close
    end
  end
end

# The Mac edits copy `copy_path` and, when `sign` is set, signs its live
# root as the Mac would once the copy sits idle.
private def i1s_mac_edits(mac : I1sMachine, copy_path : String, text : String, sign : Bool = true) : Bool
  signed = false
  copy = Burl::Database.open(copy_path)
  begin
    mac.acting do
      notes = Burl::Notes.new(copy.db, writer: mac.writer)
      notes.create(nil, text, body: text)
      copy.save
      signed = Burl::Identity::RootSign.sign_live!(copy) if sign
    end
    copy.save
  ensure
    copy.close
  end
  signed
end

private def i1s_newest_import(home : Burl::Database) : String
  home.db.query_one("SELECT import_id FROM imports ORDER BY started_at DESC, rowid DESC LIMIT 1", as: String)
end

# Links lenovo and the Mac in `home`, each half signed by its own machine, as
# Link a machine does on each side.
private def i1s_link(home : Burl::Database, lenovo : I1sMachine, mac : I1sMachine) : Nil
  Burl::WriteTransaction.open(home.db) do |conn|
    [lenovo.root, mac.root].each { |root| Burl::Identity.record_root!(conn, root) }
  end
  Burl::Identity::Link.sign_half!(home.db, lenovo.store.signer(lenovo.root), mac.root.fingerprint)
  Burl::Identity::Link.sign_half!(home.db, mac.store.signer(mac.root), lenovo.root.fingerprint)
  Burl::Identity::Link.linked?(home.db, lenovo.root.fingerprint, mac.root.fingerprint).should be_true
end

describe "ID1-SENDER: a copy's sender is the machine whose key signed it (plan 411, note 1108)" do
  it "records the Mac's copy under the Mac root's fingerprint, named as the Mac names itself" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          i1s_mac_edits(mac, copy_path, "From the Mac").should be_true
          home.import_from!(copy_path)
          import_id = i1s_newest_import(home)
          Burl::Senders.token_for(home.db, import_id).should eq(mac.root.fingerprint)
          Burl::Senders.all(home.db).map(&.token).should eq([mac.root.fingerprint])
          home.db.using_connection { |conn| Burl::Attribution.import_author(conn, import_id) }.should eq("pauls-mbp")
        end
      end
    end
  end

  it "makes two copies from the Mac, with different lineage tokens, one sender" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        with_scratch_path do |first|
          with_scratch_path do |second|
            home.publish_copy_to(first)
            home.publish_copy_to(second)
            i1s_mac_edits(mac, first, "First from the Mac")
            i1s_mac_edits(mac, second, "Second from the Mac")
            home.import_from!(first)
            home.import_from!(second)
            Burl::Senders.all(home.db).map(&.token).should eq([mac.root.fingerprint])
          end
        end
      end
    end
  end

  it "keeps the lineage token for a copy whose root nobody signed" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        with_scratch_path do |copy_path|
          copy_id = home.publish_copy_to(copy_path)
          i1s_mac_edits(mac, copy_path, "Unsigned", sign: false)
          home.import_from!(copy_path)
          Burl::Senders.token_for(home.db, i1s_newest_import(home)).should eq(copy_id)
          Burl::Senders.all(home.db).map(&.token).should eq([copy_id])
        end
      end
    end
  end

  it "keeps the lineage token, never the claimed key, when the signature does not verify" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        with_scratch_path do |copy_path|
          copy_id = home.publish_copy_to(copy_path)
          i1s_mac_edits(mac, copy_path, "Forged")
          copy = Burl::Database.open(copy_path)
          begin
            copy.db.exec "UPDATE root_signatures SET signature = zeroblob(64)"
            copy.save
          ensure
            copy.close
          end
          home.import_from!(copy_path)
          Burl::Senders.all(home.db).map(&.token).should eq([copy_id])
          # The forged row may travel home with the identity tables; it is
          # checked on every read, so it names nobody.
          Burl::Senders.token_for(home.db, i1s_newest_import(home)).should eq(copy_id)
        end
      end
    end
  end

  it "does not count a signature made for another notebook" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          i1s_mac_edits(mac, copy_path, "Elsewhere", sign: false)
          copy = Burl::Database.open(copy_path)
          begin
            live = copy.merkle.root_hash
            signature = mac.store.signer(mac.root).sign(Burl::Identity::RootSign.statement("another-notebook", live))
            Burl::WriteTransaction.open(copy.db) do |tx|
              Burl::Identity.record_root!(tx, mac.root)
              Burl::Identity::RootSign.insert!(tx, live, mac.root.fingerprint, signature)
            end
            copy.save
          ensure
            copy.close
          end
          home.import_from!(copy_path)
          Burl::Senders.all(home.db).map(&.token).should_not contain(mac.root.fingerprint)
        end
      end
    end
  end
end

describe "ID1-SENDER: a copy sent home by objects names its machine (burl-coordinator, 2026-12-08)" do
  it "carries the root signature in a by-diff send, so the sender is the Mac's key" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          i1s_mac_edits(mac, copy_path, "Sent from the Mac").should be_true
          copy = Burl::Database.open(copy_path)
          begin
            held = [Burl::Merkle.hex(copy.db.query_one("SELECT fork_root FROM published_copies WHERE is_copy = 1", as: Bytes))]
            up = Burl::SyncExchange.up(copy, held, true)
            up.identity.map(&.table).should contain("root_signatures")
            Burl::SyncExchange.lacking(home, up).should eq([] of String)
            pin = Burl::SyncExchange.ingest_up!(home, up)
            begin
              Burl::Import.apply_objects!(home, up, "sender")
            ensure
              Burl::SyncExchange.release_up!(home, pin)
              home.save
            end
          ensure
            copy.close
          end
          Burl::Senders.token_for(home.db, i1s_newest_import(home)).should eq(mac.root.fingerprint)
        end
      end
    end
  end
end

describe "ID1-SENDER: a copy signs its live root, best-effort (burl-coordinator, 2026-12-08)" do
  it "signs only a copy, only with identity on, and once per root" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        lenovo.acting { Burl::Identity::RootSign.sign_live!(home).should be_false }
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Identity::RootSign.sign_live!(copy).should be_false # identity off
            mac.acting do
              Burl::Identity::RootSign.sign_live!(copy).should be_true
              Burl::Identity::RootSign.sign_live!(copy).should be_false # already signed
            end
            copy.db.scalar("SELECT COUNT(*) FROM root_signatures").should eq(1)
          ensure
            copy.close
          end
        end
      end
    end
  end

  # REVIEW 2383, Paul's answer (a): "2367 holds". Linking a machine grants
  # its sender nothing; trusting it once covers every later copy from it.
  it "keeps a linked machine's sender not trusted on arrival" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        i1s_link(home, lenovo, mac)
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          i1s_mac_edits(mac, copy_path, "From the linked Mac").should be_true
          home.import_from!(copy_path)
          sender = Burl::Senders.all(home.db).find! { |s| s.token == mac.root.fingerprint }
          sender.trusted.should be_false
          sender.policy.should eq("guarded")
        end
      end
    end
  end

  it "trusts every later copy from the Mac once its sender is trusted" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        with_scratch_path do |first|
          with_scratch_path do |second|
            home.publish_copy_to(first)
            home.publish_copy_to(second)
            i1s_mac_edits(mac, first, "First from the Mac")
            i1s_mac_edits(mac, second, "Second from the Mac")
            home.import_from!(first)
            home.db.using_connection { |conn| Burl::Senders.trust!(conn, mac.root.fingerprint) }
            home.import_from!(second)
            Burl::Senders.token_for(home.db, i1s_newest_import(home)).should eq(mac.root.fingerprint)
            Burl::Senders.all(home.db).map { |s| {s.token, s.trusted} }.should eq([{mac.root.fingerprint, true}])
          end
        end
      end
    end
  end

  # Paul's answer 6, with the sender ID1-SENDER finds: a carried shortcut
  # from a copy the Mac signed names the Mac, as the Mac names itself,
  # over the host the caller gives.
  it "names the Mac as a carried shortcut's origin when its key signed the copy" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            alpha = Burl::Notes.new(copy.db).all.find! { |n| n.title == "Alpha" }
            Burl::Attachments.new(copy.db).add_shortcut(alpha.id, "/Users/paul/huge.mov")
            copy.save
          ensure
            copy.close
          end
          i1s_mac_edits(mac, copy_path, "From the Mac").should be_true
          Burl::Import.apply!(home, copy_path, origin: "paul-mac")
          home.db.scalar("SELECT origin FROM shortcuts").should eq("pauls-mbp (name not checked)")
        end
      end
    end
  end

  it "writes nothing, and says so, when the agent will not sign" do
    i1s_machines do |lenovo, mac|
      i1s_home(lenovo) do |home|
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          # No agent, and the key file out of reach of the file signer.
          File.rename(mac.root.key_path, "#{mac.root.key_path}.away")
          saved = Burl::Attribution.identity
          Burl::Attribution.identity = mac.agent.store("/nonexistent/agent.sock")
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Identity::RootSign.sign_live!(copy).should be_false
            Burl::Attribution.identity = saved
            copy.db.scalar("SELECT COUNT(*) FROM root_signatures").should eq(0)
          ensure
            copy.close
          end
        end
      end
    end
  end
end
