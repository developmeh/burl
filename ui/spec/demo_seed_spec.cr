require "./spec_helper"
require "../src/burl_ui/demo_seed"

# The demo tree is a *fixture*: 77 golden renders are recorded against it,
# and every one of their footers shows the `.burl`'s size in KB. So the
# bytes it writes have to be the same on every machine and on every run,
# which is why its `sort_key`s and `stable_id`s are literals rather than
# anything generated. These are the specs that keep those literals honest
# — a change to `Burl::SortKey`'s encoding, or a stray `UUID.v7`, fails
# here rather than by moving a golden nobody expected to move.
describe "the demo seed" do
  it "uses sort keys the current encoding would actually produce" do
    first = Burl::SortKey.key_between(nil, nil, DEMO_DEVICE_ID)
    DEMO_SORT_KEY_FIRST.should eq(first)
    DEMO_SORT_KEY_SECOND.should eq(Burl::SortKey.key_between(first, nil, DEMO_DEVICE_ID))
    DEMO_SORT_KEY_FIRST.should be < DEMO_SORT_KEY_SECOND
  end

  it "gives every note a distinct 32-hex identity, fixed rather than generated" do
    ids = DEMO_STABLE_IDS.values
    ids.size.should eq(6)
    ids.uniq.size.should eq(6)
    ids.each { |id| id.should match(/\A[0-9a-f]{32}\z/) }
  end

  it "seeds a tree whose sibling order is the one the goldens were recorded against" do
    with_test_db do |db|
      seed_demo(db)
      notes = Burl::Notes.new(db.db)
      notes.children(nil).map(&.title).should eq(["Welcome", "Second root note"])
      notes.children(1_i64).map(&.title).should eq(["Getting started", "Examples"])
      notes.children(3_i64).map(&.title).should eq(["A nested note", "Another one"])
      notes.all.map(&.stable_id).sort.should eq(DEMO_STABLE_IDS.values.to_a.sort)
    end
  end

  it "writes the same bytes twice, which is what makes a golden reproducible" do
    sizes = (1..2).map do
      path = File.tempname("burl-demo-spec", ".burl")
      begin
        db = Burl::Database.create(path)
        seed_demo(db)
        db.save
        db.close
        File.size(path)
      ensure
        File.delete(path) if File.exists?(path)
      end
    end
    sizes[0].should eq(sizes[1])
  end

  # The one accept a program makes with no person there (burl-coordinator,
  # 2026-12-24). It is of the seed's own text and of nothing else.
  it "accepts the guidance it wrote on its second note, signed, and nothing else" do
    with_test_db do |db|
      seed_demo(db)
      guidance = Burl::Guidance.new(db.db)
      guidance.cascade(2_i64).complete?.should be_true
      guidance.cascade(5_i64).complete?.should be_false
      second = Burl::Notes.new(db.db).find(2_i64).not_nil!
      db.db.query_all("SELECT note_stable_id, lower(hex(guidance_hash)) FROM guidance_acceptance", as: {String, String})
        .should eq([{second.stable_id, guidance.object_for(2_i64).not_nil!.hash}])
      db.db.scalar("SELECT count(*) FROM recipe_acceptance").as(Int64).should eq(0)
    end
  end

  # The window seeds only the file `Database.create` just made, and that
  # refuses a path that holds anything, an empty file too. So the seed's
  # accept never lands in a file that was there.
  it "is only ever given a file that was not there" do
    path = File.tempname("burl-demo-spec", ".burl")
    File.write(path, "")
    begin
      expect_raises(Burl::Database::AlreadyExistsError) { Burl::Database.create(path) }
      File.size(path).should eq(0)
    ensure
      File.delete(path)
    end
  end

  # A config folder that cannot be written must not stop the window from
  # opening on a new notebook.
  it "seeds the notebook without that accept when no host key can be read or made" do
    kept = Burl::AcceptSignature.keys
    blocker = File.tempname("burl-demo-spec", ".file")
    File.write(blocker, "")
    begin
      Burl::AcceptSignature.keys = Burl::AcceptSignature::FileKeys.new(File.join(blocker, "serve_host_key_ed25519"))
      with_test_db do |db|
        seed_demo(db)
        Burl::Notes.new(db.db).all.size.should eq(6)
        Burl::Guidance.new(db.db).cascade(2_i64).complete?.should be_false
        db.db.scalar("SELECT count(*) FROM guidance_acceptance").as(Int64).should eq(0)
      end
    ensure
      Burl::AcceptSignature.keys = kept
      File.delete(blocker)
    end
  end

  # `ui/spec/render/seed/guidance-removed-no-text.sql` holds a press that
  # SQL cannot sign: this signature, for exactly these values, under the
  # render harness's fixed host key. When what a press's signature covers
  # changes, this fails and the render scenario with it: put the value
  # this example computes into both.
  it "signs the render seed's press of a text the file does not hold as that seed says" do
    key = File.tempname("burl-demo-spec", ".key")
    File.write(key, "0gLe95VYnkdqBPiIQxMMlZvUw8JV+ypijSj6ABvpPTk=\n")
    File.chmod(key, 0o600)
    begin
      pair = Burl::Serve::HostKeyPair.existing(key).not_nil!
      with_test_db do |db|
        seed_demo(db)
        counter = db.db.query_one("SELECT at_counter FROM guidance_acceptance", as: Int64?)
        counter.should eq(0)
        claim = Burl::Guidance.press_claim("0de0000000000000000000000000b001", DEMO_STABLE_IDS[2], ("aa" * 32).hexbytes,
          counter, "burl-demo-fixture", "2026-01-01T00:00:00.000Z")
        pair.sign(Burl::AcceptSignature.statement(claim, pair.fingerprint)).hexstring.should eq(
          "ae5b75ed441f6be0957bbcbc858d1f9784f319519954221dc09c5859f6432371" \
          "928500f13ab5f921ecc785c481a1c5936fab8784aa8f20aaef66d31d8bcd830a")
      end
    ensure
      File.delete(key)
    end
  end
end
