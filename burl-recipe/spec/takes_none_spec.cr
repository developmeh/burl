require "./spec_helper"

# A step given a value it does not take says what it takes and what it was
# given (PLAN -- testing the recipe language, slice 2). "Say it so only one
# fits" is kept for a step two clauses really do fit, which linter_spec has.

private def built_ins : Array(BurlRecipe::Signature)
  [BurlRecipe::Signature.new("Fill {n: note} with {t: rows}", "fill", nil, BurlRecipe::Origin::BuiltIn)] +
    BurlRecipe::Find.signatures
end

private def marks(steps : String) : Array(String)
  resolve = ->(ref : BurlMd::WikiLinks::Ref) { ref.target == "Inbox" ? 10_i64.as(Int64?) : nil }
  vocabulary = BurlRecipe::Vocabulary.new([] of {Int64, String, String}, resolve, built_ins)
  BurlRecipe::Linter.new("Recipe: r\n#{steps}", vocabulary, BurlRecipe::Graph.new(vocabulary), 1_i64, title: "This note")
    .run.reject(&.info).map(&.message)
end

private def says(steps : String, message : String) : Nil
  marks(steps).should eq([message])
end

describe "a step given a value it does not take" do
  it "says what a step of several clauses takes" do
    says %(  Count [[Inbox]] as c), %(Count takes a list here; [[Inbox]] is a note.)
    says %(  Tasks of "x" as t), %(Tasks of takes a note, tasks or notes here; "x" is text.)
    says %(  Notes of "{today}" as n), %(Notes of takes a note, notes or tasks here; "{today}" is a date.)
  end

  it "names the line of a name it was given" do
    says %(  Tasks of [[Inbox]] as t\n  Count t as c\n  Count c as d), %(Count takes a list here; c is text (line 3).)
  end

  it "says what a slot with its own reading rule takes" do
    tasks = %(  Tasks of [[Inbox]] as t\n)
    says %(#{tasks}  First [[Inbox]] of t as f), %(First takes a whole number from 1 here; [[Inbox]] is a note.)
    says %(#{tasks}  Last "2" of t as l), %(Last takes a whole number from 1 here; "2" is text.)
    says %(  Find [[Inbox]] as f), %(Find takes what to find and where here, as heading named "Log" in [[Plan]]; [[Inbox]] is a note.)
    says %(#{tasks}  Rows from t taking [[Inbox]] as r), %(Rows from takes a field such as .link, a query or count here; [[Inbox]] is a note.)
  end

  it "marks a quote where rows belong" do
    says %(  Fill [[Inbox]] with "x"), %(Fill takes rows here; "x" is text.)
    says %(  Fill [[Inbox]] with ""), %(Fill takes rows here; "" is text.)
  end
end
