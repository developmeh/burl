require "./spec_helper"
require "../src/burl_ui/find"

# Find-as-you-type's query model, specced against a real `.burl` rather
# than only photographed.
#
# The render scenarios prove a query reaches the screen; what they cannot
# show is *why* a row landed under TITLES rather than BODY, or that a
# half-typed regex resolves to "no results yet" instead of a stack trace
# -- and the second of those is the state the user is in for most of the
# keystrokes this feature exists for.
private def with_seeded_notes(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Storage engine", body: "chose sqlite over the alternatives")
    notes.create(nil, "sqlite research", body: "nothing much here")
    notes.create(nil, "App architecture", body: "the sqlite file is the document")
    notes.create(nil, "Unrelated", body: "no mention of the word at all")
    yield notes
  end
end

describe Burl::UI::Find do
  describe ".run" do
    it "returns nothing at all for an empty query" do
      with_seeded_notes do |notes|
        results = Burl::UI::Find.run(notes, "", Burl::UI::Find::Scope::All)
        results.hits.should be_empty
        results.rows.should be_empty
        results.error.should be_nil
      end
    end

    it "groups title matches above body matches, each under its own header" do
      with_seeded_notes do |notes|
        results = Burl::UI::Find.run(notes, "sqlite", Burl::UI::Find::Scope::All)
        # One note has it in the title, two only in the body.
        results.hits.select(&.in_title).map(&.title).should eq(["sqlite research"])
        results.hits.reject(&.in_title).map(&.title)
          .sort.should eq(["App architecture", "Storage engine"])
        results.rows.select(&.note_id.nil?).map(&.text)
          .should eq(["TITLES (1)", "BODY (2)"])
        # ...and the title match is drawn first, whatever bm25 thought.
        results.rows.first.text.should eq("TITLES (1)")
        results.rows[1].text.should eq("sqlite research")
      end
    end

    it "puts every hit's row after its own section header, in selection order" do
      with_seeded_notes do |notes|
        results = Burl::UI::Find.run(notes, "sqlite", Burl::UI::Find::Scope::All)
        # `hit_index` is an index into `hits`, and the two have to agree
        # or Down walks a different list than the one on screen.
        results.rows.compact_map(&.hit_index).should eq((0...results.hits.size).to_a)
        results.rows.compact_map(&.note_id).should eq(results.hits.map(&.id))
      end
    end

    it "asks FTS itself which hits matched in the title, not a substring test" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # "Another one" contains the letters "or" inside "Another" but
        # not the *token* -- a substring test would file this under
        # TITLES for the query below, and FTS5 does not.
        note = notes.create(nil, "Another one", body: "the word or is in here")
        results = Burl::UI::Find.run(notes, "or", Burl::UI::Find::Scope::All)
        results.hits.map(&.id).should contain(note.id)
        results.hits.find { |h| h.id == note.id }.not_nil!.in_title.should be_false
      end
    end

    it "searches titles only in the tree scope, so BODY never appears" do
      with_seeded_notes do |notes|
        results = Burl::UI::Find.run(notes, "sqlite", Burl::UI::Find::Scope::Titles)
        results.hits.map(&.title).should eq(["sqlite research"])
        results.hits.all?(&.in_title).should be_true
        results.rows.select(&.note_id.nil?).map(&.text).should eq(["TITLES (1)"])
      end
    end

    it "matches a real pattern in the regexp scope" do
      with_seeded_notes do |notes|
        results = Burl::UI::Find.run(notes, "^S(torage|omething)", Burl::UI::Find::Scope::Regexp)
        results.hits.map(&.title).should eq(["Storage engine"])
        # The pattern anchors on the title, so this is a title match --
        # decided by re-running the identical `Regex`, not guessed.
        results.hits.first.in_title.should be_true
      end
    end

    it "reports a body-only regexp match as a body match" do
      with_seeded_notes do |notes|
        results = Burl::UI::Find.run(notes, "docum.nt", Burl::UI::Find::Scope::Regexp)
        results.hits.map(&.title).should eq(["App architecture"])
        results.hits.first.in_title.should be_false
      end
    end

    it "treats a half-typed FTS query as no results, not an exception" do
      with_seeded_notes do |notes|
        # FTS5 rejects an unterminated string outright; typing a quote is
        # an ordinary keystroke.
        results = Burl::UI::Find.run(notes, %("sql), Burl::UI::Find::Scope::All)
        results.hits.should be_empty
        results.error.should_not be_nil
      end
    end

    it "treats a half-typed regex as no results, not an exception" do
      with_seeded_notes do |notes|
        results = Burl::UI::Find.run(notes, "[a-", Burl::UI::Find::Scope::Regexp)
        results.hits.should be_empty
        results.error.should_not be_nil
      end
    end

    it "finds nothing, without an error, for a query that simply matches nothing" do
      with_seeded_notes do |notes|
        results = Burl::UI::Find.run(notes, "zzzznothing", Burl::UI::Find::Scope::All)
        results.hits.should be_empty
        results.rows.should be_empty
        results.error.should be_nil
      end
    end
  end

  describe ".empty_text" do
    it "distinguishes not-asked-yet, refused, and answered-with-nothing" do
      empty = Burl::UI::Find::EMPTY
      broken = Burl::UI::Find::Results.new(
        hits: [] of Burl::UI::Find::Hit, rows: [] of Burl::UI::Find::Row, error: "boom")
      # Nothing asked, nothing said: the query box's own placeholder is
      # the prompt, and the list stays blank rather than echoing it.
      Burl::UI::Find.empty_text("", empty).should be_nil
      # A refused query must not read as an answered one -- this is the
      # distinction the whole method exists for.
      Burl::UI::Find.empty_text("[a-", broken).should eq("bad pattern")
      Burl::UI::Find.empty_text("zzz", empty).should eq("no results")
    end
  end

  describe ".header" do
    it "counts the hits, not the rows -- section headers are not results" do
      hits = [
        Burl::UI::Find::Hit.new(id: 1_i64, title: "a", in_title: true),
        Burl::UI::Find::Hit.new(id: 2_i64, title: "b", in_title: false),
      ]
      results = Burl::UI::Find.build(hits)
      results.rows.size.should eq(4) # two headers, two results
      Burl::UI::Find.header(results).should eq("RESULTS - 2")
    end
  end

  # Plan 410 (Paul, 2026-10-14): Ctrl+G names a note as `#n` and a line of
  # the open note as `:n` (frames F6', F7', F11, F11c, F11d).
  describe "a selector" do
    it "is a prefix and a whole number, stripped; anything else is text" do
      {"#175" => "175", " #4 " => "4", "#007" => "007", "4" => nil, "#" => nil, "#4a" => nil, "#-4" => nil, "# 4" => nil, "" => nil}.each do |q, n|
        {q, Burl::UI::Find.note_number(q)}.should eq({q, n})
      end
      {":28" => "28", ":" => nil, "28" => nil, "#28" => nil}.each do |q, n|
        {q, Burl::UI::Find.line_number(q)}.should eq({q, n})
      end
    end

    it "lists the note #n names, alone, under NOTE n, selected (F6')" do
      with_seeded_notes do |notes|
        results = Burl::UI::Find.run(notes, "#2", Burl::UI::Find::Scope::All)
        results.rows.map { |r| {r.text, r.note_id, r.hit_index} }.should eq([
          {"NOTE 2", nil, nil}, {"sqlite research", 2_i64, 0},
        ])
        results.missing.should be_nil
        Burl::UI::Find.header(results).should eq("RESULTS - 1")
      end
    end

    it "never searches text with #n, so a note mentioning the digits is not listed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Chapter 1", body: "see chapter 2")
        notes.create(nil, "Chapter 2", body: "the second")
        Burl::UI::Find.run(notes, "#2", Burl::UI::Find::Scope::All).rows.map(&.text).should eq(["NOTE 2", "Chapter 2"])
        Burl::UI::Find.run(notes, "#9", Burl::UI::Find::Scope::All).rows.should be_empty
      end
    end

    it "says #n names no note, above no results (F7')" do
      with_seeded_notes do |notes|
        {"#99", "#99999999999999999999"}.each do |q|
          results = Burl::UI::Find.run(notes, q, Burl::UI::Find::Scope::All)
          results.rows.should be_empty
          Burl::UI::Find.missing_text(results).should eq("no note #{q.lchop('#')}")
          Burl::UI::Find.empty_text(q, results).should eq("no results")
        end
      end
    end

    it "searches bare digits as text, as any query" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Packing", body: "pack 99 cables")
        results = Burl::UI::Find.run(notes, "99", Burl::UI::Find::Scope::All)
        results.missing.should be_nil
        results.rows.map(&.text).should eq(["BODY (1)", "Packing"])
      end
    end

    it "lists line n of the open note, as written, under LINE n OF <title> (F11)" do
      with_seeded_notes do |notes|
        open = Burl::UI::Find::OpenNote.new(7_i64, "A nested note", "# A nested note\n\nDepth 2, with a **bold** claim")
        results = Burl::UI::Find.run(notes, ":3", Burl::UI::Find::Scope::All, open_note: open)
        results.rows.map { |r| {r.text, r.note_id, r.hit_index} }.should eq([
          {"LINE 3 OF A NESTED NOTE", nil, nil}, {"Depth 2, with a **bold** claim", 7_i64, 0},
        ])
        results.hits.first.line.should eq(3)
        # Line 2 is the blank one: blank lines count.
        Burl::UI::Find.run(notes, ":2", Burl::UI::Find::Scope::All, open_note: open).hits.first.title.should eq("")
      end
    end

    it "says a line past the end names the note and its count, and no note open says so (F11c, F11d)" do
      with_seeded_notes do |notes|
        open = Burl::UI::Find::OpenNote.new(7_i64, "A nested note", "a\nb\nc")
        past = Burl::UI::Find.run(notes, ":99", Burl::UI::Find::Scope::All, open_note: open)
        Burl::UI::Find.missing_text(past).should eq("no line 99: A nested note has 3")
        Burl::UI::Find.empty_text(":99", past).should be_nil
        Burl::UI::Find.missing_text(Burl::UI::Find.run(notes, ":0", Burl::UI::Find::Scope::All, open_note: open)).should eq("no line 0: A nested note has 3")
        none = Burl::UI::Find.run(notes, ":3", Burl::UI::Find::Scope::All)
        Burl::UI::Find.missing_text(none).should eq("no note is open")
        Burl::UI::Find.empty_text(":3", none).should be_nil
      end
    end
  end

  describe ".next_scope" do
    it "cycles all -> .re -> tree -> all" do
      s = Burl::UI::Find::Scope::All
      s = Burl::UI::Find.next_scope(s)
      s.should eq(Burl::UI::Find::Scope::Regexp)
      s = Burl::UI::Find.next_scope(s)
      s.should eq(Burl::UI::Find::Scope::Titles)
      Burl::UI::Find.next_scope(s).should eq(Burl::UI::Find::Scope::All)
    end

    it "labels the chips the way the mockup does" do
      Burl::UI::Find.scopes.map { |s| Burl::UI::Find.chip_label(s) }
        .should eq(["all", ".re", "tree"])
    end
  end
end
