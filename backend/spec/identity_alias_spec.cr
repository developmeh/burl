require "./spec_helper"

# Plan 411, SLICE ID1-ALIAS (note 1106), the backend half: an agent started
# with `--as NAME` writes under an alias key this machine certifies. The
# alias's private half lives in burl's config directory at mode 0600; its
# public half and the root's certificate travel in the .burl, so any copy
# verifies it with no network and no key files. The Settings list and the
# card's colors are ALIAS-2's.
#
# A real OpenSSH agent and real ssh-keygen keys, as identity_spec.cr uses
# (`IdentitySpecAgent`).

private def alias_agent(&)
  agent = IdentitySpecAgent.new
  saved_home = ENV["HOME"]?
  saved_identity = Burl::Attribution.identity
  ENV["HOME"] = agent.dir
  begin
    yield agent
  ensure
    Burl::Attribution.identity = saved_identity
    saved_home ? (ENV["HOME"] = saved_home) : ENV.delete("HOME")
    agent.close
  end
end

# Identity on for every file, through `store`, with a key the agent holds.
private def alias_turn_on!(agent : IdentitySpecAgent, store : Burl::Identity::Store = agent.store) : {Burl::Identity::Root, String}
  key = agent.keygen("ed25519", "burl_ed25519")
  agent.add(key)
  root = agent.root(key)
  store.update! { |config| config.global = root }
  Burl::Attribution.identity = store
  {root, key}
end

private def alias_writes(db : Burl::Database) : Array({String, String, String?, Bytes?})
  db.db.query_all("SELECT write_id, author, key_fingerprint, signature FROM attribution_writes ORDER BY at",
    as: {String, String, String?, Bytes?})
end

private def alias_counts(db : Burl::Database) : {Int64, Int64, Int64, Int64}
  {db.db.scalar("SELECT count(*) FROM attribution_writes").as(Int64),
   db.db.scalar("SELECT count(*) FROM line_attributions").as(Int64),
   db.db.scalar("SELECT count(*) FROM identity_keys").as(Int64),
   db.db.scalar("SELECT count(*) FROM alias_certificates").as(Int64)}
end

private def alias_mode(path : String) : Int32
  File.info(path).permissions.value.to_i & 0o777
end

describe "Burl::Identity::Alias (ID1-ALIAS)" do
  it "reads a writer made by --as as an alias, and one made without it as not" do
    Burl::Attribution.agent("burl-44").aliased.should be_true
    Burl::Attribution.agent(nil).aliased.should be_false
    Burl::Attribution.agent("  ").aliased.should be_false
  end

  it "mints an alias key on the first write, has the root certify it, and signs the write with the alias" do
    alias_agent do |agent|
      store = IdentitySpecCountingStore.new(agent.config_dir, agent.socket)
      root, _key = alias_turn_on!(agent, store)
      with_test_db do |db|
        Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).create(nil, "A", body: "one\ntwo")

        writes = alias_writes(db)
        writes.size.should eq(1)
        write_id, author, fingerprint, signature = writes[0]
        author.should eq("burl-44")
        fingerprint.should_not be_nil
        fingerprint.should_not eq(root.fingerprint) # the alias signed, not the root
        signature.not_nil!.size.should eq(64)
        Burl::Attribution.verified_author(db.db, write_id).should eq("burl-44")

        kinds = db.db.query_all("SELECT kind, fingerprint FROM identity_keys ORDER BY kind", as: {String, String})
        kinds.should eq([{"alias", fingerprint.not_nil!}, {"root", root.fingerprint}])
        Burl::Identity::Alias.certified_roots(db.db, fingerprint.not_nil!, "burl-44").should eq([root.fingerprint])

        # The root signed one certificate, through the agent, and nothing else.
        store.signs.should eq(1)

        path = Burl::Identity::Alias.key_path(agent.config_dir, "burl-44")
        File.exists?(path).should be_true
        alias_mode(path).should eq(0o600)
      end
    end
  end

  it "is the same author with the same key in a later session, with no second certificate and no agent" do
    alias_agent do |agent|
      store = IdentitySpecCountingStore.new(agent.config_dir, agent.socket)
      _root, key = alias_turn_on!(agent, store)
      with_test_db do |db|
        note = Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).create(nil, "A", body: "one")
        first = alias_writes(db)[0][2]
        agent.run("ssh-add", ["-d", "#{key}.pub"]) # the root is no longer reachable
        File.rename(key, "#{key}.away")            # nor can the file signer cover for it

        Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).set_body(note.id, "one\ntwo")

        writes = alias_writes(db)
        writes.size.should eq(2)
        writes.map { |w| w[2] }.should eq([first, first])
        writes.map { |w| w[1] }.should eq(["burl-44", "burl-44"])
        store.signs.should eq(1)
        db.db.scalar("SELECT count(*) FROM alias_certificates").as(Int64).should eq(1)
      end
    end
  end

  it "refuses the first write, and writes nothing, when the root's key is not in the agent" do
    alias_agent do |agent|
      _root, key = alias_turn_on!(agent)
      agent.run("ssh-add", ["-d", "#{key}.pub"])
      File.rename(key, "#{key}.away") # the file signer cannot cover for the agent
      with_test_db do |db|
        notes = Burl::Notes.new(db.db, writer: nil)
        note = notes.create(nil, "A", body: "one")
        before = notes.find(note.id).not_nil!.body
        counts = alias_counts(db)

        ex = expect_raises(Burl::Identity::KeyNotInAgent) do
          Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).set_body(note.id, "one\ntwo")
        end
        ex.is_a?(Burl::WriteRefused).should be_true
        # The frame's words (REVIEW 1097, j2-identity-aliases mark 3), with the machine named
        # by the root's name; the exception class and the key path are the signer's, so
        # whatever handles a refused sign handles this one.
        ex.message.should eq("lenovo's key is locked in ssh-agent. Run ssh-add, then retry.")
        ex.key_path.should eq(key)
        notes.find(note.id).not_nil!.body.should eq(before)
        alias_counts(db).should eq(counts)

        # Positive control: once the key is back, the same write goes through.
        File.rename("#{key}.away", key)
        agent.add(key)
        Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).set_body(note.id, "one\ntwo")
        notes.find(note.id).not_nil!.body.should eq("one\ntwo")
        alias_writes(db).last[1].should eq("burl-44")
      end
    end
  end

  it "refuses an alias key file wider than 0600, naming the file and the mode, and signs nothing" do
    alias_agent do |agent|
      alias_turn_on!(agent)
      with_test_db do |db|
        writer = Burl::Attribution.agent("burl-44")
        notes = Burl::Notes.new(db.db, writer: writer)
        note = notes.create(nil, "A", body: "one")
        path = Burl::Identity::Alias.key_path(agent.config_dir, "burl-44")
        File.chmod(path, 0o644)
        counts = alias_counts(db)

        ex = expect_raises(Burl::Identity::Alias::BadMode) { notes.set_body(note.id, "one\ntwo") }
        ex.is_a?(Burl::WriteRefused).should be_true
        ex.message.not_nil!.should contain(path)
        ex.message.not_nil!.should contain("0644")
        ex.message.not_nil!.should contain("0600")
        notes.find(note.id).not_nil!.body.should eq("one")
        alias_counts(db).should eq(counts)

        # Positive control: at 0600 the same write goes through.
        File.chmod(path, 0o600)
        notes.set_body(note.id, "one\ntwo")
        notes.find(note.id).not_nil!.body.should eq("one\ntwo")
      end
    end
  end

  it "stays unsigned with identity off, and for an agent with no --as" do
    alias_agent do |agent|
      with_test_db do |db|
        Burl::Attribution.identity = nil
        Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).create(nil, "A", body: "one")
        alias_writes(db).map { |w| {w[1], w[2], w[3]} }.should eq([{"burl-44", nil, nil}])
        File.exists?(Burl::Identity::Alias.key_path(agent.config_dir, "burl-44")).should be_false
      end
      alias_turn_on!(agent)
      with_test_db do |db|
        Burl::Notes.new(db.db, writer: Burl::Attribution.agent(nil)).create(nil, "A", body: "one")
        alias_writes(db).map { |w| w[2] }.should eq([nil])
        db.db.scalar("SELECT count(*) FROM alias_certificates").as(Int64).should eq(0)
      end
    end
  end

  it "verifies from the file alone: no identity store, no key files" do
    alias_agent do |agent|
      root, _key = alias_turn_on!(agent)
      with_test_db do |db|
        note = Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).create(nil, "A", body: "one")
        block = Burl::Blocks.new(db.db).of(note.id).first

        # This machine's own view: the alias is certified by a root that is mine.
        mine = Burl::Attribution.line_author(db.db, block.stable_id, block.text, block.rich_spans).not_nil!
        mine.kind.should eq(Burl::Attribution::Kind::Agent)
        mine.name.should eq("burl-44")
        mine.signed.should be_true
        mine.mine.should be_true

        # Another machine: nothing of ours but the .burl. Signed, not mine.
        Burl::Attribution.identity = nil
        FileUtils.rm_rf(agent.config_dir)
        theirs = Burl::Attribution.line_author(db.db, block.stable_id, block.text, block.rich_spans).not_nil!
        theirs.signed.should be_true
        theirs.mine.should be_false
        root.fingerprint.should_not be_empty
      end
    end
  end

  it "reads a line as unsigned when its alias's certificate does not verify" do
    alias_agent do |agent|
      alias_turn_on!(agent)
      with_test_db do |db|
        note = Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).create(nil, "A", body: "one")
        block = Burl::Blocks.new(db.db).of(note.id).first
        author = -> { Burl::Attribution.line_author(db.db, block.stable_id, block.text, block.rich_spans).not_nil! }
        author.call.signed.should be_true

        db.db.exec("UPDATE alias_certificates SET signature = zeroblob(64)")
        # The write's own signature still verifies; the chain to a root does not.
        Burl::Attribution.verified_author(db.db, alias_writes(db)[0][0]).should eq("burl-44")
        after = author.call
        after.signed.should be_false
        after.mine.should be_false
      end
    end
  end

  # ALIAS-2's reader: what the card and the dialog show (j4-changes-view-authors,
  # j2-identity-aliases; the four undrawn states are ruled in note 1106).

  it "names the root and its fingerprint on a proven alias's line, for the green card" do
    alias_agent do |agent|
      root, _key = alias_turn_on!(agent)
      with_test_db do |db|
        note = Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).create(nil, "A", body: "one")
        block = Burl::Blocks.new(db.db).of(note.id).first
        card = Burl::Attribution.line_author(db.db, block.stable_id, block.text, block.rich_spans).not_nil!
        card.signed.should be_true
        card.mine.should be_true
        card.root_name.should eq("lenovo")
        card.root_fingerprint.should eq(root.fingerprint)
        card.broken_chain.should be_false
      end
    end
  end

  it "names the root on a proven alias that is not yours, which stays not mine" do
    alias_agent do |agent|
      root, _key = alias_turn_on!(agent)
      with_test_db do |db|
        note = Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).create(nil, "A", body: "one")
        block = Burl::Blocks.new(db.db).of(note.id).first
        Burl::Attribution.identity = nil
        card = Burl::Attribution.line_author(db.db, block.stable_id, block.text, block.rich_spans).not_nil!
        card.signed.should be_true
        card.mine.should be_false
        card.root_name.should eq("lenovo")
        card.root_fingerprint.should eq(root.fingerprint)
      end
    end
  end

  it "marks a certificate that does not verify, names no root, and leaves other lines unmarked" do
    alias_agent do |agent|
      alias_turn_on!(agent)
      with_test_db do |db|
        note = Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).create(nil, "A", body: "one")
        block = Burl::Blocks.new(db.db).of(note.id).first
        read = -> { Burl::Attribution.line_author(db.db, block.stable_id, block.text, block.rich_spans).not_nil! }
        read.call.broken_chain.should be_false

        db.db.exec("UPDATE alias_certificates SET signature = zeroblob(64)")
        broken = read.call
        broken.signed.should be_false
        broken.mine.should be_false
        broken.broken_chain.should be_true
        broken.root_name.should be_nil
        broken.root_fingerprint.should be_nil

        # Control: an agent with no --as never claims a chain, broken or not.
        plain = Burl::Notes.new(db.db, writer: Burl::Attribution.agent(nil)).create(nil, "B", body: "two")
        plain_block = Burl::Blocks.new(db.db).of(plain.id).first
        card = Burl::Attribution.line_author(db.db, plain_block.stable_id, plain_block.text, plain_block.rich_spans).not_nil!
        card.broken_chain.should be_false
        card.root_name.should be_nil
      end
    end
  end

  it "lists the aliases a root certified, by when, and drops one whose certificate does not verify" do
    alias_agent do |agent|
      root, _key = alias_turn_on!(agent)
      with_test_db do |db|
        Burl::Identity::Alias.list(db.db, root.fingerprint).should be_empty # nothing certified yet

        Burl::Notes.new(db.db, writer: Burl::Attribution.agent("burl-44")).create(nil, "A", body: "one")
        Burl::Notes.new(db.db, writer: Burl::Attribution.agent("lane-identity")).create(nil, "B", body: "two")
        fingerprints = db.db.query_all("SELECT alias_name, alias_fingerprint FROM alias_certificates", as: {String, String}).to_h

        listed = Burl::Identity::Alias.list(db.db, root.fingerprint)
        listed.map(&.name).sort.should eq(["burl-44", "lane-identity"])
        listed.each do |entry|
          entry.fingerprint.should eq(fingerprints[entry.name])
          entry.certified_at.should match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d/)
        end

        # Ordered by when each was certified, not by name.
        db.db.exec("UPDATE alias_certificates SET created_at = '2026-01-01T00:00:00.000Z' WHERE alias_name = 'lane-identity'")
        db.db.exec("UPDATE alias_certificates SET created_at = '2026-01-02T00:00:00.000Z' WHERE alias_name = 'burl-44'")
        Burl::Identity::Alias.list(db.db, root.fingerprint).map(&.name).should eq(["lane-identity", "burl-44"])

        # A certificate that does not verify is not listed; another root has none.
        db.db.exec("UPDATE alias_certificates SET signature = zeroblob(64) WHERE alias_name = 'burl-44'")
        Burl::Identity::Alias.list(db.db, root.fingerprint).map(&.name).should eq(["lane-identity"])
        Burl::Identity::Alias.list(db.db, "SHA256:nobody").should be_empty
      end
    end
  end
end
