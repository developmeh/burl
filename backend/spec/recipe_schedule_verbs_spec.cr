require "./spec_helper"

# Every writing verb, run by a schedule as by hand (plan 2623 slice 5b, R7;
# burl-coordinator, 2026-12-21). A scheduled step writes inside the window
# that counts it, and a step by hand does not, so a verb that cannot run in
# another write fails only on a schedule, as Clear all did. The verbs come
# from the registry: one added later is run here without being named, and
# one these values cannot make write fails its by-hand half, which says
# to give it a value below.
#
# A scheduled half that ends in `WriteRefused` after about a minute is not
# the lock: the verb opened its own write inside the counting one, and has
# to say so (`VerbForward#own_window?`).
#
# Not compared: a note's history rows, which notes read as new (only how
# many), and the id in a link, which each new notebook makes its own. A list
# verb a recipe reaches through burl's own verb text is run by that text,
# not by its own `run`.

private RSV_NOW = Time.utc(2099, 1, 5, 7, 1)
private RSV_DAY = Time.utc(2099, 1, 5)

# What fills a verb's slots: a text, a date or an attachment, and a note, by
# the verb's name and its parameter's, by the verb's family and that, or by
# the parameter's name alone.
private RSV_TEXTS = {"list" => "changes", "project" => "home", "name" => "b.txt", "file" => "a.txt",
                     "task.set_due.v" => "2099-02-01", "task.set_priority.v" => "B", "task.set_status.v" => "done",
                     "table.set_cell.c" => "Date", "table.clear_cell.c" => "Date"}
private RSV_NOTES = {"from" => "Inbox", "to" => "Today", "note" => "Files", "template" => "Form",
                     "tasks.n" => "Today", "rows.n" => "Filed", "text.replace_rows.n" => "Filed", "note.move.x" => "Files"}

# A place every verb that takes one can change: it is there, and holds text.
# Tasks go to a heading of a note of their own kind, or before a task.
private RSV_PLACE  = %(heading named "Log" in [[Plan]])
private RSV_PLACES = {"tasks.move_in" => %(heading named "Done" in [[Board]]), "tasks.move_in_one" => %(heading named "Done" in [[Board]]),
                      "tasks.move_before" => %(task like "water*" in [[Today]]), "tasks.move_before_one" => %(task like "water*" in [[Today]])}

# The note a verb's tasks come from, when it is not Inbox.
private RSV_TASKS = {"tasks.move_in" => "Board", "tasks.move_in_one" => "Board"}

private def rsv_value(values : Hash(String, String), spec : Burl::Verbs::Spec, param : Burl::Verbs::Param) : String?
  values["#{spec.name}.#{param.name}"]? || values["#{spec.name.partition('.')[0]}.#{param.name}"]? || values[param.name]?
end

# A recipe of one step that is `spec`'s pattern with its slots filled, after
# the reads that give a slot its tasks or its rows. A text the pattern has
# under the step is written there, as a block.
private def rsv_recipe(spec : Burl::Verbs::Spec) : String
  reads = [] of String
  tasks = "Tasks of [[#{RSV_TASKS[spec.name]? || "Inbox"}]] as got"
  step = spec.params.reduce(spec.pattern) do |text, param|
    shape = spec.shapes[param.name]?
    next text.sub(/ \{#{param.name}: [^}]+\}\z/, %(:\n    """\n    Made here\n    """)) if shape && (shape.under? || shape.under_literal?)
    value = case param.kind
            when .text?, .attachment?, .date?
              shape.try(&.place?) ? (RSV_PLACES[spec.name]? || RSV_PLACE) : (rsv_value(RSV_TEXTS, spec, param) || "Made here").inspect
            when .note?
              "[[#{rsv_value(RSV_NOTES, spec, param) || "Lists"}]]"
            when .tasks?
              reads << tasks
              "got"
            when .task?
              reads << tasks << "Decompose got as first and others"
              "first"
            when .headings?
              reads << "Find heading in [[Board]] as got"
              "got"
            when .lines?
              reads << %(Find line like "swept*" in [[Plan]] as got)
              "got"
            when .codes?
              reads << "Find code in [[Board]] as got"
              "got"
            when .rows?
              reads << "Rows of [[More]] as got"
              "got"
            when .row?
              reads << "Rows of [[More]] as got" << "Decompose got as first and others"
              "first"
            else raise "no value here for a #{param.kind} slot, which #{spec.name} takes"
            end
    text.sub(/\{#{param.name}: [^}]+\}/, value)
  end
  "Recipe: Sweep\n  Schedule: every day at 07:00\n" + (reads + [step]).map { |line| "  #{line}" }.join('\n')
end

# A new notebook holding what the steps name, and the accepted recipe.
private def rsv_notebook(body : String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    Burl::Seen.new(db.db, notes).enable!
    {"Lists" => "a line", "Form" => "Hello", "Files" => "a line"}.each { |title, text| notes.create(nil, title, text) }
    notes.create(nil, "Plan", "Top\n\n## Log\n\nswept")
    notes.create(nil, "Inbox", "(A) pay the bill +home due:2099-01-09\ncall the bank +home", format: "todotxt")
    notes.create(nil, "Today", "water the plants", format: "todotxt")
    notes.create(nil, "Board", "- [ ] wash the car\n- [ ] mow the lawn\n\n## Done\n\n```sh\nls\n```")
    notes.create(nil, "Filed", "## Made here\n\n| Task | Date |\n| --- | --- |\n| old | 2099-01-01 |")
    notes.create(nil, "More", "| Task | Date |\n| --- | --- |\n| new | 2099-01-02 |")
    notes.attachments.add_sqlar(notes.all.find!(&.title.== "Files").id, "a.txt", "text".to_slice)
    recipe = notes.create(nil, "Sweep", body, format: "recipe")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
    acceptance.accept!(recipe.id)
    yield db, notes, recipe, acceptance
  end
end

# What a run can change: each note but the recipe, where it is put away, the
# note it is under, its files, its remarks, and how many notes read as changed
# since the person looked.
private def rsv_state(db : Burl::Database, notes : Burl::Notes) : {Array({String, String, {Bool, Bool}, String, Array(String), {String?, Array(String)}}), Int32}
  all = notes.all.reject(&.title.== "Sweep").map do |note|
    found = notes.find(note.id).not_nil!
    body = found.body.gsub(/::[0-9a-f]{32}\]\]/, "]]")
    under = found.parent_id.try { |id| notes.find(id) }.try(&.title)
    {found.title, found.format, {found.archived?, found.deleted?}, body, notes.attachments.list(note.id).map(&.filename),
     {under, notes.annotations(note.id).map(&.text)}}
  end
  {all.sort_by! { |row| {row[0], row[3]} }, Burl::Seen.new(db.db, notes).unseen_ids.size}
end

# The recipe's run by hand, not started.
private def rsv_run(notes : Burl::Notes, body : String, recipe : Burl::Note, spec : Burl::Verbs::Spec) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id)
  fail "#{spec.name} did not plan: #{steps}\n#{body}" if steps.is_a?(String)
  Burl::Recipe::Run.new(notes, steps, vocabulary, RSV_DAY)
end

describe "a writing verb on a schedule" do
  Burl::Verbs::REGISTRY.map(&.verb_spec).select(&.writes).each do |spec|
    it "does what it does by hand: #{spec.name}" do
      body = rsv_recipe(spec)
      by_hand = nil
      written = 0
      rsv_notebook(body) do |db, notes, recipe, _acceptance|
        before = rsv_state(db, notes)
        run = rsv_run(notes, body, recipe, spec)
        run.run!
        run.records.compact_map(&.reason).should be_empty
        # The control: it had something to do, and did it.
        written = run.steps_written
        written.should eq(1)
        by_hand = rsv_state(db, notes)
        by_hand.should_not eq(before)
      end
      rsv_notebook(body) do |db, notes, recipe, acceptance|
        log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
        done = Burl::Recipe::TodoSchedule.run_all!(notes, acceptance, log, RSV_NOW, "device-a", nil)
        done.map { |d| {d.outcome, d.written, d.reason} }.should eq([{"ran", written, nil}])
        rsv_state(db, notes).should eq(by_hand)
        log.list(recipe.stable_id).map { |row| {row.outcome, JSON.parse(row.detail)["written"].as_i} }.should eq([{"ran", written}])
      end
    end
  end
end

# A step whose write went in the window's queue would land later, with the
# run not knowing it wrote, and pressing again would do it twice (plan 2623
# slice 5b, R1). A verb that writes in one `Notes#atomically`, or one
# `WriteTransaction`, cannot: the lock refuses it. One added later that
# forgets to is found here, with no name to add (burl-coordinator,
# 2026-12-22).
describe "a writing verb by hand while another program holds the lock" do
  Burl::Verbs::REGISTRY.map(&.verb_spec).select(&.writes).each do |spec|
    # Predicted: each is refused, with nothing written and nothing queued,
    # and does its work when it is run again. Before Make note wrote as one,
    # each of its verbs was queued, and no other verb.
    it "is refused and not queued: #{spec.name}" do
      body = rsv_recipe(spec)
      rsv_notebook(body) do |db, notes, recipe, _acceptance|
        notes.show_waiting!
        queue = Burl::WriteQueue.attach(db.db, db.path)
        file = Burl::WriteQueue.path_for(db.path)
        begin
          before = rsv_state(db, notes)
          run = rsv_run(notes, body, recipe, spec)
          refused = holding_the_write_lock(db.path) do
            Burl::WriteTransaction.with_busy_timeout(0) { expect_raises(SQLite3::Exception) { run.run! } }
          end
          refused.should be_a(Burl::WriteRefused)
          queue.waiting?.should be_false
          Burl::WriteQueue.read(file).lines.should be_empty if File.exists?(file)
          rsv_state(db, notes).should eq(before)

          run.run!
          run.records.compact_map(&.reason).should be_empty
          run.steps_written.should eq(1)
          rsv_state(db, notes).should_not eq(before)
        ensure
          Burl::WriteQueue.detach(db.db)
          File.delete?(file)
        end
      end
    end
  end
end

# A verb may not write a note that is archived or in Deleted. Whatever says
# so, a run by hand and its preview take it as the step's own refusal and
# say why; nothing raises out of the run (note 3196).
private def rsv_put_away(notes : Burl::Notes, how : String) : Nil
  notes.all.reject(&.title.== "Sweep").each do |note|
    next if notes.find(note.id).not_nil!.read_only?
    how == "archived" ? notes.set_archived(note.id, true) : Burl::Deleted.trash!(notes, note.id)
  end
end

describe "a writing verb on a note that is put away" do
  Burl::Verbs::REGISTRY.map(&.verb_spec).select(&.writes).each do |spec|
    {"archived", "deleted"}.each do |how|
      it "writes or fails its step, and never raises: #{spec.name}, #{how}" do
        body = rsv_recipe(spec)
        rsv_notebook(body) do |db, notes, recipe, _acceptance|
          run = rsv_run(notes, body, recipe, spec)
          rsv_put_away(notes, how)
          before = rsv_state(db, notes)
          run.preview
          rsv_state(db, notes).should eq(before)
          run = rsv_run(notes, body, recipe, spec)
          run.run!
          failed = run.records.select(&.outcome.failed?)
          next if failed.empty?
          failed.compact_map(&.reason).should_not be_empty
          rsv_state(db, notes).should eq(before)
        end
      end
    end
  end
end
