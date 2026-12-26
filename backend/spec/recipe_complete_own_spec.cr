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

# Since RL8 unit 5c the reading steps follow the built-ins: "Arch" finds
# Notes of through its Doc line, "archived ones included", ranked as
# every built-in is.
# Since RL8 unit 6 "Arch" also finds Make rich text note, a-r-c-h in its
# words, the one row the Make <format> note family has. Since its second half,
# "Arch" also finds burl's own Move tasks from, by the form with matching:
# a-r-c-h in "tasks from ... matching", its family's one row (plan 2786).
# Find note linking to follows it, by "including archived" in its Doc line
# (note 3044).
describe "Burl::Recipe::Complete.steps with the note's own verbs" do
  it "offers the note's own verb first, with its line, its Doc and slot lines, then the built-ins" do
    offers = Burl::Recipe::Complete.steps("Arch", own_vocab, OWN_BODY, 2, 7_i64)
    offers.map { |o| {o.signature.pattern, o.local_line, o.shadowed} }.should eq [
      {"Archive both {a: note} and {b: note}", 5, false},
      {"Archive {id: note}", nil, false},
      {"Make rich text note {title: text} under {parent: note}", nil, false},
      {"Move tasks from {from: note} matching {q: text} to {to: note}", nil, false},
      {"Find note linking to {to: note}", nil, false},
      {"Notes of {x: note}", nil, false},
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
    offers.map(&.local_line).should eq [nil, nil, nil, nil, nil]
  end

  it "keeps a shadowed public verb note, after the note's own and marked so it is not picked" do
    offers = Burl::Recipe::Complete.steps("Arch", own_vocab([PUBLIC_BOTH]), OWN_BODY, 2, 7_i64)
    offers.map { |o| {o.local_line, o.signature.note_id, o.shadowed} }.should eq [
      {5, 7_i64, false},
      {nil, 20_i64, true},
      {nil, nil, false},
      {nil, nil, false},
      {nil, BurlRecipe::Stdlib::MOVE_MATCHING, false},
      {nil, nil, false},
      {nil, nil, false},
    ]
  end

  it "offers as before when given no note text: a fence, or a caller that has none" do
    offers = Burl::Recipe::Complete.steps("Arch", own_vocab([PUBLIC_BOTH]))
    offers.map { |o| {o.signature.note_id, o.shadowed} }.should eq [{20_i64, false}, {nil, false}, {nil, false}, {BurlRecipe::Stdlib::MOVE_MATCHING, false}, {nil, false}, {nil, false}]
  end
end

# Plan 430 RL3d: the completer offers signatures now, and keeps the order
# and the one row per verb note its phrases had. Both found by mutants
# that survived every other spec.
describe "Burl::Recipe::Complete.steps, one row per verb and in name order" do
  # Predicted: Zap before Zip, by their words, though Zip is written first.
  it "lists the note's own verbs by their words when they rank alike" do
    body = "Recipe: R\n  Z\n\nVerb: Zip {x: note}\n  Doc: d\n  x: it\n  Archive x\n\n" \
           "Verb: Zap {x: note}\n  Doc: d\n  x: it\n  Archive x"
    offers = Burl::Recipe::Complete.steps("Z", own_vocab, body, 1, 7_i64)
    offers.compact_map(&.local_line).should eq [9, 4]
  end

  # Predicted: one row for the verb note File, though it has two clauses.
  it "offers a verb note with two clauses once" do
    file = {30_i64, "File", "Verb: File {x: note} into {to: note}\n  Doc: Files it.\n  x: it\n  to: where\n  Archive x\n\n" \
                            "Verb: File {x: text} into {to: note}\n  Doc: Files a title.\n  x: the title\n  to: where\n  Rename to to x"}
    offers = Burl::Recipe::Complete.steps("File", own_vocab([file]))
    offers.count(&.signature.note_id.== 30_i64).should eq 1
    offers.find!(&.signature.note_id.== 30_i64).signature.pattern.should eq "File {x: note} into {to: note}"
  end
end
