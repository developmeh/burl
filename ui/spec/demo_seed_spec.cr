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

  it "accepts the guidance on its second note with this computer's key" do
    with_test_db do |db|
      seed_demo(db)
      guidance = Burl::Guidance.new(db.db)
      guidance.cascade(2_i64).complete?.should be_true
      guidance.cascade(5_i64).complete?.should be_false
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
end
