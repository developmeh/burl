require "./spec_helper"

# Plan 185 slice 5, ruled 2026-11-16: a line's remarks read in `at`
# order, and a new remark's `at` is never earlier than a remark already
# on its line. The offline AC: a reply that drains after later replies at
# home lands in order, and a reply whose clock disagrees with its order
# is placed sensibly.
private PERSON = "0123456789abcdef0123456789abcdef"
private AGENT  = "burl-mcp on lenovo"

# A clock far ahead of this machine's: every remark stamped by it is
# later than "now" here, which is what a reply written on a machine whose
# clock runs behind sees.
private AHEAD = "2999-01-01T00:00:00.000Z"

private def note_titled(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find { |note| note.title == title } ||
    raise "no note titled #{title.inspect}"
end

private def line_of(db : Burl::Database, title : String, index : Int32) : String
  Burl::Notes.new(db.db).blocks.of(note_titled(db, title).id)[index].stable_id
end

private def texts(db : Burl::Database, title : String) : Array(String)
  Burl::Notes.new(db.db).annotations(note_titled(db, title).id).map(&.text)
end

private def with_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo\nthree")
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def with_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

describe "a remark's at (plan 185 slice 5)" do
  it "is now when the line has no later remark" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N", body: "a\nb")
      line = notes.blocks.of(note.id)[0].stable_id
      notes.annotate(note.id, line, "old", PERSON, "2020-01-01T00:00:00.000Z")

      before = Time.utc
      made = notes.annotate(note.id, line, "new", AGENT)

      Time.parse_iso8601(made.at).should be >= before.at_beginning_of_second
      made.at.should_not eq("2020-01-01T00:00:00.001Z")
    end
  end

  # The case the clamp is for, and its positive control: without it the
  # reply would be stamped now, before AHEAD, and read above the remark it
  # answers.
  it "is 1 ms after the line's latest remark when that is later than now" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N", body: "a\nb")
      line = notes.blocks.of(note.id)[0].stable_id
      notes.annotate(note.id, line, "question", PERSON, AHEAD)

      reply = notes.annotate(note.id, line, "answer", AGENT)

      reply.at.should eq("2999-01-01T00:00:00.001Z")
      texts(db, "N").should eq(["question", "answer"])
    end
  end

  it "counts a removed remark, because its writer saw it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N", body: "a")
      line = notes.blocks.of(note.id)[0].stable_id
      gone = notes.annotate(note.id, line, "taken back", PERSON, AHEAD)
      notes.remove_annotation(gone.stable_id)

      notes.annotate(note.id, line, "after", AGENT).at.should eq("2999-01-01T00:00:00.001Z")
    end
  end

  it "reads only the remark's own line" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N", body: "a\nb")
      a, b = notes.blocks.of(note.id).map(&.stable_id)
      notes.annotate(note.id, a, "far ahead", PERSON, AHEAD)

      notes.annotate(note.id, b, "elsewhere", AGENT).at.should_not start_with("2999")
    end
  end

  it "is never clamped when the caller pins it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N", body: "a")
      line = notes.blocks.of(note.id)[0].stable_id
      notes.annotate(note.id, line, "later", PERSON, AHEAD)

      pinned = notes.annotate(note.id, line, "pinned", PERSON, "2026-08-23T14:32:00.000Z")

      pinned.at.should eq("2026-08-23T14:32:00.000Z")
    end
  end

  # A foreign stamp that is the line's greatest STRING ("~" sorts after
  # every digit) must not hide the real latest time behind it
  # (burl-support's break pass of a7ea6e82, F3).
  it "clamps past the latest time that parses, skipping a foreign stamp alone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N", body: "a")
      line = notes.blocks.of(note.id)[0].stable_id
      notes.annotate(note.id, line, "real", PERSON, AHEAD)
      notes.annotate(note.id, line, "foreign", PERSON, "~ not a time")

      notes.annotate(note.id, line, "reply", AGENT).at.should eq("2999-01-01T00:00:00.001Z")
    end
  end

  it "ignores a stored at it cannot parse rather than refusing the remark" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "N", body: "a")
      line = notes.blocks.of(note.id)[0].stable_id
      notes.annotate(note.id, line, "foreign", PERSON, "not a time")

      notes.annotate(note.id, line, "mine", AGENT).at.should_not eq("not a time")
    end
  end
end

describe "replies while the other side is offline (plan 185 slice 5's offline AC)" do
  # A reply written on a fork BEFORE home's later replies, drained after
  # them: it lands between them in time order, and both copies read one
  # order once each has the other's remarks.
  it "places a reply drained after later home replies in time order, on both copies" do
    with_fork do |home, copy_path|
      home_notes = Burl::Notes.new(home.db)
      alpha = note_titled(home, "Alpha").id
      line = line_of(home, "Alpha", 1)
      home_notes.annotate(alpha, line, "paul asks", PERSON, "2026-11-16T10:00:00.000Z")
      home.save
      home.publish_copy_to(copy_path)

      with_copy(copy_path) do |copy, notes|
        notes.annotate(note_titled(copy, "Alpha").id, line, "agent answers offline", AGENT,
          "2026-11-16T10:05:00.000Z")
      end
      home_notes.annotate(alpha, line, "paul again", PERSON, "2026-11-16T10:10:00.000Z")
      home_notes.annotate(alpha, line, "paul once more", PERSON, "2026-11-16T10:20:00.000Z")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      expected = ["paul asks", "agent answers offline", "paul again", "paul once more"]
      texts(home, "Alpha").should eq(expected)

      home.save
      with_copy(copy_path) do |copy, _|
        copy.import_from!(home.path).conflict_count.should eq(0)
        texts(copy, "Alpha").should eq(expected)
      end
    end
  end

  # Two forks whose clocks are behind both answer the same remark, so the
  # clamp stamps both replies at its `at` + 1 ms. Home drains A and then B,
  # and B drains home, so each file inserted the pair in the opposite
  # order. They still read one order: a tie sorts on the remark's
  # `stable_id`, which every copy shares, never on the local rowid
  # (burl-support's break pass of a7ea6e82, F1).
  it "orders two slow-clock replies that tie on at the same way on every copy" do
    with_fork do |home, a_path|
      with_scratch_path do |b_path|
        alpha = note_titled(home, "Alpha").id
        line = line_of(home, "Alpha", 0)
        Burl::Notes.new(home.db).annotate(alpha, line, "from the future", PERSON, AHEAD)
        home.save
        home.publish_copy_to(a_path)
        home.publish_copy_to(b_path)
        ids = {} of String => String
        {a_path => "reply from a", b_path => "reply from b"}.each do |path, text|
          with_copy(path) do |copy, notes|
            made = notes.annotate(note_titled(copy, "Alpha").id, line, text, AGENT)
            made.at.should eq("2999-01-01T00:00:00.001Z")
            ids[text] = made.stable_id
          end
        end

        home.import_from!(a_path).conflict_count.should eq(0)
        home.import_from!(b_path).conflict_count.should eq(0)
        home.save
        with_copy(b_path) do |copy, _|
          copy.import_from!(home.path).conflict_count.should eq(0)
          replies = ["reply from a", "reply from b"].sort_by { |text| ids[text] }
          expected = ["from the future"] + replies
          texts(home, "Alpha").should eq(expected)
          texts(copy, "Alpha").should eq(expected)
        end
      end
    end
  end

  # A clock that disagrees with the order: home's remark was stamped by a
  # clock far ahead, and the fork's machine is behind it. Unclamped, the
  # fork's reply is stamped now and reads ABOVE the remark it answers, on
  # the fork and again at home after the drain.
  it "keeps a reply from a clock running behind under the remark it answers" do
    with_fork do |home, copy_path|
      alpha = note_titled(home, "Alpha").id
      line = line_of(home, "Alpha", 0)
      Burl::Notes.new(home.db).annotate(alpha, line, "from the future", PERSON, AHEAD)
      home.save
      home.publish_copy_to(copy_path)

      with_copy(copy_path) do |copy, notes|
        notes.annotate(note_titled(copy, "Alpha").id, line, "slow clock reply", AGENT)
        texts(copy, "Alpha").should eq(["from the future", "slow clock reply"])
      end

      home.import_from!(copy_path).conflict_count.should eq(0)
      texts(home, "Alpha").should eq(["from the future", "slow clock reply"])
    end
  end
end
