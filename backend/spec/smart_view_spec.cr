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
end
