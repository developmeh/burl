require "./spec_helper"

# Clear all in a run (plan 2623 slice 5b; burl-coordinator, 2026-12-22): its
# undo runs inside the one write that takes a whole run back, and a list
# call's steps run inside one too, so it has to write in the write it is
# called in. And what a person is told when a step cannot be undone. Each
# example's comment says what was predicted before it first ran.

private RCU_DAY = Time.utc(2026, 12, 22)

# A list verb that clears, then makes a note under each.
private RCU_EACH = "Verb: Tidy each of {p: note}\n  Doc: Clears, and makes a page.\n  p: the project\n" \
                   "  Clear all \"changes\"\n  Make markdown note \"Page\" under p\n\n" \
                   "Verb: Tidy each of {ps: notes}\n  Doc: Tidies the first, then the rest.\n  ps: the ones left\n" \
                   "  Decompose ps as p and others\n  Tidy each of p\n  Tidy each of others\n\n" \
                   "Verb: Tidy each of {ps: no notes}\n  Doc: None is left.\n  ps: the empty list"
private RCU_LIST = "Recipe: r\n  Notes of [[Projects]] as got\n  Tidy each of got"

private def rcu_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  Burl::Recipe::Run.new(notes, plan, vocabulary, RCU_DAY)
end

# A notebook with one note changed since it was looked at, one never looked
# at, and one new remark. Yields what a person sees as new, as a question.
private def rcu_fixture(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    old = notes.create(nil, "Old", body: "a")
    projects = notes.create(nil, "Projects")
    {"Alpha", "Beta"}.each { |title| notes.create(projects.id, title) }
    notes.create(nil, "Verbs", RCU_EACH, format: "recipe")
    seen = Burl::Seen.new(db.db, notes)
    seen.enable!
    line = notes.blocks.of(old.id).first.stable_id
    notes.set_body_lines(old.id, [{line.as(String?), "a"}, {nil.as(String?), "b"}])
    made = notes.create(nil, "Made", body: "new")
    notes.annotate(old.id, line, "a remark", "burl-mcp on lenovo")
    news = Burl::RemarkNews.new(db.db)
    fresh = -> { {seen.unseen_ids.sort, news.count, seen.raw_mark(old.stable_id), seen.raw_mark(made.stable_id)} }
    # The fixture fired.
    fresh.call[0].should eq([old.id, made.id].sort)
    fresh.call[1].should eq(1)
    yield notes, seen, news, fresh, old
  end
end

private def rcu_reasons(run : Burl::Recipe::Run) : Array(String)
  run.records.compact_map(&.reason)
end

describe "undoing a run with a Clear all" do
  # Predicted: every step is taken back, the clear with the renames on
  # either side of it, and each mark is as it was, none included.
  it "takes the clear back with the steps around it" do
    rcu_fixture do |notes, seen, news, fresh, old|
      before = fresh.call
      run = rcu_run(notes, %(Recipe: r\n  Rename [[Old]] to "One" as one\n  Clear all "both"\n  Rename one to "Two"))
      run.run!
      rcu_reasons(run).should be_empty
      seen.unseen_ids.should be_empty
      news.count.should eq(0)
      run.undo!
      notes.find(old.id).not_nil!.title.should eq("Old")
      fresh.call.should eq(before)
      run.wrote?.should be_false
    end
  end

  # Predicted: refused for another step, nothing is undone, the clear
  # included, though its turn came first.
  it "keeps the clear when another step's undo refuses" do
    rcu_fixture do |notes, seen, news, _fresh, old|
      box = notes.create(nil, "Box")
      kept = notes.create(box.id, "Kept")
      run = rcu_run(notes, %(Recipe: r\n  Archive [[Kept]]\n  Clear all "both"))
      run.run!
      rcu_reasons(run).should be_empty
      notes.delete(box.id)
      expect_raises(Burl::Verbs::Refused) { run.undo! }
      notes.find(kept.id).not_nil!.archived?.should be_true
      seen.unseen_ids.should_not contain(old.id)
      news.count.should eq(0)
    end
  end
end

describe "Clear all in a verb that goes through a list" do
  # Predicted: it clears in the list's one write, and one undo gives back
  # both the pages and the marks.
  it "clears, and is undone with the list" do
    rcu_fixture do |notes, seen, _news, fresh, old|
      before = fresh.call
      run = rcu_run(notes, RCU_LIST)
      run.run!
      rcu_reasons(run).should be_empty
      notes.all.count(&.title.== "Page").should eq(2)
      seen.unseen_ids.should_not contain(old.id)
      run.undo!
      notes.all.count(&.title.== "Page").should eq(0)
      fresh.call.should eq(before)
    end
  end

  # Predicted: the second item cannot make its page, so the list writes
  # nothing, and what it had cleared is new again.
  it "gives back what it cleared when a later item fails" do
    rcu_fixture do |notes, _seen, _news, fresh, _old|
      beta = notes.all.find! { |note| note.title == "Beta" }
      notes.create(beta.id, "Page", format: "todotxt")
      before = fresh.call
      run = rcu_run(notes, RCU_LIST)
      run.run!
      run.status.failed?.should be_true
      rcu_reasons(run).join.should contain("Page is already under Beta")
      notes.all.count(&.title.== "Page").should eq(1)
      fresh.call.should eq(before)
    end
  end
end

describe "the sentence when a step cannot be undone" do
  # Predicted: the recipe's own line and the verb it calls, the note by its
  # title, and no number a person does not see.
  it "names the line, its verb and the note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box")
      notes.create(box.id, "Kept")
      run = rcu_run(notes, "Recipe: r\n  Archive [[Kept]]")
      run.run!
      notes.delete(box.id)
      error = expect_raises(Burl::Verbs::Refused) { run.undo! }
      error.message.should eq("Line 2 (Archive) could not be undone, so nothing was: " \
                              "\"Kept\" cannot go back under the note it was in, which is gone")
    end
  end

  # Predicted: a step in a verb note is told as the recipe's line that
  # calls it, not as line 4 of a note that is not open.
  it "names the recipe's line for a step in a verb note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box")
      notes.create(box.id, "Kept")
      notes.create(nil, "Verbs", "Verb: Put away {n: note}\n  Doc: Archives it.\n  n: the note\n  Archive n", format: "recipe")
      run = rcu_run(notes, "Recipe: r\n  Put away [[Kept]]")
      run.run!
      notes.set_archived(box.id, true)
      error = expect_raises(Burl::Verbs::Refused) { run.undo! }
      error.message.should eq("Line 2 (Put away) could not be undone, so nothing was: " \
                              "\"Kept\" cannot go back under \"Box\", which is archived now")
    end
  end

  # Predicted: a note edited since is named by its title alone.
  it "names a note changed since by its title" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      run = rcu_run(notes, %(Recipe: r\n  Rename [[Inbox]] to "A"))
      run.run!
      notes.rename(inbox.id, "Mine now")
      error = expect_raises(Burl::Verbs::Refused) { run.undo! }
      error.message.should eq("\"Mine now\" changed since the run wrote it, so undoing it would overwrite that change; " \
                              "nothing was undone")
    end
  end
end
