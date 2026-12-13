require "./spec_helper"
# `IdentitySpecAgent`, a real OpenSSH agent per machine.
require "./identity_spec"

# Which copies a trusted sender's policy decides for. Helpers are
# prefixed `ssd_`, since every backend spec shares one binary.

private class SsdMachine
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

  def close : Nil
    @agent.close
  end
end

private def ssd_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } || raise "no note titled #{title.inspect}"
end

private def ssd_lines(db : Burl::Database, title : String) : Array(String)
  Burl::Blocks.new(db.db).of(ssd_note(db, title).id).map(&.text)
end

private def ssd_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  blocks.set_text(blocks.of(ssd_note(db, title).id)[index].stable_id, text)
end

# Opens `path`, yields it, then saves and closes it.
private def ssd_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

private def ssd_trust(home : Burl::Database, token : String, policy : String) : Nil
  home.db.using_connection do |conn|
    Burl::Senders.record!(conn, token)
    Burl::Senders.trust!(conn, token)
    Burl::Senders.set_policy!(conn, token, policy)
  end
  home.save
end

describe "Security: who a trusted sender's policy decides for" do
  it "decides nothing for a sender whose machine key is ended" do
    lenovo = SsdMachine.new("lenovo")
    mac = SsdMachine.new("pauls-mbp")
    begin
      with_scratch_path do |home_path|
        home = Burl::Database.create(home_path)
        begin
          lenovo.acting { Burl::Notes.new(home.db).create(nil, "Alpha", body: "one") }
          home.save
          Burl::WriteTransaction.open(home.db) do |conn|
            [lenovo.root, mac.root].each { |root| Burl::Identity.record_root!(conn, root) }
          end
          Burl::Identity::Link.sign_half!(home.db, lenovo.store.signer(lenovo.root), mac.root.fingerprint)
          Burl::Identity::Link.sign_half!(home.db, mac.store.signer(mac.root), lenovo.root.fingerprint)
          home.save
          with_scratch_path do |copy_path|
            home.publish_copy_to(copy_path)
            ssd_trust(home, mac.root.fingerprint, "sender_wins")
            Burl::Identity::Link.revoke_key!(home.db, lenovo.store.signer(lenovo.root), mac.root.fingerprint)
            Burl::Identity::Link.revoked?(home.db, mac.root.fingerprint).should be_true
            ssd_set(home, "Alpha", 0, "one, home's")
            home.save

            ssd_open(copy_path) do |copy|
              mac.acting do
                ssd_set(copy, "Alpha", 0, "one, the ended Mac's")
                copy.save
                Burl::Identity::RootSign.sign_live!(copy).should be_true
              end
            end
            home.import_from!(copy_path)

            import_id = home.db.query_one("SELECT import_id FROM imports ORDER BY started_at DESC, rowid DESC LIMIT 1", as: String)
            Burl::Senders.token_for(home.db, import_id).should eq(mac.root.fingerprint)
            ssd_lines(home, "Alpha")[0].should eq("one, home's")
            home.db.query_one("SELECT COUNT(*) FROM merge_conflicts WHERE decided_by = 'sender_wins'", as: Int64).should eq(0)
          end
        ensure
          home.close
        end
      end
    ensure
      lenovo.close
      mac.close
    end
  end
end
