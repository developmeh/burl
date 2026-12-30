require "./spec_helper"
require "../src/burl/mcp"

# Recipes made from six templates (plan note 3173, slice 3, first stage).
# The holes are a kind of list and a step; `rules/templates/fits.tsv` says by
# hand which steps take what. Each recipe made is linted, and one that fits
# is previewed, run, taken back and run twice.
private module Templates
  DAY = Time.utc(2026, 12, 29)

  # `pre` is the lines before the step; `way` how its value is given.
  record Cell, kind : String, step : String, direct : Bool, each : Bool,
    pre : Array(String) = [] of String, way : String = ""

  CELLS = File.read_lines(File.join(__DIR__, "rules", "templates", "fits.tsv"))
    .reject { |l| l.blank? || l.starts_with?('#') }
    .map { |l| k, s, d, e = l.split(';'); Cell.new(k, s, d == "fits", e == "fits") }

  WAYS = {"empty", "a name", "braces"}

  # Each cell of `values.tsv` with its value given each way, as the cell of
  # `fits.tsv` for the plain one says it fits.
  def self.valued : Array(Cell)
    File.read_lines(File.join(__DIR__, "rules", "templates", "values.tsv"))
      .reject { |l| l.blank? || l.starts_with?('#') }.flat_map do |line|
      fields = line.split(';')
      kind, step, plain, empty = fields[0, 4]
      names_marked = fields[4]? == "text"
      # The title of `Make note` takes a column in `fits.tsv`.
      like = CELLS.find! { |c| c.kind == kind && c.step.sub(" {A}", "") == step.sub("{}", plain.inspect) }
      declare = ["Declare #{plain.inspect} and \"x\" as given", "Destructure given as val and other"]
      WAYS.to_a.map do |way|
        written, pre = case way
                       when "empty"  then { %(""), [] of String }
                       when "a name" then {"val", declare}
                       else               { %("{val}"), declare }
                       end
        held = !(way == "empty" && empty == "marked") && !(way != "empty" && names_marked)
        Cell.new(kind, step.sub("{}", written), like.direct && held, like.each && held, pre, way)
      end
    end
  end

  ITEM = {"tasks" => "task", "rows" => "row", "notes" => "note", "attachments" => "attachment",
          "lines" => "line", "headings" => "heading", "codes" => "code"}
  FIELD = {"tasks" => "words", "rows" => "A", "notes" => "title", "attachments" => "name",
           "lines" => "text", "headings" => "words", "codes" => "text"}
  COUNTS = {"one" => 1, "many" => 3, "none" => 0}

  # The words of each of the `count` items: what a find is told apart by.
  def self.words(count : String) : Array(String)
    (1..COUNTS[count]).map { |i| "#{count}item#{i}" }
  end

  # The step that binds `it`, a list of `count` items of `kind`.
  def self.source(kind : String, count : String) : String
    case kind
    when "tasks"    then "Find task like \"*#{count}item*\" in [[Inbox]] as it"
    when "lines"    then "Find line like \"*#{count}item*\" in [[Page]] as it"
    when "headings" then "Find heading like \"#{count}item*\" in [[Page]] as it"
    when "codes"    then "Find code like \"#{count}item*\" in [[Page]] as it"
    when "rows"     then "Find table named \"#{count} rows\" in [[Page]] as it"
    when "notes"    then "Notes of [[Box #{count}]] as it"
    else                 "Attachments of [[Box #{count}]] as it"
    end
  end

  def self.notebook(notes : Burl::Notes, db, kind : String, count : String, part_way : Bool, step : String) : Nil
    words = words(count)
    body = case kind
           when "lines"    then words.map { |w| "a line #{w}" }.join("\n\n")
           when "headings" then words.map { |w| "## #{w}\n\nunder #{w}" }.join("\n\n")
           when "codes"    then words.map { |w| "## #{w}\n\n```\n#{w}\n```" }.join("\n\n")
           when "rows"     then "## #{count} rows\n\n| A | B |\n|---|---|\n" + words.map { |w| "| #{w} | b |" }.join("\n")
           else                 ""
           end
    notes.create(nil, "Page", body, format: "markdown")
    boxed = step.includes?("heading named")
    tasks = words.map { |w| "(B) 2026-12-01 #{w} due:2026-12-10" }
    tasks = words.map { |w| "- [ ] (B) 2026-12-01 #{w} due:2026-12-10" } if boxed
    notes.create(nil, "Inbox", tasks.join("\n"), format: boxed ? "markdown" : "todotxt")
    notes.create(nil, "Out", "2026-12-01 anchor", format: "todotxt")
    notes.create(nil, "Board", "## H", format: "markdown")
    notes.create(nil, "Sheet", "## T\n\n| A | B |\n|---|---|", format: "markdown")
    notes.create(nil, "Folder", "", format: "markdown")
    notes.create(nil, "Tpl", "made", format: "markdown")
    notes.create(nil, "Target", "", format: "markdown")
    notes.create(nil, "Trace", "", format: "todotxt")
    # The part way recipe stops at the second item: the guard lacks it.
    notes.create(nil, "Guard", words.reject { |w| w.ends_with?("item2") }.join("\n\n"), format: "markdown") if part_way
    box = notes.create(nil, "Box #{count}", "", format: "markdown")
    case kind
    when "notes"
      table = step.starts_with?("Rows of")
      words.each do |w|
        body = table ? "| A |\n|---|\n| #{w} |" : "2026-12-01 task of #{w}"
        notes.create(box.id, w, body, format: table ? "markdown" : "todotxt")
      end
    when "attachments" then words.each { |w| Burl::Attachments.new(db).add(box.id, "#{w}.txt", w.to_slice, nil) }
    end
  end

  def self.clauses(kind : String, step : String) : String
    one = ITEM[kind]
    <<-TEXT
    Verb: Apply {x: #{one}}
      Doc: One.
      x: one
      #{step}

    Verb: Apply {x: #{kind}}
      Doc: The first, then the rest.
      x: the list
      Decompose x as head and tail
      Apply head
      Apply tail

    Verb: Apply {x: no #{kind}}
      Doc: Nothing left.
      x: none
    TEXT
  end

  record Made, template : String, cell : Cell, count : String do
    def name : String
      "#{template} | #{cell.kind} | #{count} | #{cell.step}#{cell.way.empty? ? "" : " (#{cell.way})"}"
    end

    def fits? : Bool
      template == "direct" ? cell.direct : cell.each
    end
  end

  def self.all : Array(Made)
    made = [] of Made
    valued.each do |cell|
      {"one", "many"}.each do |count|
        made << Made.new("direct", cell, count) if cell.direct || (cell.way == "empty" && !cell.each)
        made << Made.new("through", cell, count) if cell.each || (cell.way == "empty" && !cell.direct)
      end
    end
    CELLS.each do |cell|
      COUNTS.each_key do |count|
        made << Made.new("direct", cell, count)
        made << Made.new("through", cell, count)
      end
      next unless cell.each
      made << Made.new("verb calls verb", cell, "many")
      made << Made.new("filtered", cell, "many")
      made << Made.new("private over public", cell, "many")
      made << Made.new("part way", cell, "many")
    end
    made
  end

  # The notes of the made recipe's notebook, the recipe among them.
  def self.build(notes : Burl::Notes, db, made : Made) : Burl::Note
    kind, count = made.cell.kind, made.count
    part_way = made.template == "part way"
    notebook(notes, db, kind, count, part_way, made.cell.step)
    step = made.cell.step.gsub("[[BOX]]", "[[Box #{count}]]")
    in_verb = (made.cell.pre + [step.gsub(/\bit\b/, "x")]).join("\n  ")
    in_verb += "\n  Find line like \"*{x.#{FIELD[kind]}}*\" in [[Guard]] as seen and _" if part_way
    head = "Recipe: r\n  #{source(kind, count)}\n"
    body = case made.template
           when "direct"   then head + "  " + (made.cell.pre + [step]).join("\n  ")
           when "filtered" then head + "  First 2 of it as some\n  Apply some\n\n" + clauses(kind, in_verb)
           when "verb calls verb"
             notes.create(nil, "Apply note", clauses(kind, in_verb), format: "recipe")
             notes.create(nil, "Outer note", "Verb: Outer {x: #{kind}}\n  Doc: Calls another.\n  x: the list\n  Apply x", format: "recipe")
             head + "  Outer it"
           when "private over public"
             notes.create(nil, "Apply note", clauses(kind, "Add text \"public\" to [[Trace]]"), format: "recipe")
             head + "  Apply it\n\n" + clauses(kind, in_verb)
           else head + "  Apply it\n\n" + clauses(kind, in_verb)
           end
    notes.create(nil, "R", body, format: "recipe")
  end

  private def self.state(notes : Notes) : Array(String)
    notes.all.map do |n|
      files = notes.attachments.list(n.id).map(&.filename).sort!
      "#{n.title}|#{n.parent_id}|#{n.archived?}|#{n.body.gsub(/::[0-9a-f-]{32,36}\]\]/, "]]")}|#{files}"
    end.sort!
  end

  # What a set of changes does, without the ids a preview cannot know.
  private def self.said(changes : Array(BurlRecipe::Change)) : Array(String)
    changes.map do |c|
      came, went = c.differing
      "#{c.field} +#{came} -#{went}".gsub(/::[0-9a-f-]{32,36}\]\]/, "]]")
    end.sort!
  end

  alias Notes = Burl::Notes

  # What a run of a recipe nothing marks does: where it stops, or what it
  # writes.
  def self.what_runs(notes : Notes, note : Burl::Note, vocabulary) : String
    plan = Burl::Recipe::Run.plan(note.body, note.format, vocabulary, note.id)
    return "does not plan: #{plan}" if plan.is_a?(String)
    before = state(notes)
    run = Burl::Recipe::Run.new(notes, plan, vocabulary, DAY)
    run.run!
    failed = run.records.find(&.outcome.failed?)
    return "stops: #{failed.reason}" if failed
    "writes #{(state(notes) - before).map(&.gsub("\n", "/"))}"
  end

  # What is wrong with one made recipe; empty when nothing is.
  def self.check(made : Made) : Array(String)
    wrong = [] of String
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = build(notes, db.db, made)
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      marks = Burl::Recipe.marks(note.body, note.format, vocabulary, note.id).reject(&.info)
      vocabulary.verb_notes.each_key do |id|
        next if id < 0
        wrong << "verb note #{id} has problems" if vocabulary.verb_problems(id) > 0 && made.fits?
      end
      if marks.empty? != made.fits?
        wrong << (made.fits? ? "marked: #{marks.first.line}: #{marks.first.message}" : "not marked, and a run #{what_runs(notes, note, vocabulary)}")
        next
      end
      next unless made.fits?
      plan = Burl::Recipe::Run.plan(note.body, note.format, vocabulary, note.id)
      next wrong << "did not plan: #{plan}" if plan.is_a?(String)
      runner = -> { Burl::Recipe::Run.new(notes, plan, vocabulary, DAY) }
      before = state(notes)
      sights = runner.call.preview
      wrong << "the preview wrote" unless state(notes) == before
      run = runner.call
      run.run!
      failed = run.records.flat_map { |r| [r] + r.leaves }.find(&.outcome.failed?)
      if made.template == "part way"
        wrong << "did not stop part way" unless failed
        wrong << "wrote part of a list call" if failed && state(notes) != before
        next
      end
      # An empty list has no first item to split off.
      next if failed && made.count == "none" && made.cell.step.starts_with?("Decompose") && failed.reason.to_s.includes?("needs at least")
      if failed
        stops = sights.any? { |s| !s.reason.nil? || !s.failed_item.nil? }
        wrong << "stopped#{stops ? "" : " unforeseen"}: #{failed.reason}"
        next
      end
      if sights.all? { |s| s.reason.nil? && s.unpredicted.empty? }
        foreseen = said(sights.flat_map(&.changes))
        done = said(run.records.flat_map(&.leaves).flat_map(&.changes))
        wrong << "preview #{foreseen} but run #{done}" unless foreseen == done
      end
      if made.template == "private over public"
        wrong << "the public verb ran" unless notes.all.find! { |n| n.title == "Trace" }.body.blank?
      end
      begin
        run.undo!
        wrong << "undo left #{(state(notes) - before).first(3)}" unless state(notes) == before || (state(notes) - before).all? { |s| s.starts_with?("Archive|") || s.starts_with?("Deleted|") }
      rescue ex
        wrong << "undo refused: #{ex.message}"
        next
      end
      first = runner.call
      first.run!
      once = state(notes)
      second = runner.call
      second.run!
      # `First 2` takes the next ones on a second run.
      unless state(notes) == once || made.cell.step.starts_with?("Add text") || made.template == "filtered"
        wrong << "a second run changed #{(state(notes) - once).first(2)}"
      end
    rescue ex
      wrong << "raised #{ex.class}: #{ex.message}"
    end
    wrong
  end
end

describe "recipes made from templates" do
  it "lints, previews, runs and takes back each as the table says" do
    all = Templates.all
    found = [] of {String, String}
    spent = Hash(String, Time::Span).new(Time::Span.zero)
    counts = Hash(String, Int32).new(0)
    all.each do |made|
      took = Time.measure { Templates.check(made).each { |w| found << {made.name, w} } }
      spent[made.template] += took
      counts[made.template] += 1
    end
    counts.each { |t, n| puts "TPL count #{t}: #{n}, #{spent[t].total_seconds.round(1)} s" }
    puts "TPL total #{all.size} from #{Templates::CELLS.size} cells, #{spent.values.sum.total_seconds.round(1)} s, #{found.size} findings"
    found.each { |name, w| puts "TPL found #{name} :: #{w[0, 240]}" }
    known = File.read_lines(File.join(__DIR__, "rules", "templates", "differs.tsv"))
      .reject { |l| l.blank? || l.starts_with?('#') }.map(&.split(';').first)
    gone = known.reject { |k| found.any?(&.first.includes?(k)) }
    gone.should be_empty
    found.reject! { |name, _| known.any? { |k| name.includes?(k) } }
    found.should be_empty
  end
end
