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
