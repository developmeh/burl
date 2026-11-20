require "./spec_helper"
require "../src/burl"

# #557: SmartView kept a list of keys, `KEYS`, checked before the `case`
# that reads each key, so a key with a constant and an arm but missing
# from the list was read as unknown and silently dropped (#538's
# `archived:` round-tripped to its default that way). The list is gone:
# a key is known exactly when `.parse` has an arm for it. This asserts
# the property the list kept breaking: every line `.serialize` writes is
# read back as a clause, never as an unknown key.

private alias SV = Burl::SmartView
private alias Q = Burl::Search::Query

# Two queries, because loose terms and explicit groups are two modes:
# `.serialize` writes `tag:`, `pair:`, `prio:` and `question:` lines for
# the first and `group:` lines for the second, never both.
private def every_key_queries : Array(Q)
  common = {
    text:             "due tomorrow",
    kinds:            [Burl::Search::Kind::Body, Burl::Search::Kind::Questions],
    match:            Burl::Search::Match::Regexp,
    case_sensitive:   false,
    scope:            [Burl::Search::Place.new(stable_id: "c" * 32)],
    context_lines:    0,
    include_archived: true,
  }
  loose = Q.new(**common, tags: [
    Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
    Burl::Search::Pair.new(key: "ike", value: "sched"),
    Burl::Search::Priority.new(letter: 'B'),
    Burl::Search::Question.new(state: Burl::Search::QuestionState::Open),
  ] of Burl::Search::Term)
  grouped = Q.new(**common, groups: [
    Burl::Search::Group.new(join: Burl::Search::Join::All, terms: [
      Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "desk"),
    ] of Burl::Search::Term),
    Burl::Search::Group.new(join: Burl::Search::Join::Any, terms: [
      Burl::Search::Priority.new(letter: 'A'),
    ] of Burl::Search::Term),
  ])
  [loose, grouped]
end

describe "SmartView's clause keys (#557)" do
  it "reaches every key the format has, so the next check is about all of them" do
    keys = every_key_queries.flat_map { |q| SV.serialize(q) }.map(&.partition(':')[0]).uniq.sort
    keys.should eq(%w[archived case find group in kind lines match pair prio question tag])
  end

  it "reads back every line .serialize writes as a clause, never as an unknown key" do
    every_key_queries.each do |query|
      parsed = SV.parse(SV.serialize(query).join('\n'))
      parsed.unknown_keys.should be_empty
      parsed.refused.should be_empty
      parsed.elements.map(&.kind).uniq.should eq([SV::ElementKind::Clause])
      parsed.query.should eq(query)
    end
  end

  it "still calls a key with no arm unknown, and keeps reading the rest" do
    parsed = SV.parse("colour:red\nfind:x")
    parsed.unknown_keys.should eq(["colour:red"])
    parsed.query.text.should eq("x")
  end
end
