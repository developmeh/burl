require "./spec_helper"

# A rename, made here or arriving by a merge, rewrites the line that holds
# the link and no other line's bytes. Helpers are prefixed `brl_`.

private BRL_BODY = "x\xFF\nsee [[Alpha]] y\xFF\n\x80 z"

private def brl_lines(notes : Burl::Notes) : Array(Bytes)
  notes.all.find!(&.title.==("Ref")).body.split('\n').map(&.to_slice)
end

private def brl_alpha(notes : Burl::Notes) : Int64
  notes.all.find!(&.title.==("Alpha")).id
end

private def brl_check(notes : Burl::Notes, before : Array(Bytes)) : Nil
  after = brl_lines(notes)
  after.size.should eq(3)
  {after[0], after[2]}.should eq({before[0], before[2]})
  linked = String.new(after[1])
  linked.scrub.should start_with("see [[Alpha")
  after[1][after[1].size - 3, 3].should eq(before[1][before[1].size - 3, 3])
end

describe "a rename over lines that are not UTF-8" do
  it "made here, rewrites only the link's line" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Alpha", body: "a")
      notes.create(nil, "Ref", body: BRL_BODY)
      before = brl_lines(notes)
      notes.rename(brl_alpha(notes), "Gamma")
      brl_check(notes, before)
    end
  end

  it "arriving by a merge, rewrites only the link's line" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Alpha", body: "a")
        home.save
        home.publish_copy_to(copy_path)
        notes.create(nil, "Ref", body: BRL_BODY)
        home.save
        before = brl_lines(notes)
        copy = Burl::Database.open(copy_path)
        begin
          theirs = Burl::Notes.new(copy.db)
          theirs.rename(brl_alpha(theirs), "Gamma")
        ensure
          copy.save
          copy.close
        end
        home.import_from!(copy_path)
        brl_check(notes, before)
      end
    end
  end
end
