require "./spec_helper"
require "../src/burl_mount/save_base"

private alias Base = Burl::Mount::SaveBase
private alias Given = Burl::Mount::Given

# Lines of one version, each `id:text`.
private def version(*lines) : Array(Base::Line)
  lines.map { |l| {l[0..0], l[2..]} }.to_a
end

private def given(*versions) : Base::Reading
  versions.map_with_index { |v, i| Base::Candidate.new(v, (i + 1).to_i64) }.to_a
end

private def merge(text, note, *readings, at_open = nil) : Base::Merge
  Base.choose(text, note, at_open, readings.map(&.as(Base::Reading)).to_a).as(Base::Merge)
end

private SHOPPING = version("m:milk", "e:eggs")

describe Burl::Mount::SaveBase do
  it "merges against the version that was read" do
    d = merge("milk\neggs x12\n", SHOPPING, given(SHOPPING))
    d.base.should eq(SHOPPING)
    d.lines.should eq([{"m", "milk"}, {"e", "eggs x12"}])
    d.asked.should be_empty
  end

  it "takes the closest version, so a screen that is behind changes nothing else" do
    newer = version("m:oat milk", "e:eggs")
    d = merge("oat milk\neggs x12", newer, given(SHOPPING, newer))
    d.base.should eq(newer)
    d.asked.should be_empty
  end

  it "asks when a saved line puts back what an older version said" do
    newer = version("m:oat milk", "e:eggs")
    d = merge("milk\neggs x12", newer, given(SHOPPING, newer))
    d.asked.should eq(Set{"m"})
    d.base.should eq(version("m:", "e:eggs"))
    d.lines.first.should eq({"m", "milk"})
  end

  it "takes the older of two versions as close" do
    newer = version("m:milk", "e:6 eggs")
    d = merge("milk\neggs x12", newer, given(SHOPPING, newer))
    d.base.should eq(SHOPPING)
    d.asked.should be_empty
  end

  it "keeps the version at open for an append" do
    note = version("m:milk", "e:eggs")
    d = merge("milk\neggs\ntea", note, Given::Nothing.new, at_open: note)
    d.lines.should eq([{"m", "milk"}, {"e", "eggs"}, {nil, "tea"}])
  end

  it "replaces when nobody was given anything and the file was emptied" do
    d = Base.choose("tea\n", SHOPPING, nil, [Given::Nothing.new, Given::Nothing.new] of Base::Reading)
    d.should be_a(Base::Replace)
    d.as(Base::Replace).lines.map(&.[1]).should eq(["tea"])
  end

  it "keeps the id of a line that a replace leaves or moves" do
    d = Base.choose("eggs\nmilk", SHOPPING, nil, [Given::Nothing.new] of Base::Reading)
    d.as(Base::Replace).lines.should eq([{"e", "eggs"}, {"m", "milk"}])
  end

  it "asks on a card when one process of the save is not known" do
    d = Base.choose("tea", SHOPPING, nil, [given(SHOPPING), Given::Unknown.new] of Base::Reading)
    d.should be_a(Base::Card)
  end

  it "asks on a card when there is nobody to speak of" do
    Base.choose("tea", SHOPPING, nil, [] of Base::Reading).should be_a(Base::Card)
  end

  it "uses what one process read when another read nothing" do
    d = Base.choose("milk\neggs x12", SHOPPING, nil, [Given::Nothing.new, given(SHOPPING)] of Base::Reading)
    d.should be_a(Base::Merge)
  end

  it "hands the merge a deleted line unchanged when the screen still shows it" do
    newer = version("m:milk")
    d = merge("milk\neggs", newer, given(SHOPPING, newer))
    # Unchanged from its base, so the merge takes the deletion.
    d.base.should eq(SHOPPING)
    d.lines.should eq([{"m", "milk"}, {"e", "eggs"}])
    d.asked.should be_empty
  end

  it "leaves a deleted line out when the newer version is the closer one" do
    newer = version("m:oat milk")
    d = merge("oat milk\neggs", newer, given(SHOPPING, newer))
    d.base.should eq(newer)
    d.lines.should eq([{"m", "oat milk"}])
  end

  it "does not count the newline an editor adds at the end" do
    Base.split("milk\neggs\n", ["milk", "eggs"]).should eq(["milk", "eggs"])
    Base.split("milk\neggs\n", ["milk", ""]).should eq(["milk", "eggs", ""])
  end

  describe ".reading" do
    text = Given.digest("milk\neggs")
    version_at = ->(hash : String) : Array(Base::Line)? { hash == "a" * 64 ? SHOPPING : nil }

    it "reads the versions that were given" do
      seen = Given::Seen.new([Given::Version.new("a" * 64, text, 1_i64)], nil, false)
      Base.reading(seen, version_at).as(Array(Base::Candidate)).map(&.lines).should eq([SHOPPING])
    end

    it "does not know a reading whose version is gone, or says other text, or is partly lost" do
      gone = Given::Seen.new([Given::Version.new("b" * 64, text, 1_i64)], nil, false)
      other = Given::Seen.new([Given::Version.new("a" * 64, "0" * 64, 1_i64)], nil, false)
      lost = Given::Seen.new([Given::Version.new("a" * 64, text, 1_i64)], nil, true)
      {gone, other, lost}.each { |seen| Base.reading(seen, version_at).should be_a(Given::Unknown) }
    end

    it "takes saved text that no version holds as a version" do
      apart = Given::Apart.new(([{nil, "tea"}] of Given::Line), 1_i64, Time.utc)
      reading = Base.reading(Given::Seen.new(([] of Given::Version), apart, false), version_at)
      reading.as(Array(Base::Candidate)).map { |c| c.lines.map(&.[1]) }.should eq([["tea"]])
    end
  end
end

describe "Burl::Mount::SaveBase, what a save may not take away" do
  it "keeps a line that only a newer given version has when the save lacks it" do
    first = version("m:milk", "e:eggs")
    second = version("m:milk", "e:6 eggs", "b:bread")
    d = merge("milk\n6 eggs", second, given(first, second))
    named = d.lines.compact_map(&.[0])
    # In the base and not named is a deletion.
    (d.base.map(&.[0]) - named).should be_empty
  end

  it "keeps the blank lines the person typed when one was deleted elsewhere" do
    first = version("m:milk", "x:", "e:eggs")
    newer = version("m:milk", "e:eggs")
    d = merge("milk\neggs\n\nbread", newer, given(first, newer))
    d.lines.map(&.[1]).should eq(["milk", "eggs", "", "bread"])
  end

  it "keeps a typed line that equals a deleted one and stands somewhere else" do
    first = version("m:milk", "s:---", "e:eggs")
    newer = version("m:oat milk", "e:eggs")
    d = merge("oat milk\neggs\n---\nmore", newer, given(first, newer))
    d.lines.map(&.[1]).should eq(["oat milk", "eggs", "---", "more"])
  end

  it "does not add again a line the last save added under no id" do
    apart = Given::Apart.new(([{"m", "milk"}, {nil, "tea"}] of Given::Line), 1_i64, Time.utc)
    seen = Given::Seen.new(([] of Given::Version), apart, false)
    reading = Base.reading(seen, ->(_hash : String) : Array(Base::Line)? { nil })
    note = version("m:milk", "t:tea")
    Base.choose("milk\ntea", note, nil, [reading]).as(Base::Merge).lines.should eq([{"m", "milk"}])
    # And one deleted elsewhere since stays deleted.
    gone = version("m:milk")
    Base.choose("milk\ntea", gone, nil, [reading]).as(Base::Merge).lines.should eq([{"m", "milk"}])
  end
end

describe "Burl::Mount::SaveBase, ids and limits" do
  it "gives an unrelated line of a replace no old id" do
    d = Base.choose("tea", SHOPPING, nil, [Given::Nothing.new] of Base::Reading)
    d.as(Base::Replace).lines.should eq([{nil, "tea"}])
  end

  it "keeps the id in a replace where the lines share more than a word" do
    note = version("m:green tea")
    Base.choose("black tea", note, nil, [Given::Nothing.new] of Base::Reading)
      .as(Base::Replace).lines.should eq([{nil, "black tea"}])
    d = Base.choose("green tea bags", note, nil, [Given::Nothing.new] of Base::Reading)
    d.as(Base::Replace).lines.should eq([{"m", "green tea bags"}])
  end

  it "finds the closest of more versions than it lines up" do
    versions = (1..40).map { |i| version("m:milk #{i}", "e:eggs") }
    d = merge("milk 7\neggs\ntea", versions.last, given(*{versions[0], versions[6]}))
    d.base.should eq(versions[6])
    many = versions.map_with_index { |v, i| Base::Candidate.new(v, (i + 1).to_i64) }
    d = Base.choose("milk 7\neggs\ntea", versions.last, nil, [many] of Base::Reading).as(Base::Merge)
    d.lines.first.should eq({"m", "milk 7"})
    # Also given a newer one, so putting the old text back is asked about.
    d.asked.should eq(Set{"m"})
    d.read.first.should eq({"m", "milk 7"})
  end
end

describe "Burl::Mount::SaveBase, a line given a new id" do
  it "follows a line the note has under a new id, so a change to it is one line" do
    read = version("m:milk", "e:eggs")
    d = merge("milk\neggs x2", version("f:eggs"), given(read))
    d.lines.should eq([{"m", "milk"}, {"f", "eggs x2"}])
    d.base.should eq([{"m", "milk"}, {"f", "eggs"}])
  end
end
