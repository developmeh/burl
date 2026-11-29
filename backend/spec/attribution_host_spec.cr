require "./spec_helper"
# `IdentitySpecAgent`, a real OpenSSH agent. Crystal loads a file once, so
# the full suite runs identity_spec's examples once.
require "./identity_spec"

# Plan 411 backlog (burl-support2, 2026-11-18, on lane-identity's
# 20914eb2): a host name is a claim anyone can write. A drained copy can
# record any host string, and host names are easy to guess, so in a file
# this machine signs, an unsigned write that names this machine's host is
# not proof that you wrote it. "You" then needs a signature that
# verifies, from this machine's root or a root linked with it. The host
# match stays only for a file that signs nothing, where it is all there is.

# One machine: an agent holding its key, an identity store that signs
# every file with it, and its host name.
private class HostSpecMachine
  getter agent : IdentitySpecAgent
  getter store : Burl::Identity::Store
  getter host : String

  def initialize(@host : String)
    @agent = IdentitySpecAgent.new
    key = @agent.keygen("ed25519", "burl_ed25519")
    @agent.add(key)
    root = @agent.root(key, @host)
    @store = @agent.store
    @store.update! { |config| config.global = root }
  end

  # Runs the block as this machine, signing or not.
  def acting(signing : Bool = true, &)
    saved_identity = Burl::Attribution.identity
    saved_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
    Burl::Attribution.identity = signing ? @store : nil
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

# A write row for `line`'s current text that claims `host` and carries no
# signature: what a copy that forges this machine's name records.
private def plant_unsigned(db : Burl::Database, line : Burl::Blocks::Block, write_id : String, host : String) : Nil
  hash = Burl::Attribution.content_hash(line.stable_id, line.text, line.rich_spans)
  db.db.exec("INSERT INTO attribution_writes (write_id, author, client, host) VALUES (?, ?, 'ui', ?)",
    write_id, host, host)
  db.db.exec("INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES (?, ?, 0, ?)",
    line.stable_id, hash, write_id)
end

private def host_card(db : Burl::Database, note_id : Int64) : Burl::Attribution::LineAuthor
  line = Burl::Blocks.new(db.db).of(note_id).first
  Burl::Attribution.line_author(db.db, line.stable_id, line.text, line.rich_spans).not_nil!
end

describe "Burl::Attribution.line_author and this machine's host name" do
  it "reads a drained unsigned write that names this host as that host, in a file this machine signs" do
    lenovo = HostSpecMachine.new("lenovo")
    begin
      with_scratch_path do |home_path|
        with_scratch_path do |copy_path|
          home = Burl::Database.create(home_path)
          begin
            note = lenovo.acting { Burl::Notes.new(home.db, writer: lenovo.writer).create(nil, "Home", body: "signed at home") }
            home.save
            home.publish_copy_to(copy_path)
            # The copy is edited by something that writes lenovo's name and
            # signs nothing: no identity store, so no signature.
            copy = Burl::Database.open(copy_path)
            begin
              lenovo.acting(signing: false) do
                Burl::Notes.new(copy.db, writer: lenovo.writer).set_body(note.id, "forged in the copy")
              end
              copy.save
            ensure
              copy.close
            end
            home.import_from!(copy_path)

            lenovo.acting do
              card = host_card(home, note.id)
              card.signed.should be_false
              card.kind.should eq(Burl::Attribution::Kind::OtherHost)
              card.name.should eq("lenovo")
            end
          ensure
            home.close
          end
        end
      end
    ensure
      lenovo.close
    end
  end

  # The forged row arrives after the real one, for the same text. "You
  # first" has to mean a write that is yours, not a row that names your
  # host, or the later forgery would hide your own signed write.
  it "still names you when an unsigned row naming this host arrived after your signed one" do
    lenovo = HostSpecMachine.new("lenovo")
    begin
      with_scratch_path do |home_path|
        with_scratch_path do |copy_path|
          home = Burl::Database.create(home_path)
          begin
            note = lenovo.acting { Burl::Notes.new(home.db, writer: lenovo.writer).create(nil, "Home", body: "signed at home") }
            home.save
            home.publish_copy_to(copy_path)
            copy = Burl::Database.open(copy_path)
            begin
              plant_unsigned(copy, Burl::Blocks.new(copy.db).of(note.id).first, "w-forged", "lenovo")
              copy.save
            ensure
              copy.close
            end
            home.import_from!(copy_path)

            lenovo.acting do
              card = host_card(home, note.id)
              card.kind.should eq(Burl::Attribution::Kind::You)
              card.signed.should be_true
            end
          ensure
            home.close
          end
        end
      end
    ensure
      lenovo.close
    end
  end

  # Control: with nothing signing, the host name is the only evidence,
  # and a person's write from this host still reads as you.
  it "keeps the host match for a file that signs nothing" do
    with_test_db do |db|
      saved = ENV[Burl::Attribution::HOST_ENV_VAR]?
      ENV[Burl::Attribution::HOST_ENV_VAR] = "lenovo"
      begin
        writer = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")
        note = Burl::Notes.new(db.db, writer: writer).create(nil, "Unsigned", body: "written here")
        card = host_card(db, note.id)
        card.signed.should be_false
        card.kind.should eq(Burl::Attribution::Kind::You)
      ensure
        saved ? (ENV[Burl::Attribution::HOST_ENV_VAR] = saved) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
      end
    end
  end
end
