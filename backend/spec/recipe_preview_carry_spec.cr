require "./spec_helper"

# CARRY1 (note 3209): a preview shows each step after the lines the steps
# before it changed. Every `pc_` helper is this file's own.
private PC_DAY = Time.utc(2026, 12, 30)

private def pc_notes(db) : Burl::Notes
  notes = Burl::Notes.new(db.db)
  notes.create(nil, "Inbox", "(B) alpha +home\n(B) beta +home", format: "todotxt")
  notes.create(nil, "Sheet", "## T\n\n| Task | Date |\n| --- | --- |", format: "markdown")
  notes
end

private def pc_run(notes : Burl::Notes, steps : String) : {Burl::Recipe::Run, Burl::Note}
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  {Burl::Recipe::Run.new(notes, plan, vocabulary, PC_DAY), recipe}
end

private def pc_preview(steps : String) : Array(Burl::Recipe::Run::Foresight)
  with_test_db do |db|
    return pc_run(pc_notes(db), steps)[0].preview
  end
  raise "no preview"
end

private PC_FIND = "  Find task like \"*beta*\" in [[Inbox]] as it\n"

describe "a preview after the steps before it (note 3209)" do
  it "says a second delete would fail" do
    sights = pc_preview("#{PC_FIND}  Delete it\n  Delete it")
    sights[1].reason.should be_nil
    sights[2].reason.to_s.should start_with("would fail: ")
  end

  it "says a second add of the same tasks' rows finds each there" do
    sights = pc_preview("#{PC_FIND}  Add rows to [[Sheet]] from it\n  Add rows to [[Sheet]] from it")
    sights[1].changes.size.should eq 1
    sights[2].changes.should be_empty
  end

  it "shows the first set's value as the second's old one" do
    sights = pc_preview("#{PC_FIND}  Set priority of it to \"C\"\n  Set priority of it to \"D\"")
    sights[2].changes.flat_map { |c| c.differing[1] }.join.should contain("(C)")
  end

  it "leaves nothing written, and matches what the run then writes" do
    with_test_db do |db|
      notes = pc_notes(db)
      run, _ = pc_run(notes, "#{PC_FIND}  Set priority of it to \"C\"\n  Add rows to [[Sheet]] from it")
      watch = Burl::Database.open_reader(db.path, read_only: true)
      begin
        seen = watch.db.scalar("PRAGMA data_version")
        sights = run.preview
        watch.db.scalar("PRAGMA data_version").should eq seen
        run.run!
        run.records.flat_map(&.leaves).flat_map(&.changes).flat_map { |c| c.differing[0] }
          .should eq sights.flat_map(&.changes).flat_map { |c| c.differing[0] }
      ensure
        watch.close
      end
    end
  end

  # The pages a preview works in have no way to the file.
  it "cannot land" do
    with_test_db do |db|
      notes = pc_notes(db)
      expect_raises(Exception, "cannot land") do
        notes.previewing { notes.pages.not_nil!.land }
      end
      expect_raises(Exception, "cannot land") do
        notes.previewing { notes.pages.not_nil!.held }
      end
      notes.pages.should be_nil
    end
  end
end
