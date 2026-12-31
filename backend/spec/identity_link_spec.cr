require "./spec_helper"
# `IdentitySpecAgent`, a real OpenSSH agent per machine. Crystal loads a
# file once, so the full suite runs identity_spec's examples once.
require "./identity_spec"

# Plan 411, SLICE ID1-LINK (note 1107): linking your own machines. Each
# machine signs its half through its own ssh-agent, and the link
# completes wherever both halves meet, in either order. Two real OpenSSH
# agents stand in for lenovo and the Mac, each with its own key, config
# directory and host name, so the Mac's half and the Mac's writes are made
# exactly as the Mac would make them, in a copy that then drains home.

# One machine: an agent holding its key, its own identity.json choosing
# that key, and its host name.
private class LinkSpecMachine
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

  def signer : Burl::Identity::Signs
    @store.signer(@root)
  end

  # Runs the block as this machine: its identity store, its host name.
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

private def with_machines(&)
  lenovo = LinkSpecMachine.new("lenovo")
  mac = LinkSpecMachine.new("pauls-mbp")
  begin
    yield lenovo, mac
  ensure
    lenovo.close
    mac.close
  end
end

# A home file on lenovo, and a copy of it published for the Mac, each
# holding its own machine's public key because each has written there.
private def with_home_and_copy(lenovo : LinkSpecMachine, mac : LinkSpecMachine, &)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      home = Burl::Database.create(home_path)
      begin
        lenovo.acting { Burl::Notes.new(home.db, writer: lenovo.writer).create(nil, "Home", body: "from lenovo") }
        home.save
        home.publish_copy_to(copy_path)
        yield home, copy_path
      ensure
        home.close
      end
    end
  end
end

# The Mac's turn on its copy: it writes a line, which records its key in
# the copy, then the block runs (its half, say), and the copy is saved.
private def on_the_mac(mac : LinkSpecMachine, copy_path : String, body : String, &) : String
  stable_id = ""
  copy = Burl::Database.open(copy_path)
  begin
    mac.acting do
      note = Burl::Notes.new(copy.db, writer: mac.writer).create(nil, "From the Mac", body: body)
      stable_id = Burl::Blocks.new(copy.db).of(note.id).first.stable_id
      yield copy
    end
    copy.save
  ensure
    copy.close
  end
  stable_id
end

private def card_for(db : Burl::Database, stable_id : String) : Burl::Attribution::LineAuthor
  block = db.db.query_one("SELECT text, rich_spans FROM blocks WHERE stable_id = ?", stable_id, as: {String, String?})
  Burl::Attribution.line_author(db.db, stable_id, block[0], block[1]).not_nil!
end

private def link_state(db : Burl::Database, home : LinkSpecMachine, other : LinkSpecMachine) : Burl::Identity::Link::State
  Burl::Identity::Link.state(db.db, home.root.fingerprint, other.root.fingerprint)
end

describe Burl::Identity::Link do
  # 1107's AC, in the order it tells it: lenovo signs first and shows the
  # Mac pending; the Mac signs its half later, offline, in its own copy;
  # the copy drains home and the link completes with no further step, so
  # the Mac's writes read as yours. senders is never touched.
  it "completes when the Mac's half arrives in a drain after lenovo's, and the Mac's writes then read as yours" do
    with_machines do |lenovo, mac|
      with_home_and_copy(lenovo, mac) do |home, copy_path|
        # The Mac writes first, so its key reaches home before any link.
        line = on_the_mac(mac, copy_path, "written on the Mac") { }
        home.import_from!(copy_path)
        lenovo.acting do
          card_for(home, line).kind.should eq(Burl::Attribution::Kind::OtherHost)
          card_for(home, line).signed.should be_true
          senders = home.db.query_all("SELECT token || ',' || trusted FROM senders ORDER BY 1", as: String)

          Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint)
          link_state(home, lenovo, mac).should eq(Burl::Identity::Link::State::Pending)
          card_for(home, line).kind.should eq(Burl::Attribution::Kind::OtherHost)

          on_the_mac(mac, copy_path, "later, on the Mac") do |copy|
            Burl::Identity::Link.sign_half!(copy.db, mac.signer, lenovo.root.fingerprint)
          end
          home.import_from!(copy_path)
          link_state(home, lenovo, mac).should eq(Burl::Identity::Link::State::Linked)
          author = card_for(home, line)
          author.kind.should eq(Burl::Attribution::Kind::You)
          author.name.should eq("pauls-mbp")
          author.signed.should be_true
          home.db.query_all("SELECT token || ',' || trusted FROM senders ORDER BY 1", as: String).should eq(senders)

          # Linked covers the Mac's proven writes only: one whose signature
          # no longer verifies reads as the Mac's unsigned name again.
          home.db.exec("UPDATE attribution_writes SET signature = zeroblob(64) WHERE host = 'pauls-mbp'")
          card_for(home, line).kind.should eq(Burl::Attribution::Kind::OtherHost)
        end
      end
    end
  end

  # The halves may arrive in either order (1107's AC). Here the Mac's half
  # reaches home first: it grants nothing alone, and lenovo's own half,
  # made afterwards, completes the link.
  it "completes when lenovo signs after the Mac's half has already arrived, and that half alone grants nothing" do
    with_machines do |lenovo, mac|
      with_home_and_copy(lenovo, mac) do |home, copy_path|
        line = on_the_mac(mac, copy_path, "written on the Mac") do |copy|
          Burl::Identity::Link.sign_half!(copy.db, mac.signer, lenovo.root.fingerprint)
        end
        home.import_from!(copy_path)
        lenovo.acting do
          link_state(home, lenovo, mac).should eq(Burl::Identity::Link::State::Theirs)
          card_for(home, line).kind.should eq(Burl::Attribution::Kind::OtherHost)

          Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint)
          link_state(home, lenovo, mac).should eq(Burl::Identity::Link::State::Linked)
          card_for(home, line).kind.should eq(Burl::Attribution::Kind::You)
        end
      end
    end
  end

  # The copy sees the link too, once lenovo's half reaches it, with
  # nothing done on the Mac: "the link completes on both sides".
  it "completes on the Mac's side when lenovo's half reaches its copy" do
    with_machines do |lenovo, mac|
      with_home_and_copy(lenovo, mac) do |home, copy_path|
        on_the_mac(mac, copy_path, "on the Mac") do |copy|
          Burl::Identity::Link.sign_half!(copy.db, mac.signer, lenovo.root.fingerprint)
        end
        home.import_from!(copy_path)
        lenovo.acting { Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint) }
        home.save
        with_scratch_path do |fresh_path|
          home.publish_copy_to(fresh_path)
          fresh = Burl::Database.open(fresh_path)
          begin
            Burl::Identity::Link.state(fresh.db, mac.root.fingerprint, lenovo.root.fingerprint)
              .should eq(Burl::Identity::Link::State::Linked)
          ensure
            fresh.close
          end
        end
      end
    end
  end

  # A half over a key lenovo never linked does nothing: a stranger's half
  # naming lenovo stays `Theirs`, and lenovo's link with the Mac does not
  # reach the stranger.
  it "grants nothing to a key lenovo never linked, even beside a complete link" do
    with_machines do |lenovo, mac|
      stranger = LinkSpecMachine.new("stranger")
      begin
        with_home_and_copy(lenovo, mac) do |home, copy_path|
          on_the_mac(mac, copy_path, "on the Mac") do |copy|
            Burl::Identity::Link.sign_half!(copy.db, mac.signer, lenovo.root.fingerprint)
          end
          home.import_from!(copy_path)
          stranger_line = ""
          stranger.acting do
            note = Burl::Notes.new(home.db, writer: stranger.writer).create(nil, "Stranger", body: "not yours")
            stranger_line = Burl::Blocks.new(home.db).of(note.id).first.stable_id
            Burl::Identity::Link.sign_half!(home.db, stranger.signer, lenovo.root.fingerprint)
            Burl::Identity::Link.sign_half!(home.db, stranger.signer, mac.root.fingerprint)
          end
          lenovo.acting do
            Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint)
            link_state(home, lenovo, mac).should eq(Burl::Identity::Link::State::Linked)
            link_state(home, lenovo, stranger).should eq(Burl::Identity::Link::State::Theirs)
            card_for(home, stranger_line).kind.should eq(Burl::Attribution::Kind::OtherHost)
          end
        end
      ensure
        stranger.close
      end
    end
  end

  # Every identity table is keyed on the whole statement, so junk halves
  # can sit under the same two fingerprints as true ones (1107's
  # invariants). They neither complete the link nor keep it from
  # completing.
  it "neither completes nor blocks a link with junk halves under the same fingerprints" do
    with_machines do |lenovo, mac|
      with_home_and_copy(lenovo, mac) do |home, copy_path|
        line = on_the_mac(mac, copy_path, "on the Mac") { }
        home.import_from!(copy_path)
        {lenovo, mac}.each do |signer|
          other = signer == lenovo ? mac : lenovo
          home.db.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
            signer.root.fingerprint, other.root.fingerprint, Bytes.new(64, 7_u8))
        end
        lenovo.acting do
          link_state(home, lenovo, mac).should eq(Burl::Identity::Link::State::None)
          card_for(home, line).kind.should eq(Burl::Attribution::Kind::OtherHost)
          Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint)
          on_the_mac(mac, copy_path, "again") do |copy|
            Burl::Identity::Link.sign_half!(copy.db, mac.signer, lenovo.root.fingerprint)
          end
          home.import_from!(copy_path)
          link_state(home, lenovo, mac).should eq(Burl::Identity::Link::State::Linked)
          card_for(home, line).kind.should eq(Burl::Attribution::Kind::You)
        end
      end
    end
  end

  # A half verifies against the signer's key as this file holds it, and
  # that key must really have the signer's fingerprint. A junk key under
  # the Mac's fingerprint, with a half its own private key signed, does
  # not stand in for the Mac.
  it "does not count a half signed by a junk key planted under the Mac's fingerprint" do
    with_machines do |lenovo, mac|
      impostor = LinkSpecMachine.new("pauls-mbp")
      begin
        with_home_and_copy(lenovo, mac) do |home, copy_path|
          on_the_mac(mac, copy_path, "on the Mac") { }
          home.import_from!(copy_path)
          statement = Burl::Identity::Link.statement(Burl::Identity::Link.notebook_of(home.db).not_nil!, mac.root.fingerprint, lenovo.root.fingerprint)
          forged = impostor.signer.sign(statement)
          home.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, 'pauls-mbp', 'root')",
            mac.root.fingerprint, impostor.root.public_key)
          home.db.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
            mac.root.fingerprint, lenovo.root.fingerprint, forged)
          lenovo.acting do
            Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint)
            link_state(home, lenovo, mac).should eq(Burl::Identity::Link::State::Pending)
          end
        end
      ensure
        impostor.close
      end
    end
  end

  # A half's signature covers its tag, so an attribution signature, made
  # by the same key over the same agent, can never be read as a half.
  it "does not read a signature over anything else as a half" do
    with_machines do |lenovo, mac|
      with_home_and_copy(lenovo, mac) do |home, copy_path|
        on_the_mac(mac, copy_path, "on the Mac") { }
        home.import_from!(copy_path)
        bare = Burl::SshAgent::Writer.build do |w|
          w.string(mac.root.fingerprint)
          w.string(lenovo.root.fingerprint)
        end
        home.db.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
          mac.root.fingerprint, lenovo.root.fingerprint, mac.signer.sign(bare))
        lenovo.acting { Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint) }
        link_state(home, lenovo, mac).should eq(Burl::Identity::Link::State::Pending)
      end
    end
  end

  describe ".sign_half!" do
    it "refuses to link this machine to itself, or to a key this file does not hold, and writes nothing" do
      with_machines do |lenovo, mac|
        with_home_and_copy(lenovo, mac) do |home, _copy_path|
          before = home.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64)
          expect_raises(ArgumentError, /cannot link itself/) do
            Burl::Identity::Link.sign_half!(home.db, lenovo.signer, lenovo.root.fingerprint)
          end
          # The Mac never wrote here, so home holds no key for it.
          expect_raises(ArgumentError, /holds no key/) do
            Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint)
          end
          home.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64).should eq(before)
        end
      end
    end

    it "leaves one row when the same machine is linked twice" do
      with_machines do |lenovo, mac|
        with_home_and_copy(lenovo, mac) do |home, copy_path|
          on_the_mac(mac, copy_path, "on the Mac") { }
          home.import_from!(copy_path)
          2.times { Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint) }
          home.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64).should eq(1)
        end
      end
    end
  end

  describe ".machines" do
    it "lists the other machine roots in this file, with where this machine stands with each" do
      with_machines do |lenovo, mac|
        with_home_and_copy(lenovo, mac) do |home, copy_path|
          Burl::Identity::Link.machines(home.db, lenovo.root.fingerprint).should be_empty
          on_the_mac(mac, copy_path, "on the Mac") { }
          home.import_from!(copy_path)
          Burl::Identity::Link.machines(home.db, lenovo.root.fingerprint)
            .should eq([Burl::Identity::Link::Machine.new(mac.root.fingerprint, "pauls-mbp", Burl::Identity::Link::State::None)])
          lenovo.acting { Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint) }
          Burl::Identity::Link.machines(home.db, lenovo.root.fingerprint).map(&.state)
            .should eq([Burl::Identity::Link::State::Pending])
          # A key that does not have the fingerprint it is listed under is
          # not a machine.
          home.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:junk', ?, 'junk', 'root')",
            Bytes.new(32, 1_u8))
          Burl::Identity::Link.machines(home.db, lenovo.root.fingerprint).map(&.name).should eq(["pauls-mbp"])
        end
      end
    end

    # burl-support2's M2 on the LINK break pass: a name arrives unchecked
    # from any copy drained, and the picker draws it every frame. Each row
    # below is a second name for the Mac's real key, sorting before
    # "pauls-mbp", so it is the name shown.
    it "cuts a name to NAME_MAX and draws no control or separator character, whatever a copy carried" do
      with_machines do |lenovo, mac|
        with_home_and_copy(lenovo, mac) do |home, copy_path|
          on_the_mac(mac, copy_path, "on the Mac") { }
          home.import_from!(copy_path)
          key = home.db.query_one("SELECT public_key FROM identity_keys WHERE fingerprint = ?", mac.root.fingerprint, as: Bytes)
          shown = -> { Burl::Identity::Link.machines(home.db, lenovo.root.fingerprint).first.name }
          shown.call.should eq("pauls-mbp")

          home.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'root')",
            mac.root.fingerprint, key, "0" * 65_536)
          # The fixture fired: the long row is the one shown.
          shown.call.should start_with("0000")
          shown.call.size.should eq(Burl::Identity::Link::NAME_MAX)
          shown.call.should end_with("…")

          home.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'root')",
            mac.root.fingerprint, key, "\npauls\u202E-mbp x\u0000")
          shown.call.should eq("pauls -mbp x")

          # A name that is not UTF-8 at all, as a hostile copy can carry it:
          # the machine is still listed, the bad byte drawn as U+FFFD.
          home.db.exec("DELETE FROM identity_keys WHERE fingerprint = ? AND name <> 'pauls-mbp'", mac.root.fingerprint)
          home.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, CAST(x'6d6163ff0a78' AS TEXT), 'root')",
            mac.root.fingerprint, key)
          shown.call.should eq("mac\uFFFD x")
        end
      end
    end
  end

  describe ".display_name" do
    it "keeps a plain name, and reads an empty or all-control name as (no name)" do
      Burl::Identity::Link.display_name("pauls-mbp").should eq("pauls-mbp")
      Burl::Identity::Link.display_name("").should eq("(no name)")
      Burl::Identity::Link.display_name("\n\t‎").should eq("(no name)")
      Burl::Identity::Link.display_name("x" * Burl::Identity::Link::NAME_MAX).should eq("x" * Burl::Identity::Link::NAME_MAX)
      Burl::Identity::Link.display_name("\xC3").should eq("\uFFFD")
    end
  end

  describe ".quoted_name" do
    it "puts a plain name between two straight quotes and changes nothing in it" do
      Burl::Identity::Link.quoted_name("pauls-mbp").should eq(%("pauls-mbp"))
      Burl::Identity::Link.quoted_name("Zoë's mac").should eq(%("Zoë's mac"))
      Burl::Identity::Link.quoted_name("").should eq(%("(no name)"))
    end

    it "draws every quote mark as ' and every space other than the plain one as a plain space" do
      Burl::Identity::Link::QUOTE_MARKS.each do |mark|
        Burl::Identity::Link.quoted_name("a#{mark}b").should eq(%("a'b"))
      end
      Burl::Identity::Link.quoted_name("a\u00A0b\u3000c").should eq(%("a b c"))
    end

    it "gives the same words for a name it has already cleaned" do
      {"x\u201D y", "a\tb", "D" * 300, "a\\b"}.each do |name|
        once = Burl::Identity::Link.quoted_name(name)
        Burl::Identity::Link.quoted_name(once[1...-1]).should eq(once)
      end
    end
  end

  # burl-support2's L3: half? runs for every line a linked machine wrote,
  # so a copy carrying junk rows under one pair must not cost a verify per
  # row per read.
  describe ".half? remembered" do
    it "verifies each junk signature once, and answers a known good half without verifying again" do
      with_machines do |lenovo, mac|
        with_home_and_copy(lenovo, mac) do |home, copy_path|
          on_the_mac(mac, copy_path, "on the Mac") { }
          home.import_from!(copy_path)
          lenovo.acting { Burl::Identity::Link.sign_half!(home.db, lenovo.signer, mac.root.fingerprint) }
          200.times do |i|
            home.db.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
              mac.root.fingerprint, lenovo.root.fingerprint, Random.new(i).random_bytes(64))
          end
          verdicts = Burl::Identity::Link::VERDICTS
          before = verdicts.computed
          Burl::Identity::Link.half?(home.db, mac.root.fingerprint, lenovo.root.fingerprint).should be_false
          # The fixture fired: the 200 junk rows were each verified once.
          (verdicts.computed - before).should eq(200)
          again = verdicts.computed
          Burl::Identity::Link.half?(home.db, mac.root.fingerprint, lenovo.root.fingerprint).should be_false
          (verdicts.computed - again).should eq(0)

          # Lenovo's own half is good: once known, it is one lookup.
          Burl::Identity::Link.half?(home.db, lenovo.root.fingerprint, mac.root.fingerprint).should be_true
          known = verdicts.computed
          Burl::Identity::Link.half?(home.db, lenovo.root.fingerprint, mac.root.fingerprint).should be_true
          (verdicts.computed - known).should eq(0)
          # And a good signature known from one file is no half in a file
          # that doesn't hold it.
          home.db.exec("DELETE FROM cross_signatures WHERE signer_fingerprint = ?", lenovo.root.fingerprint)
          Burl::Identity::Link.half?(home.db, lenovo.root.fingerprint, mac.root.fingerprint).should be_false
        end
      end
    end
  end
end

# The words come from BIP-39's own test vectors, not from this code: BIP-39
# reads its entropy 11 bits at a time from the top, exactly as `Words`
# reads a fingerprint's digest, so a digest of repeated 0x7f bytes starts
# "legal winner thank year wave" and one of 0x80 bytes starts "letter
# advice cage absurd amount" (BIP-39's vectors for entropy 7f7f... and
# 8080...).
private def words_fp(byte : UInt8) : String
  "SHA256:" + Base64.strict_encode(Bytes.new(32, byte)).rstrip('=')
end

describe Burl::Identity::Words do
  it "is BIP-39's English list, byte for byte" do
    Burl::Identity::Words::LIST.size.should eq(2048)
    Digest::SHA256.hexdigest(Burl::Identity::Words::LIST.join("\n") + "\n")
      .should eq("2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda")
  end

  it "reads a fingerprint's digest 11 bits at a time, as BIP-39 reads entropy" do
    Burl::Identity::Words.for(words_fp(0x7f_u8)).should eq("legal . winner . thank . year . wave")
    Burl::Identity::Words.for(words_fp(0x80_u8)).should eq("letter . advice . cage . absurd . amount")
    Burl::Identity::Words.for(words_fp(0x00_u8)).should eq("abandon . abandon . abandon . abandon . abandon")
    Burl::Identity::Words.for(words_fp(0xff_u8)).should eq("zoo . zoo . zoo . zoo . zoo")
    Burl::Identity::Words.for(words_fp(0x7f_u8), 3).should eq("legal . winner . thank")
  end

  # Every vector above is one byte repeated, so it reads the same in any
  # byte order: a Words that took the digest backwards would pass them all
  # (burl-support2's break pass). BIP-39's own non-uniform vector, its
  # 16 bytes of entropy then zeros to 32, pins the order: forwards it is
  # BIP-39's published "ozone drill grab fiber curtain ...", and backwards
  # it would be five "abandon"s.
  it "reads the digest first byte first, as BIP-39 does" do
    digest = "9e885d952ad362caeb4efe34a8e91bd2".hexbytes + Bytes.new(16)
    fingerprint = "SHA256:" + Base64.strict_encode(digest).rstrip('=')
    Burl::Identity::Words.for(fingerprint).should eq("ozone . drill . grab . fiber . curtain")
  end

  it "gives nil for anything that is not a SHA-256 fingerprint" do
    Burl::Identity::Words.for("SHA256:short").should be_nil
    Burl::Identity::Words.for("MD5:" + "a" * 43).should be_nil
    Burl::Identity::Words.for(words_fp(0x7f_u8), 24).should be_nil
  end
end
