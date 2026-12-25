require "./spec_helper"
require "../src/burl/cli"
# `IdentitySpecAgent`, a real OpenSSH agent per machine.
require "./identity_spec"

# Plan 2542, SENDERNAME (REVIEW 2708, DESIGN 2715): a sender named by a
# machine's key is shown by the name its key's row carries until a person
# names it, and that name is whatever the copy says. So it is shown with a
# mark, "(name not checked)", and the key's five words are what tells two
# keys apart. Helpers are prefixed `snm_`, since every backend spec shares
# one binary.

private class SnmMachine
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

  def fingerprint : String
    @root.fingerprint
  end

  def close : Nil
    @agent.close
  end
end

# A home with Alpha. Each machine in `names` gets a copy, adds a note to
# it, signs the copy's root with its own key, and the copy is imported.
# Yields home, still open, and the machines in order.
private def snm_arrivals(names : Array(String), &)
  machines = names.map { |name| SnmMachine.new(name) }
  begin
    with_scratch_path do |home_path|
      home = Burl::Database.create(home_path)
      begin
        Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
        home.save
        machines.each_with_index do |machine, i|
          with_scratch_path do |copy_path|
            home.publish_copy_to(copy_path)
            copy = Burl::Database.open(copy_path)
            begin
              machine.acting do
                Burl::Notes.new(copy.db).create(nil, "From machine #{i}", body: "text")
                copy.save
                Burl::Identity::RootSign.sign_live!(copy).should be_true
              end
              copy.save
            ensure
              copy.close
            end
            home.import_from!(copy_path)
          end
        end
        home.save
        yield home, machines
      ensure
        home.close
      end
    end
  ensure
    machines.each(&.close)
  end
end

private def snm_cli(args : Array(String)) : {Int32, String, String}
  said = IO::Memory.new
  err = IO::Memory.new
  code = Burl::CLI.run(args, said, err)
  {code, said.to_s, err.to_s}
end

describe "SENDERNAME: a key-named sender's own name is marked, and its words are its key (plan 2542)" do
  it "makes two keys under one name two senders, with one name and different words" do
    snm_arrivals(["pauls-mbp", "pauls-mbp"]) do |home, machines|
      first, second = machines[0].fingerprint, machines[1].fingerprint
      first.should_not eq(second)
      Burl::Senders.all(home.db).map(&.token).sort.should eq([first, second].sort)
      {Burl::Senders.key_name(home.db, first), Burl::Senders.key_name(home.db, second)}.should eq({"pauls-mbp", "pauls-mbp"})
      Burl::Senders.words(first).should eq(Burl::Identity::Words.for(first))
      Burl::Senders.words(first).should_not eq(Burl::Senders.words(second))
      Burl::Senders.label(home.db, first).should eq("pauls-mbp (name not checked)")
      Burl::Senders.label(home.db, second).should eq("pauls-mbp (name not checked)")
    end
  end

  it "trusts one of two keys under one name and leaves the other not trusted and guarded" do
    snm_arrivals(["pauls-mbp", "pauls-mbp"]) do |home, machines|
      first, second = machines[0].fingerprint, machines[1].fingerprint
      Burl::WriteTransaction.open(home.db) do |conn|
        Burl::Senders.trust!(conn, first)
        Burl::Senders.set_policy!(conn, first, "sender_wins")
      end
      by_token = Burl::Senders.all(home.db).to_h { |s| {s.token, s} }
      Burl::Senders.in_force(home.db, by_token[first]).should eq({true, "sender_wins", false})
      Burl::Senders.in_force(home.db, by_token[second]).should eq({false, "guarded", false})
    end
  end

  it "shows a name a person gave with no mark, and keeps the key's words" do
    snm_arrivals(["pauls-mbp"]) do |home, machines|
      token = machines[0].fingerprint
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Senders.name!(conn, token, "studio laptop") }
      Burl::Senders.label(home.db, token).should eq("studio laptop")
      Burl::Senders.words(token).should eq(Burl::Identity::Words.for(token))
    end
  end

  it "keeps the mark on a sender a person trusts and has not named" do
    snm_arrivals(["pauls-mbp"]) do |home, machines|
      token = machines[0].fingerprint
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Senders.trust!(conn, token) }
      Burl::Senders.label(home.db, token).should eq("pauls-mbp (name not checked)")
    end
  end

  it "gives a copy's id no label of its own and no words" do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
      home.save
      with_scratch_path do |copy_path|
        copy_id = home.publish_copy_to(copy_path)
        Burl::Senders.label(home.db, copy_id).should be_nil
        Burl::Senders.words(copy_id).should be_nil
      end
    end
  end

  # The fixture writes a key row under the Mac's fingerprint with another
  # key's bytes and another name, before the Mac's own row.
  it "reads a key's name only from a row whose key has that fingerprint" do
    snm_arrivals(["pauls-mbp"]) do |home, machines|
      token = machines[0].fingerprint
      home.db.exec "DELETE FROM identity_keys WHERE fingerprint = ?", token
      home.db.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, 'someone else', 'root')",
        token, Bytes.new(32, 7_u8)
      Burl::Senders.key_name(home.db, token).should be_nil
      Burl::Senders.label(home.db, token).should be_nil
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Identity.record_root!(conn, machines[0].root) }
      Burl::Senders.key_name(home.db, token).should eq("pauls-mbp")
    end
  end

  it "cuts a long name and blanks line breaks and direction marks before the mark" do
    Burl::Senders.unchecked("pauls-mbp").should eq("pauls-mbp (name not checked)")
    odd = "pauls\n-mbp\u202E"
    Burl::Senders.unchecked(odd).should eq("#{Burl::Identity::Link.display_name(odd)} (name not checked)")
    Burl::Senders.unchecked(odd).should_not contain("\n")
    Burl::Senders.unchecked(odd).should_not contain("\u202E")
    Burl::Senders.unchecked("x" * 500).size.should be < 120
  end

  it "names a carried shortcut's origin with the mark when the name is the key's own, and without it once named" do
    snm_arrivals(["pauls-mbp"]) do |home, machines|
      token = machines[0].fingerprint
      mac = machines[0]
      2.times do |round|
        with_scratch_path do |copy_path|
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            mac.acting do
              alpha = Burl::Notes.new(copy.db).all.find! { |n| n.title == "Alpha" }
              Burl::Attachments.new(copy.db).add_shortcut(alpha.id, "/Users/paul/huge-#{round}.mov")
              copy.save
              Burl::Identity::RootSign.sign_live!(copy).should be_true
            end
            copy.save
          ensure
            copy.close
          end
          Burl::Import.apply!(home, copy_path, origin: "paul-mac")
        end
        Burl::WriteTransaction.open(home.db) { |conn| Burl::Senders.name!(conn, token, "studio laptop") } if round == 0
      end
      home.db.query_all("SELECT origin FROM shortcuts ORDER BY rowid", as: String)
        .should eq(["pauls-mbp (name not checked)", "studio laptop"])
    end
  end

  describe "burl-backend senders" do
    it "lists a key by SHA256: and eight characters, its own name with the mark, and its words on the next line" do
      snm_arrivals(["pauls-mbp"]) do |home, machines|
        token = machines[0].fingerprint
        path = home.path
        home.save
        home.close
        code, said, err = snm_cli(["senders", path])
        {code, err}.should eq({0, ""})
        lines = said.lines
        lines.size.should eq(2)
        lines[0].should start_with(token[0, 15])
        lines[0].should_not start_with(token[0, 16])
        lines[0].should contain("pauls-mbp (name not checked)")
        lines[0].should contain("not trusted")
        lines[1].strip.should eq(Burl::Identity::Words.for(token))
      end
    end

    it "lists a name a person gave with no mark, and still the words" do
      snm_arrivals(["pauls-mbp"]) do |home, machines|
        token = machines[0].fingerprint
        Burl::WriteTransaction.open(home.db) { |conn| Burl::Senders.name!(conn, token, "studio laptop") }
        home.save
        home.close
        _, said, _ = snm_cli(["senders", home.path])
        said.lines[0].should contain("studio laptop")
        said.should_not contain("name not checked")
        said.lines[1].strip.should eq(Burl::Identity::Words.for(token))
      end
    end

    it "finds the sender by the id it printed, and answers with that id" do
      snm_arrivals(["pauls-mbp"]) do |home, machines|
        token = machines[0].fingerprint
        home.save
        home.close
        code, said, err = snm_cli(["senders", home.path, "trust", token[0, 15]])
        {code, err}.should eq({0, ""})
        said.strip.should eq("sender #{token[0, 15]} is trusted")
      end
    end

    it "lists a copy's id as today: eight characters, no mark, no words" do
      with_test_db do |home|
        Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
        home.save
        with_scratch_path do |copy_path|
          copy_id = home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Notes.new(copy.db).create(nil, "Beta", body: "two")
            copy.save
          ensure
            copy.close
          end
          home.import_from!(copy_path)
          home.save
          home.close
          _, said, _ = snm_cli(["senders", home.path])
          said.lines.size.should eq(1)
          said.lines[0].should start_with("#{copy_id[0, 8]}  ")
          said.should_not contain("name not checked")
        end
      end
    end
  end
end
