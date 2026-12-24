require "./spec_helper"

# Epic RECIPES 2, slice 3: a recipe stays accepted when burl itself writes a
# renamed heading into its step (note 2892, *Acceptance follows burl's own
# rewrite*; burl-coordinator and security-coordinator, 2026-12-22). Each
# example is a row of that note's table, with what it predicts.

private AC_PLAN = "## Costs\n\n| A |\n|---|\n| 1 |\n\n## Log\n\nText"

private record AcceptCase, notes : Burl::Notes, plan : Burl::Note, recipe : Burl::Note, acceptance : Burl::Recipe::Acceptance do
  def accepted? : Bool
    acceptance.accepted?(recipe.id)
  end

  def body : String
    notes.find(recipe.id).not_nil!.body
  end

  # `lines` typed over the note's lines that read as their keys.
  def retype!(lines : Hash(String, String)) : Nil
    notes.set_body_lines(plan.id, notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), lines[b.text]? || b.text} })
  end
end

# A recipe with `step`, its ids written, accepted on this computer.
private def ac_case(db, step : String = %(Find "h2[Costs] > table" in [[Plan]] as got), more : String = "") : AcceptCase
  notes = Burl::Notes.new(db.db)
  plan = notes.create(nil, "Plan", AC_PLAN, format: "markdown")
  body = "Recipe: R\n  #{step}#{more}"
  body = Burl::Recipe::TableRefs.bind(notes, body) || body
  body = Burl::Recipe::PlaceRefs.bind(notes, body) || body
  recipe = notes.create(nil, "R", body, format: "recipe")
  acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
  acceptance.accept!(recipe.id).should be_true
  AcceptCase.new(notes, plan, recipe, acceptance)
end

describe "an accept carried over burl's own rewrite of a step" do
  # Predicted: still accepted, at the time it was, with the new name in the
  # step: a place, and a table's name as well.
  it "stays when a heading is renamed, and keeps its time" do
    [%(Find "h2[Costs] > table" in [[Plan]] as got), %(Find table named "Costs" in [[Plan]] as got),
     %(Add text "New" to heading named "Costs" in [[Plan]])].each do |step|
      with_test_db do |db|
        a = ac_case(db, step)
        db.db.exec("UPDATE recipe_acceptance SET accepted_at = '2026-01-02T03:04:05.000Z'")
        spec_sign_recipe_accepts!(db)
        a.retype!({"## Costs" => "## Spend"})
        a.body.should contain "Spend"
        a.accepted?.should be_true
        db.db.query_one("SELECT accepted_at FROM recipe_acceptance WHERE note_stable_id = ?", a.recipe.stable_id, as: String).should eq "2026-01-02T03:04:05.000Z"
      end
    end
  end

  # Predicted: the query decides what is found, so the words are as accepted.
  it "stays when a second table is found and its id is added" do
    with_test_db do |db|
      a = ac_case(db)
      lines = a.notes.blocks.of(a.plan.id).map { |b| {b.stable_id.as(String?), b.text} }
      ["", "| B |", "|---|", "| 2 |"].reverse_each { |text| lines.insert(5, {nil, text}) }
      before = a.body
      a.notes.set_body_lines(a.plan.id, lines)
      a.body.should_not eq before
      a.accepted?.should be_true
    end
  end

  # Predicted: burl writes the new name, and the accept that was not there
  # does not come back with it.
  it "is not given to a recipe that was edited since it was accepted" do
    with_test_db do |db|
      a = ac_case(db)
      a.notes.set_body(a.recipe.id, a.body + "\n  Delete [[Plan]]")
      a.retype!({"## Costs" => "## Spend"})
      a.body.should contain "Spend"
      a.accepted?.should be_false
    end
  end

  # Predicted: the words a person sees are the same and the accept is gone; a
  # rename after it does not bring it back.
  it "is not given to a recipe whose hidden id somebody changed" do
    with_test_db do |db|
      a = ac_case(db)
      id = a.notes.blocks.of(a.plan.id).find!(&.text.== "| A |").stable_id
      other = a.notes.blocks.of(a.plan.id).find!(&.text.== "Text").stable_id
      a.notes.set_body(a.recipe.id, a.body.sub(id, other))
      a.accepted?.should be_false
      a.retype!({"## Costs" => "## Spend"})
      a.accepted?.should be_false
    end
  end

  # Predicted: a verb it calls was edited, so it was not accepted just before.
  it "is not given to a recipe whose verb was edited since" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      verb = notes.create(nil, "Tidy", "Verb: Tidy {n: note}\n  Doc: Tidies.\n  n: The note.\n  Archive n", format: "recipe")
      notes.create(nil, "Old", "Old")
      a = ac_case(db, more: "\n  Tidy [[Old]]")
      a.accepted?.should be_true
      a.notes.set_body(verb.id, "Verb: Tidy {n: note}\n  Doc: Tidies.\n  n: The note.\n  Delete n")
      a.retype!({"## Costs" => "## Spend"})
      a.body.should contain "Spend"
      a.accepted?.should be_false
    end
  end

  # Predicted: the place finds the same table under a heading with another id,
  # and the query decides what is found, so the words are as accepted.
  it "stays when a heading over the same table is typed again" do
    with_test_db do |db|
      a = ac_case(db)
      before = a.body
      a.notes.set_body_lines(a.plan.id, a.notes.blocks.of(a.plan.id).map { |b| {b.text == "## Costs" ? nil : b.stable_id.as(String?), b.text} })
      a.body.should_not eq before
      a.accepted?.should be_true
    end
  end

  # Predicted: the step takes the heading made again under its name, which is
  # not what it was accepted with: another id.
  it "is not carried to another heading with the same name" do
    with_test_db do |db|
      a = ac_case(db, %(Find table named "Costs" in [[Plan]] as got))
      before = a.body
      a.notes.set_body_lines(a.plan.id, a.notes.blocks.of(a.plan.id).map { |b| {b.text == "## Costs" ? nil : b.stable_id.as(String?), b.text} })
      a.body.should_not eq before
      a.accepted?.should be_false
    end
  end

  # Predicted: carrying goes on from an accept, it never makes one. A row
  # this computer did not sign is no accept, before the rewrite or after.
  it "is not given to a row this computer did not sign, which stays unsigned" do
    with_test_db do |db|
      a = ac_case(db)
      was = db.db.query_one("SELECT recipe_hash FROM recipe_acceptance", as: Bytes)
      db.db.exec("UPDATE recipe_acceptance SET signature = NULL")
      a.retype!({"## Costs" => "## Spend"})
      a.accepted?.should be_false
      db.db.query_one("SELECT recipe_hash, signature FROM recipe_acceptance", as: {Bytes, Bytes?}).should eq({was, nil})
    end
  end

  # Predicted: the same on a computer that has no key, and the rewrite
  # makes none.
  it "is not given on a computer with no key, and makes no key" do
    with_test_db do |db|
      a = ac_case(db)
      was = db.db.query_one("SELECT recipe_hash, signature FROM recipe_acceptance", as: {Bytes, Bytes?})
      with_scratch_path("") do |dir|
        Dir.mkdir_p(dir)
        saved = Burl::AcceptSignature.keys
        Burl::AcceptSignature.keys = Burl::AcceptSignature::FileKeys.new(File.join(dir, "serve_host_key_ed25519"))
        begin
          a.retype!({"## Costs" => "## Spend"})
          Dir.children(dir).should be_empty
        ensure
          Burl::AcceptSignature.keys = saved
        end
      end
      a.accepted?.should be_false
      db.db.query_one("SELECT recipe_hash, signature FROM recipe_acceptance", as: {Bytes, Bytes?}).should eq(was)
    end
  end

  # Predicted: the carried row is this computer's signature over the new
  # text, the reach and the time it had, so it is one more signed accept.
  it "is signed again for the text burl wrote, under the time it had" do
    with_test_db do |db|
      a = ac_case(db)
      was = db.db.query_one("SELECT recipe_hash, accepted_at, signature FROM recipe_acceptance", as: {Bytes, String, Bytes?})
      a.retype!({"## Costs" => "## Spend"})
      now = db.db.query_one("SELECT recipe_hash, accepted_at, signature FROM recipe_acceptance", as: {Bytes, String, Bytes?})
      now[0].should_not eq(was[0])
      now[1].should eq(was[1])
      now[2].should_not eq(was[2])
      a.accepted?.should be_true
      db.db.exec("UPDATE recipe_acceptance SET signature = ?", was[2])
      a.accepted?.should be_false
    end
  end
end

describe Burl::Recipe::Carry do
  id, other, heading = "a" * 32, "b" * 32, "c" * 32
  step = ->(place : String) { "Recipe: R\n  Find #{place} in [[Plan]] as got\n  Archive [[Old]]" }
  was = step.call(%("h2[Costs] > table::#{id}::#{heading}"))

  # Predicted: true for a name and for an id more; false when anything outside
  # the quote is another byte, a thing found is gone or another, the ids are
  # taken out, or a quote ends elsewhere.
  it "allows only what burl's own rewrite changes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      {"Plan", "Old", "New"}.each { |title| notes.create(nil, title) }
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      carried = ->(after : String) { Burl::Recipe::Carry.same?(was, after, "recipe", vocabulary, nil) }
      carried.call(step.call(%("h2[Spend] > table::#{id}::#{heading}"))).should be_true
      carried.call(step.call(%("h2[Costs] > table::#{id}::#{other}::#{heading}"))).should be_true
      bare = step.call(%("h2[Costs] > table"))
      Burl::Recipe::Carry.same?(bare, was, "recipe", vocabulary, nil).should be_true
      Burl::Recipe::Carry.same?(bare, was.sub("Costs", "Spend"), "recipe", vocabulary, nil).should be_false
      [step.call(%("h2[Spend] > table::#{other}::#{heading}")), bare, was.sub("[[Old]]", "[[New]]"), was + " ",
       was.sub("  Archive", "   Archive"), was.sub(%(" in [[Plan]] as got), %( in [[Plan]] as got")),
       was.sub("Find ", "Find  ")].each { |after| carried.call(after).should be_false }
    end
  end
end

private AC_VERB  = "Verb: File costs\n  Doc: Finds the costs.\n  Find \"h2[Costs] > table\" in [[Plan]] as got"
private AC_OUTER = "Verb: Tidy up\n  Doc: Calls the other.\n  File costs"

# A note of the recipe kind with its places' ids written, as the editor saves it.
private def ac_note(notes : Burl::Notes, title : String, body : String) : Burl::Note
  notes.create(nil, title, Burl::Recipe::PlaceRefs.bind(notes, body) || body, format: "recipe")
end

private def ac_rename!(notes : Burl::Notes, plan : Burl::Note, from : String, to : String) : Nil
  notes.set_body_lines(plan.id, notes.blocks.of(plan.id).map { |b| {b.stable_id.as(String?), b.text == from ? to : b.text} })
end

# A step in a verb note (note 2892, *When the step is in a verb note*;
# burl-coordinator and security-coordinator, 2026-12-22).
describe "an accept carried over burl's own rewrite of a verb it calls" do
  # Predicted: two calls deep the accept stays; the recipe that was edited
  # since stays not accepted, and the verb is written again all the same.
  it "stays for each recipe that was accepted, however deep the call" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan", AC_PLAN, format: "markdown")
      verb = ac_note(notes, "File costs", AC_VERB)
      ac_note(notes, "Tidy up", AC_OUTER)
      good, edited = {"A", "B"}.map { |name| ac_note(notes, name, "Recipe: #{name}\n  Tidy up") }
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      [good, edited].each { |recipe| acceptance.accept!(recipe.id).should be_true }
      notes.set_body(edited.id, "Recipe: B\n  Tidy up\n  Tidy up")
      ac_rename!(notes, plan, "## Costs", "## Spend")
      notes.find(verb.id).not_nil!.body.should contain "h2[Spend] > table::"
      acceptance.accepted?(good.id).should be_true
      acceptance.accepted?(edited.id).should be_false
    end
  end

  # Predicted: one save reaches the recipe and two verbs. All follow, and it
  # stays accepted. When one verb's step can follow no words, it is not,
  # whichever of the two verbs was made first.
  it "is judged by what stood before any of the rewrites, and by all of them" do
    {true, false}.each do |follows|
      [["File costs", "File log"], ["File log", "File costs"]].each do |order|
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          plan = notes.create(nil, "Plan", AC_PLAN, format: "markdown")
          log = %(Verb: File log\n  Doc: Finds the log.\n  Find "h2[Log]" in [[Plan]] as got)
          order.each { |title| ac_note(notes, title, title == "File log" ? log : AC_VERB) }
          recipe = ac_note(notes, "R", %(Recipe: R\n  Find "h2[Costs]" in [[Plan]] as got\n  File costs\n  File log))
          acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
          acceptance.accept!(recipe.id).should be_true
          notes.set_body_lines(plan.id, notes.blocks.of(plan.id).map do |b|
            {b.stable_id.as(String?), {"## Costs" => "## Spend", "## Log" => follows ? "## Diary" : "## All *"}[b.text]? || b.text}
          end)
          notes.find(recipe.id).not_nil!.body.should contain "h2[Spend]::"
          acceptance.accepted?(recipe.id).should eq follows
        end
      end
    end
  end

  # Predicted: text that is not burl's rewrite is never carried: a verb that
  # comes in already written again, and one that calls a verb more or fewer.
  it "is not given when the verb changes in any other way" do
    [->(body : String) { body.sub("Costs", "Spend") }, ->(body : String) { body + "\n  Other" }, ->(body : String) { body.lines[0, 2].join('\n') + "\n  Find task in [[Plan]] as got" }].each do |edit|
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Plan", AC_PLAN, format: "markdown")
        ac_note(notes, "Other", "Verb: Other\n  Doc: Finds.\n  Find task in [[Plan]] as got")
        ac_note(notes, "File costs", AC_VERB)
        outer = ac_note(notes, "Tidy up", AC_OUTER)
        recipe = ac_note(notes, "R", "Recipe: R\n  Tidy up")
        acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
        acceptance.accept!(recipe.id).should be_true
        verb = notes.all.find!(&.title.== "File costs")
        notes.set_body(verb.id, edit.call(verb.body))
        acceptance.accepted?(recipe.id).should be_false
        acceptance.accept!(recipe.id)
        notes.atomically do
          Burl::Recipe::Acceptance.new(notes.session, notes).carrying([outer.id]) { notes.set_body(outer.id, AC_OUTER + "\n  Other") }
        end
        acceptance.accepted?(recipe.id).should be_false
      end
    end
  end

  # Predicted: what the caller hands in is a different note each time, so
  # there is nothing to remember and nothing burl would write.
  it "has nothing to carry for a step whose note the caller gives" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Plan", AC_PLAN, format: "markdown")
      body = "Verb: Look in {n: note}\n  Doc: Finds.\n  n: The note.\n  Find \"h2[Costs]\" in n as got"
      Burl::Recipe::PlaceRefs.bind(notes, body).should be_nil
    end
  end

  # Predicted: the line names burl on this computer, unsigned, and never the
  # one who wrote it; a line burl did not touch keeps its writer.
  it "records the rewrite as burl's own" do
    with_test_db do |db|
      other = Burl::Attribution::Writer.new("far", "ui", "far")
      notes = Burl::Notes.new(db.db, writer: other)
      plan = notes.create(nil, "Plan", AC_PLAN, format: "markdown")
      verb = ac_note(notes, "File costs", AC_VERB)
      ac_rename!(notes, plan, "## Costs", "## Spend")
      authors = notes.blocks.of(verb.id).map { |b| Burl::Attribution.line_author(db.db, b.stable_id, b.text, b.rich_spans).not_nil! }
      authors.map(&.name).should eq ["far", "far", "burl on #{Burl::Attribution.host}"]
      authors[2].signed.should be_false
      authors[2].mine.should be_false
      notes.writer.should eq other
    end
  end
end
