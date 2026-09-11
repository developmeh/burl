require "./spec_helper"

# `Burl::SmartView` (#500): the clause grammar a smart view's body is
# written in. Round trips are the feature -- a query serialised and
# parsed is the same query, byte for byte on the way out -- and so are
# the refusals: a line that does not parse is reported and never
# repaired, an unknown key is kept and ignored (ADR-0039).
private alias SV = Burl::SmartView
private alias Q = Burl::Search::Query
private alias Kind = Burl::Search::Kind

describe Burl::SmartView do
  describe ".serialize" do
    it "writes one clause per line, one kind per line, ids for scope, in a fixed order" do
      q = Q.new(text: "burl", kinds: [Kind::Tasks, Kind::Titles], match: Burl::Search::Match::Regexp,
        scope: [Burl::Search::Place.new(stable_id: "b" * 32, exclude: true),
                Burl::Search::Place.new(stable_id: "a" * 32)],
        tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home", exclude: true),
               Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
               Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "old", exclude: true)],
        context_lines: 2)
      SV.serialize(q).should eq([
        "find:burl",
        "match:regex",
        "kind:titles",
        "kind:tasks",
        "in:+#{"a" * 32}",
        "in:-#{"b" * 32}",
        "tag:+burl",
        "tag:-+old",
        "tag:-@home",
        "lines:2",
      ])
    end

    it "writes nothing for a default that reads back as itself" do
      # Text mode, every kind, one context line: the defaults are absent
      # so a view saved from an untouched drawer is one `find:` line.
      SV.serialize(Q.new(text: "x")).should eq(["find:x"])
    end
  end

  describe ".parse" do
    it "round-trips every field" do
      q = Q.new(text: "due tomorrow", kinds: [Kind::Body, Kind::Tags],
        scope: [Burl::Search::Place.new(stable_id: "c" * 32)],
        tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl", exclude: true)],
        context_lines: 0)
      parsed = SV.parse(SV.body(q))
      parsed.refused.should be_empty
      parsed.query.should eq(q)
      SV.serialize(parsed.query).should eq(SV.serialize(q))
    end

    it "reads no kind line as every kind, and ignores order and blanks" do
      parsed = SV.parse("\nlines:1\n\nfind:burl\n")
      parsed.refused.should be_empty
      parsed.query.text.should eq("burl")
      parsed.query.kinds.should eq(Q::ALL_KINDS)
    end

    it "keeps an unknown key and refuses a value it cannot read" do
      parsed = SV.parse("find:burl\ncolour:red\nkind:bodies\nlines:7\nin:abc\ntag:burl\nmatch:fuzzy")
      parsed.query.text.should eq("burl")
      parsed.query.kinds.should eq(Q::ALL_KINDS)
      parsed.refused.should eq(["kind:bodies", "lines:7", "in:abc", "tag:burl", "match:fuzzy"])
    end

    it "spells kinds with the drawer's own words" do
      Kind.each do |kind|
        SV.kind_of(SV.kind_word(kind)).should eq(kind)
      end
      SV.kind_word(Kind::Body).should eq("body")
    end
  end

  describe ".rewrite" do
    # #507's editor writes here, and this is the assertion that makes it
    # worth writing: the clauses a person did not touch keep the
    # `stable_id` they had. A count is not that assertion -- the bug this
    # guards against leaves the count right and every id wrong, which is
    # exactly the shape burl-eb found on 2026-09-10 in a resolver spec
    # that asserted a parent and an icon and never the sort key.
    it "keeps the surviving clauses' ids when one is removed from the middle" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        before = Q.new(text: "burl",
          tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
                 Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home")],
          context_lines: 2)
        view = notes.create(nil, "Kept", body: SV.body(before), format: Burl::Note::VIEW_FORMAT)
        was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        was.keys.should eq(["find:burl", "tag:+burl", "tag:@home", "lines:2"])

        # Drop `+burl`, the clause with two clauses under it: the two that
        # follow shift up by one line, which is precisely where
        # `#set_body`'s index equality would re-mint them.
        after = Q.new(text: "burl",
          tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home")],
          context_lines: 2)
        notes.set_body_lines(view.id, SV.rewrite(after, notes.blocks.of(view.id)))

        now = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        now.keys.should eq(["find:burl", "tag:@home", "lines:2"])
        now["find:burl"].should eq(was["find:burl"])
        now["tag:@home"].should eq(was["tag:@home"])
        now["lines:2"].should eq(was["lines:2"])
      end
    end

    it "mints a new id for a clause that was not there, and only for that one" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        view = notes.create(nil, "Kept", body: SV.body(Q.new(text: "burl")),
          format: Burl::Note::VIEW_FORMAT)
        was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }

        added = Q.new(text: "burl", match: Burl::Search::Match::Regexp)
        notes.set_body_lines(view.id, SV.rewrite(added, notes.blocks.of(view.id)))

        now = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        now.keys.should eq(["find:burl", "match:regex"])
        now["find:burl"].should eq(was["find:burl"])
        was.values.should_not contain(now["match:regex"])
      end
    end

    it "hands two ids to two identical clauses rather than one id to both" do
      # A body hand-edited into a duplicate line. `#set_body_lines` would
      # refuse one id claimed twice, so the pool is consumed rather than
      # looked up -- a view that opens beats a view that is tidy.
      blocks = [
        Burl::Blocks::Block.new(id: 1_i64, note_id: 1_i64, ordinal: "a",
          text: "find:burl", rich_spans: nil, stable_id: "a" * 32),
        Burl::Blocks::Block.new(id: 2_i64, note_id: 1_i64, ordinal: "b",
          text: "find:burl", rich_spans: nil, stable_id: "b" * 32),
      ]
      SV.rewrite(Q.new(text: "burl"), blocks).should eq([{"a" * 32, "find:burl"}])
      SV.rewrite(Q.new(text: "burl"), [] of Burl::Blocks::Block)
        .should eq([{nil, "find:burl"}])
    end

    it "is what the whole-body path is not: #set_body re-mints the shifted ids" do
      # The characterisation this whole method exists for, asserted so
      # that "why not just call #set_body" has an answer a run can print.
      # If this ever goes red because `#set_body` learned to carry ids,
      # that is good news and `.rewrite` becomes redundant -- delete it
      # deliberately rather than letting this example be edited quiet.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        before = Q.new(text: "burl",
          tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
                 Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home")])
        view = notes.create(nil, "Kept", body: SV.body(before), format: Burl::Note::VIEW_FORMAT)
        was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }

        after = Q.new(text: "burl",
          tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home")])
        notes.set_body(view.id, SV.body(after))

        now = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        now.keys.should eq(["find:burl", "tag:@home"])
        # The first line did not move and keeps its id; the one that
        # shifted up is a different clause to every other copy.
        now["find:burl"].should eq(was["find:burl"])
        now["tag:@home"].should_not eq(was["tag:@home"])
      end
    end
  end
end
