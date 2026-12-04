require "./spec_helper"

private def calls_vocab(verbs = [] of {Int64, String, String}) : BurlRecipe::Vocabulary
  built_ins = [
    BurlRecipe::Signature.new("Archive {id: note}", "note.archive", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
    BurlRecipe::Signature.new("Rename {id: note} to {title: text}", "note.retitle", BurlRecipe::Kind::Note, BurlRecipe::Origin::BuiltIn),
  ]
  resolve = ->(_ref : BurlMd::WikiLinks::Ref) { 5_i64.as(Int64?) }
  BurlRecipe::Vocabulary.new(verbs, resolve, built_ins)
end

private PUBLIC_TIDY = {30_i64, "Tidy", "Verb: Tidy {x: note}\n  Doc: d\n  x: it\n  Archive x"}

describe BurlRecipe::Calls do
  it "reads each step that calls one verb, with its own words' columns" do
    reads = BurlRecipe::Calls.step_reads("Recipe: R\n  Rename [[A]] to \"B\"\n  Tidy [[A]]", calls_vocab([PUBLIC_TIDY]), 1_i64)
    reads.map { |r| {r.line, r.signature.name, r.words} }.should eq [
      {2, "note.retitle", [{2, 8}, {15, 17}]},
      {3, "Tidy", [{2, 6}]},
    ]
  end

  it "reads a call to the note's own private verb, and lists it apart from verb notes" do
    body = "Recipe: R\n  Sweep [[A]]\n  Tidy [[A]]\n\nVerb: Sweep {x: note}\n  Doc: d\n  x: it\n  Archive x"
    reads = BurlRecipe::Calls.step_reads(body, calls_vocab([PUBLIC_TIDY]), 1_i64)
    reads.find { |r| r.line == 2 }.try(&.signature.origin).should eq BurlRecipe::Origin::Local
    list = BurlRecipe::Calls.call_list(reads)
    list.verbs.should eq [30_i64]
    list.locals.map { |s| {s.label, s.line} }.should eq [{"Sweep", 5}]
  end

  it "lists each built-in once, in first-call order, after the verb notes" do
    reads = BurlRecipe::Calls.step_reads("Recipe: R\n  Archive [[A]]\n  Tidy [[A]]\n  Archive [[B]]\n  Rename [[A]] to \"C\"",
      calls_vocab([PUBLIC_TIDY]), 1_i64)
    list = BurlRecipe::Calls.call_list(reads)
    list.verbs.should eq [30_i64]
    list.built_ins.map(&.name).should eq ["note.archive", "note.retitle"]
  end

  it "leaves out a step no verb reads" do
    BurlRecipe::Calls.step_reads("Recipe: R\n  Frob [[A]]", calls_vocab, 1_i64).should be_empty
  end
end
