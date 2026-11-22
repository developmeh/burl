require "./spec_helper"

# Plan 280 backlog, rich_spans normalisation (measured live on master
# 9cd0dfa7, 2026-11-20): burl-ui writes spans back normalised, adding
# `"italic":false`, so two copies whose spans style the same characters the
# same way differed byte for byte. A drain then reported a change that
# meant nothing, listed the note as "retitled", and queued a conflict when
# both sides had only re-spelled. Import now compares spans by meaning.

STORED     = %q([{"from":0,"to":4,"bold":true}])
NORMALISED = %q([{"from":0,"to":4,"bold":true,"italic":false}])
REORDERED  = %q([{"to":4,"from":0,"bold":true}])
ITALIC     = %q([{"from":0,"to":4,"italic":true}])
WITH_IMAGE = %q([{"from":0,"to":4,"bold":true},{"from":5,"to":9,"kind":"image","src":"cat.png"}])

describe "Burl::RichSpans.canonical" do
  it "spells the same styling one way" do
    [STORED, NORMALISED, REORDERED].map { |json| Burl::RichSpans.canonical(json) }.uniq.size.should eq(1)
  end

  it "fuses touching runs of one style, and drops unstyled and empty ones" do
    Burl::RichSpans.canonical(%q([{"from":2,"to":4,"bold":true},{"from":0,"to":2,"bold":true},{"from":4,"to":6,"italic":false},{"from":7,"to":7,"bold":true}]))
      .should eq(Burl::RichSpans.canonical(%q([{"from":0,"to":4,"bold":true}])))
  end

  it "has no styling for no spans" do
    {nil, "", "[]", %q([{"from":0,"to":4,"italic":false}])}.each do |json|
      Burl::RichSpans.canonical(json).should be_nil
    end
  end

  # #91: a key this does not know is kept, never dropped or fused away.
  it "keeps a span whose key it does not know" do
    canonical = Burl::RichSpans.canonical(WITH_IMAGE).not_nil!
    canonical.should contain(%("kind":"image"))
    canonical.should contain(%("src":"cat.png"))
  end

  # Plan 279 slice 2: two adjacent pictures are two, so one image and two
  # are different content, not one spelling of it. Styling still fuses.
  it "never fuses two placed objects, so one image is not two" do
    one = %q([{"from":0,"to":2,"kind":"image","src":"cat.png"}])
    two = %q([{"from":0,"to":1,"kind":"image","src":"cat.png"},{"from":1,"to":2,"kind":"image","src":"cat.png"}])
    Burl::RichSpans.same?(one, two).should be_false
    Burl::RichSpans.canonical(two).not_nil!.scan(%("kind":"image")).size.should eq(2)
  end

  it "tells different styling apart" do
    Burl::RichSpans.same?(STORED, ITALIC).should be_false
  end
end

# A richtext note "R" whose spans home sets to `home_spans` and a stamped
# copy then re-writes to `copy_spans`; yields home (open), the copy's path
# and R's id. `home_after`, when given, is what home re-writes after the
# copy was made.
private def with_respelled(home_spans : String, copy_spans : String, home_after : String? = nil, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      r = notes.create(nil, "R", body: "bold text and more")
      notes.set_format(r.id, "richtext")
      notes.set_rich_spans(r.id, home_spans)
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Notes.new(copy.db).set_rich_spans(r.id, copy_spans)
        copy.save
      ensure
        copy.close
      end
      if after = home_after
        notes.set_rich_spans(r.id, after)
        home.save
      end
      yield home, copy_path, r.id
    end
  end
end

private def spans_of(db : Burl::Database, id : Int64) : String?
  db.db.scalar("SELECT rich_spans FROM notes WHERE id = #{id}").as(String?)
end

describe "a drain compares rich spans by meaning (plan 280 backlog)" do
  # Plan 280, Paul 2026-11-22: styling is on the body, so a real restyle
  # is a "restyled" row, not "retitled". Absence control: the title line
  # did not change, so there is no "retitled" row beside it.
  it "lists a real restyle as restyled, and not as retitled" do
    with_respelled(STORED, ITALIC) do |home, copy_path, _id|
      kinds = home.import_report(copy_path).notes.map(&.kind)
      kinds.should eq(["restyled"])
    end
  end

  it "reports nothing and changes nothing when the copy only re-spelled them" do
    with_respelled(STORED, NORMALISED) do |home, copy_path, id|
      report = home.import_report(copy_path)
      report.notes.map(&.kind).should_not contain("retitled")
      home.import_from!(copy_path)
      home.pending_conflicts.should be_empty
      spans_of(home, id).should eq(STORED)
    end
  end

  it "the other way round: home normalised, the copy kept the stored form" do
    with_respelled(NORMALISED, STORED) do |home, copy_path, id|
      home.import_report(copy_path).notes.map(&.kind).should_not contain("retitled")
      home.import_from!(copy_path)
      home.pending_conflicts.should be_empty
      spans_of(home, id).should eq(NORMALISED)
    end
  end

  it "queues no conflict when both sides only re-spelled them, differently" do
    with_respelled(STORED, NORMALISED, home_after: REORDERED) do |home, copy_path, _id|
      home.import_from!(copy_path)
      home.pending_conflicts.should be_empty
    end
  end

  it "takes a real styling change when the other side only re-spelled" do
    with_respelled(STORED, ITALIC, home_after: NORMALISED) do |home, copy_path, id|
      home.import_from!(copy_path)
      home.pending_conflicts.should be_empty
      Burl::RichSpans.same?(spans_of(home, id), ITALIC).should be_true
    end
  end

  # The control: real changes on both sides still ask.
  it "still queues a conflict when both sides really changed the styling" do
    with_respelled(STORED, ITALIC, home_after: %q([{"from":0,"to":9,"bold":true}])) do |home, copy_path, _id|
      home.import_from!(copy_path)
      home.pending_conflicts.size.should eq(1)
    end
  end

  # The drain half of the same rule: a copy that turned one image into two
  # changed the note, and the drain takes the change.
  it "takes a copy that turned one image into two as a change" do
    one = %q([{"from":0,"to":2,"kind":"image","src":"cat.png"}])
    two = %q([{"from":0,"to":1,"kind":"image","src":"cat.png"},{"from":1,"to":2,"kind":"image","src":"cat.png"}])
    with_respelled(one, two) do |home, copy_path, id|
      home.import_report(copy_path).empty?.should be_false
      home.import_from!(copy_path)
      spans_of(home, id).should eq(two)
    end
  end

  # #91 through a drain: a span the UI cannot read arrives intact.
  it "carries a span with a key it does not know through a drain" do
    with_respelled(STORED, WITH_IMAGE) do |home, copy_path, id|
      home.import_from!(copy_path)
      spans_of(home, id).not_nil!.should contain(%("kind":"image"))
    end
  end
end
