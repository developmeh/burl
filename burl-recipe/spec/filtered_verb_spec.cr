require "./spec_helper"

# A verb that reads as a reading step followed by one or more of its
# filters takes a built-in's name (BUG FILTERVERB). The bare step's words
# were compared before, so a filtered one passed and then won over burl's.

private def built_ins : Array(BurlRecipe::Signature)
  BurlRecipe::TaskSets.tasks_of + BurlRecipe::TaskSets.notes_of
end

private def resolved : Proc(BurlMd::WikiLinks::Ref, Int64?)
  ->(ref : BurlMd::WikiLinks::Ref) { ref.target == "Inbox" ? 10_i64.as(Int64?) : nil }
end

# Every problem of `body`, the information marks aside.
private def problems(body : String, verbs = [] of {Int64, String, String}, id : Int64 = 1_i64) : Array({Int32, String})
  vocabulary = BurlRecipe::Vocabulary.new(verbs, resolved, built_ins)
  BurlRecipe::Linter.new(body, vocabulary, BurlRecipe::Graph.new(vocabulary), id, title: "This note").run
    .reject(&.info).map { |p| {p.line, p.message} }
end

private def verb(head : String) : String
  slots = head.scan(/\{(\w+):/).map { |found| "  #{found[1]}: it\n" }.join
  "Verb: #{head}\n  Doc: d\n#{slots}  Count x as k\n"
end

private def private_case(head : String) : Array({Int32, String})
  problems("Recipe: r\n  Doc: d\n  Count [[Inbox]] as c\n\n#{verb(head)}")
end

private def public_case(head : String) : Array({Int32, String})
  body = verb(head)
  problems(body, [{20_i64, "Reader", body}], 20_i64)
end

private def taken?(marks : Array({Int32, String}), line : Int32, label : String) : Bool
  marks.any? { |at, message| at == line && message.starts_with?("A verb may not take a built-in's name: #{label}") }
end

# Each filter's first form alone, and its later form after another filter.
private def filtered(label : String, filters) : Array(String)
  filters.flat_map do |forms|
    forms.flat_map do |(first, later)|
      other = first.starts_with?("with status") ? "without status {xs: text}" : "with status {s: text}"
      ["#{label} {x: note} #{first}", "#{label} {x: note} #{other} #{later}"]
    end
  end
end

describe "a verb worded like a filtered reading step" do
  tasks = filtered("Tasks of", BurlRecipe::TaskSets::FILTERS)
  notes = filtered("Notes of", BurlRecipe::TaskSets::NOTE_FILTERS)

  it "covers every filter of both steps, alone and after and" do
    {tasks.size, notes.size}.should eq({14, 16})
  end

  {"Tasks of" => tasks, "Notes of" => notes}.each do |label, heads|
    heads.each do |head|
      it "marks #{head}, private and public" do
        taken?(private_case(head), 5, label).should be_true
        taken?(public_case(head), 1, label).should be_true
      end
    end
  end

  it "says it once, however many kinds burl's step takes" do
    {private_case("Tasks of {x: note}"), public_case("Notes of {x: note} with status {s: text}")}.each do |marks|
      marks.count { |_, message| message.includes?("built-in's name") }.should eq 1
    end
  end

  it "marks it whatever the kinds of its slots" do
    taken?(public_case("Tasks of {x: text} with status {s: note}"), 1, "Tasks of").should be_true
  end

  it "leaves the built-in step unambiguous in another recipe" do
    body = verb("Tasks of {x: note} with status {s: text}")
    problems("Recipe: r\n  Tasks of [[Inbox]] with status \"open\" as a", [{20_i64, "Reader", body}])
      .should eq [] of {Int32, String}
  end

  {"Tasks of {x: note} for {p: text}",
   "Tasks of {x: note} with status {s: text} for {p: text}",
   "Tasks of {x: note} with status open",
   "Tasks of {x: note} with colour {s: text}",
   "Tasks of {x: note} with status {s: text} and {p: text}",
  }.each do |head|
    it "does not mark #{head}" do
      marks = private_case(head) + public_case(head)
      marks.select { |_, message| message.includes?("built-in's name") }.should eq [] of {Int32, String}
    end
  end
end
