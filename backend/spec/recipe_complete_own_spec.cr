require "./spec_helper"

# Plan 430 RLC (REVIEW 2127, Paul 2026-12-04): the step list offers a
# recipe note's own verbs, first, and a public verb note one of them
# shadows stays listed but cannot be picked.

private OWN_BODY = "Recipe: Tidy the inbox\n  Archive [[Old]]\n  Arch\n\n" \
                   "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

private PUBLIC_BOTH = {20_i64, "Archive both", "Verb: Archive both {a: note} and {b: note}\n  Doc: Public.\n  a: x\n  b: y\n  Archive a"}

private def own_vocab(verbs = [] of {Int64, String, String}) : Burl::Recipe::Vocabulary
  Burl::Recipe::Vocabulary.new(verbs, ->(_ref : Burl::WikiLinks::Ref) { nil.as(Int64?) })
end

describe "Burl::Recipe::Complete.steps with the note's own verbs" do
  it "offers the note's own verb first, with its line, its Doc and slot lines, then the built-ins" do
    offers = Burl::Recipe::Complete.steps("Arch", own_vocab, OWN_BODY, 2, 7_i64)
    offers.map { |o| {o.phrase.pattern, o.local_line, o.shadowed} }.should eq [
      {"Archive both {a: note} and {b: note}", 5, false},
      {"Archive {id: note}", nil, false},
    ]
    offers[0].doc.should eq [
      {"", "Archives two notes."},
      {"a", "note. The first."},
      {"b", "note. The second."},
      {"Doc from", "the Doc: line of this note's Archive both (line 5)."},
    ]
  end

  it "does not offer a verb inside its own block, where the call would loop" do
    body = OWN_BODY + "\n  Arch"
    offers = Burl::Recipe::Complete.steps("Arch", own_vocab, body, 10, 7_i64)
    offers.map(&.local_line).should eq [nil]
  end

  it "keeps a shadowed public verb note, after the note's own and marked so it is not picked" do
    offers = Burl::Recipe::Complete.steps("Arch", own_vocab([PUBLIC_BOTH]), OWN_BODY, 2, 7_i64)
    offers.map { |o| {o.local_line, o.phrase.note_id, o.shadowed} }.should eq [
      {5, nil, false},
      {nil, 20_i64, true},
      {nil, nil, false},
    ]
  end

  it "offers as before when given no note text: a fence, or a caller that has none" do
    offers = Burl::Recipe::Complete.steps("Arch", own_vocab([PUBLIC_BOTH]))
    offers.map { |o| {o.phrase.note_id, o.shadowed} }.should eq [{20_i64, false}, {nil, false}]
  end
end
