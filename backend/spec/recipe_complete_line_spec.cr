require "./spec_helper"

# Plan 430, RL8 unit 7 (Paul, 2026-12-21, REVIEW 2793): the step list
# reopened on a written line puts the step that line reads first, and a
# rest on a line shows its doc. `Complete.readings` gives every reading of
# one step's words, each as the step list offers it, and `Complete.near`
# the step a line no verb reads is nearest, as the lint mark suggests it.
# Each example says what was predicted.

private LINE_BODY = "Recipe: Tidy the inbox\n  Archive [[Old]]\n\n" \
                    "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

private LINE_TWO = [
  {30_i64, "Use as picture", "Verb: Use {a: text} and {b: attachment}\n  Doc: Posts a with b as its picture.\n  a: the post\n  b: the picture\n  Rename [[Inbox]] to a"},
  {31_i64, "Use as file", "Verb: Use {a: attachment} and {b: text}\n  Doc: Files a under the note named b.\n  a: the file\n  b: the title\n  Rename [[Inbox]] to b"},
]

private def line_vocab(verbs = [] of {Int64, String, String}) : Burl::Recipe::Vocabulary
  Burl::Recipe::Vocabulary.new(verbs, ->(_ref : Burl::WikiLinks::Ref) { 1_i64.as(Int64?) })
end

describe "Burl::Recipe::Complete.readings and .near (plan 430, RL8 unit 7)" do
  # Predicted: a built-in step reads as its one built-in, with the doc the
  # step list shows for it.
  it "reads a built-in step as that built-in, with its doc" do
    vocabulary = line_vocab
    offers = Burl::Recipe::Complete.readings(%(Rename [[Inbox]] to "Done"), vocabulary)
    offers.map(&.signature.pattern).should eq ["Rename {id: note} to {title: text}"]
    offers[0].doc.should eq Burl::Recipe::Complete.doc(offers[0].signature, vocabulary)
  end

  # Predicted: a call of this note's own verb reads as it, with its line,
  # given the note's text; without the text, nothing reads it.
  it "reads a step of this note's own verb, with its line, given the note's text" do
    offers = Burl::Recipe::Complete.readings("Archive both [[X]] and [[Y]]", line_vocab, LINE_BODY, 7_i64)
    offers.map { |o| {o.signature.pattern, o.local_line} }.should eq [{"Archive both {a: note} and {b: note}", 4}]
    Burl::Recipe::Complete.readings("Archive both [[X]] and [[Y]]", line_vocab).should be_empty
  end

  # Predicted: a line two verb notes read gives both, each once.
  it "gives both readings of a line two verbs read" do
    offers = Burl::Recipe::Complete.readings(%(Use "logo.png" and "Banner"), line_vocab(LINE_TWO))
    offers.compact_map(&.signature.note_id).sort!.should eq [30_i64, 31_i64]
  end

  # Predicted: a line no verb reads has no reading; the step nearest it is
  # the one the lint mark suggests, by its first word, and a first word no
  # step starts with has none.
  it "gives the step the mark suggests for a line no verb reads" do
    vocabulary = line_vocab
    Burl::Recipe::Complete.readings("Archive [[Old]] now", vocabulary).should be_empty
    near = Burl::Recipe::Complete.near("Archive [[Old]] now", vocabulary).not_nil!
    near.signature.pattern.should start_with "Archive"
    text = %(Recipe: R\n  Archive [[Old]] now)
    Burl::Recipe.lint(text, "recipe", vocabulary, nil).map(&.message)
      .should contain %(No verb reads this step. Did you mean "#{near.signature.pattern}"?)
    Burl::Recipe::Complete.near("Frobnicate [[Old]]", vocabulary).should be_nil
  end
end
