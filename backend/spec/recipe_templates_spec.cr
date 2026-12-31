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

  # Lines and columns move with a change that means nothing; nothing else may.
  # A "pattern" is the step's own words, so it follows their case.
  private def self.placeless(json : JSON::Any) : JSON::Any
    if object = json.as_h?
      JSON::Any.new(object.reject("line", "start", "stop").to_h do |key, value|
        said = value.as_s? if key == "pattern"
        {key, said ? JSON::Any.new(said.downcase) : placeless(value)}
      end)
    elsif array = json.as_a?
      JSON::Any.new(array.map { |v| placeless(v) })
    else
      json
    end
  end

  # Both IRs of `body` in both forms; the resolved one without its places,
  # which is what a change that means nothing has to leave alone.
  private def self.resolved(notes : Notes, note : Burl::Note, body : String, vocabulary) : String
    mod = BurlRecipe::Parser.note(body)
    String.build { |io| BurlRecipe::IrWrite.parsed(io, mod, note.id, note.title) }
    String.build { |io| BurlRecipe::IrText.parsed(io, mod) }
    plan = Burl::Recipe::Run.plan(body, note.format, vocabulary, note.id)
    return "no plan: #{plan}" if plan.is_a?(String)
    nodes = Burl::Recipe::Run.new(notes, plan, vocabulary, DAY).compile
    refs = BurlRecipe::IrWrite::Refs.new(
      ->(id : Int64) { notes.find(id).try(&.title) },
      ->(ref : BurlMd::WikiLinks::Ref) { vocabulary.resolve.call(ref) })
    String.build { |io| BurlRecipe::IrText.resolved(io, nodes, [] of BurlRecipe::Run::Checked, refs) }
    json = String.build do |io|
      BurlRecipe::IrWrite.resolved(io, nodes, note.id, note.title, "2026-12-29", [] of BurlRecipe::Run::Checked, refs)
    end
    placeless(JSON.parse(json)).to_json
  end

  # Plan note 3173: every lint-clean recipe writes its IR, and a change that
  # means nothing gives the same while another name gives another.
  def self.ir_wrong(notes : Notes, note : Burl::Note, vocabulary) : Array(String)
    wrong = [] of String
    own, gap, verbs = note.body.partition("\n\n")
    head, *steps = own.split('\n')
    joined = ->(lines : Array(String)) { ([head] + lines).join('\n') + gap + verbs }
    was = resolved(notes, note, note.body, vocabulary)
    same = {
      "a blank line"    => joined.call([""] + steps),
      "a comment"       => joined.call(["  # said for a reader"] + steps),
      "a leading Then"  => joined.call(steps.map(&.sub(/\A  (?=[A-Z])/, "  Then "))),
      "a step's casing" => joined.call(steps.map(&.sub(/\A  ([A-Z])/) { |_, m| "  #{m[1].downcase}" })),
    }
    same.each do |change, body|
      is = resolved(notes, note, body, vocabulary)
      next if is == was
      at = (0...{is.size, was.size}.min).find { |i| is[i] != was[i] } || 0
      from = {at - 45, 0}.max
      wrong << "#{change} changed the IR: #{was[from, 75]} >>> #{is[from, 75]}"
    end
    other = note.body.gsub(/\bit\b/, "other")
    wrong << "another name left the IR as it was" if other != note.body && resolved(notes, note, other, vocabulary) == was
    wrong
  end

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
      unless made.fits?
        ran = Burl::Recipe::Run.plan(note.body, note.format, vocabulary, note.id)
        wrong << "a marked recipe planned" unless ran.is_a?(String)
        next
      end
      plan = Burl::Recipe::Run.plan(note.body, note.format, vocabulary, note.id)
      next wrong << "did not plan: #{plan}" if plan.is_a?(String)
      wrong.concat(ir_wrong(notes, note, vocabulary)) unless made.template == "part way"
      runner = -> { Burl::Recipe::Run.new(notes, plan, vocabulary, DAY) }
      # A preview carries each step's lines to the steps after it, and writes
      # none: with a step that changes a line put first, another connection
      # sees no commit (note 3209).
      watch = Burl::Database.open_reader(db.path, read_only: true)
      begin
        seen = watch.db.scalar("PRAGMA data_version")
        led = note.body.sub("Recipe: r\n", "Recipe: r\n  Add text \"carried\" to [[Trace]]\n")
        leading = Burl::Recipe::Run.plan(led, note.format, vocabulary, note.id)
        next wrong << "did not plan with a step before it: #{leading}" if leading.is_a?(String)
        Burl::Recipe::Run.new(notes, leading, vocabulary, DAY).preview
        wrong << "the preview wrote" unless watch.db.scalar("PRAGMA data_version") == seen
      ensure
        watch.close
      end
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

# Every verb the previews below ask for, to hold them to the registry.
class Burl::Recipe::Run::VerbsHost
  class_getter previewed = Set(String).new

  def preview(verb : String, args : JSON::Any) : BurlRecipe::Preview
    @@previewed << verb
    previous_def
  end
end

# The wordings no template draws, a step each, so that every verb a recipe
# can name is previewed. `rows.add`, `tasks.move` and `task.move` have no
# recipe wording (`recipe: false`).
private module Wordings
  NO_RECIPE = ["task.move", "tasks.move", "rows.add"]

  private PLACE = %(line like "Pay*" in [[Plan]])
  private HEAD  = %(heading named "Log" in [[Plan]])
  private FENCE = ":\n    ```\n    ls\n    ```"

  STEPS = [
    %(Add text "a" to [[Plan]] with literal),
    "Add text to [[Plan]]#{FENCE}",
    "Add text to [[Plan]] with literal#{FENCE}",
    %(Add text "a" to #{HEAD}),
    %(Add text "a" to #{HEAD} with literal),
    "Add text to #{HEAD}#{FENCE}",
    "Add text to #{HEAD} with literal#{FENCE}",
    %(Add text "a" before #{PLACE}),
    %(Add text "a" before #{PLACE} with literal),
    "Add text before #{PLACE}#{FENCE}",
    "Add text before #{PLACE} with literal#{FENCE}",
    %(Add text "a" after #{PLACE}),
    %(Add text "a" after #{PLACE} with literal),
    "Add text after #{PLACE}#{FENCE}",
    "Add text after #{PLACE} with literal#{FENCE}",
    "Delete text of #{HEAD}",
    %(Replace #{PLACE} with "new"),
    %(Replace #{PLACE} with literal "new"),
    %(Replace text of #{PLACE} with "new"),
    %(Replace text of #{PLACE} with literal "new"),
    %(Replace text of [[Plan]] with literal "new"),
    %(Add remark "x" to #{PLACE}),
    %(Add table "T" to [[Plan]] with columns "A"),
    %(Make markdown note "N1" under [[Box]]),
    %(Make todo.txt note "N2" under [[Box]]),
    %(Make plain note "N3" under [[Box]]),
    %(Make rich text note "N4" under [[Box]]),
    %(Make code note "N5" under [[Box]]),
    %(Make note "N6" under [[Box]] from template [[Tpl]]),
    %(Clear all "changes"),
  ]

  # Previews `step` after a step that changes a line. Gives what is wrong.
  def self.check(step : String) : String?
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Plan", "## Log\n\nPay the bill\n\nCall home", format: "markdown")
      notes.create(nil, "Trace", "", format: "todotxt")
      notes.create(nil, "Box", "", format: "markdown")
      notes.create(nil, "Tpl", "made", format: "markdown")
      body = "Recipe: r\n  Add text \"carried\" to [[Trace]]\n  #{step}"
      recipe = notes.create(nil, "r", body, format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id)
      return "did not plan: #{plan}" if plan.is_a?(String)
      watch = Burl::Database.open_reader(db.path, read_only: true)
      begin
        seen = watch.db.scalar("PRAGMA data_version")
        reason = Burl::Recipe::Run.new(notes, plan, vocabulary, Templates::DAY).preview.last.reason
        return "the preview wrote" unless watch.db.scalar("PRAGMA data_version") == seen
        return reason
      ensure
        watch.close
      end
    end
    nil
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
    # And every verb of the registry was previewed here, so none writes in a
    # preview.
    Wordings::STEPS.compact_map { |step| Wordings.check(step).try { |wrong| "#{step.lines.first} :: #{wrong}" } }.should be_empty
    (Burl::Verbs::REGISTRY.map(&.verb_spec.name) - Burl::Recipe::Run::VerbsHost.previewed.to_a).sort.should eq Wordings::NO_RECIPE.sort
  end
end

# Random recipes from the same parts (stage b): several lists and several
# steps on them, which no template holds. A seed makes the same recipe again.
# The check runs the fixed seeds; a night run takes new ones (see the
# `describe` below). Seeds that broke a promise are kept in
# `rules/templates/random.seeds`.
private module Templates
  record Step, source : Int32, cell : Cell, direct : Bool
  record Draw, sources : Array({String, String}), steps : Array(Step)

  # The cells a recipe may draw from: those that fit, but not the ones
  # `differs.tsv` already knows about.
  POOL = begin
    known = File.read_lines(File.join(__DIR__, "rules", "templates", "differs.tsv"))
      .reject { |l| l.blank? || l.starts_with?('#') }.map(&.split(';').first)
    (CELLS + valued).select { |c| c.direct || c.each }.reject do |c|
      said = c.way.empty? ? c.step : "#{c.step} (#{c.way})"
      c.step.starts_with?("Rename attachment") || known.any? { |k| said.includes?(k) }
    end
  end

  def self.draw(random : Random) : Draw
    kinds = ITEM.keys.shuffle(random).first(1 + random.rand(3))
    sources = kinds.map { |kind| {kind, {"many", "many", "one", "none"}.sample(random)} }
    steps = Array.new(1 + random.rand(4)) do
      at = random.rand(sources.size)
      cell = POOL.select { |c| c.kind == sources[at][0] }.sample(random)
      direct = cell.direct && (!cell.each || random.next_bool)
      Step.new(at, cell, direct)
    end
    Draw.new(sources, steps)
  end

  private def self.tag(kind : String, count : String) : Array(String)
    words(count).map { |w| "#{kind[0, 3]}#{w}" }
  end

  private def self.holder(kind : String, count : String) : String
    kind == "notes" ? "Box #{count}" : "Files #{count}"
  end

  def self.drawn(notes : Burl::Notes, db, draw : Draw) : Burl::Note
    page = [] of String
    inbox = [] of String
    draw.sources.sort_by { |(kind, _)| kind == "lines" ? 0 : 1 }.each do |(kind, count)|
      words = tag(kind, count)
      case kind
      when "lines"    then page.concat(words.map { |w| "a line #{w}" })
      when "headings" then page.concat(words.map { |w| "## #{w}\n\nunder #{w}" })
      when "codes"    then page.concat(words.map { |w| "## #{w}\n\n```\n#{w}\n```" })
      when "rows"     then page << "## #{kind[0, 3]}#{count} rows\n\n| A | B |\n|---|---|\n" + words.map { |w| "| #{w} | b |" }.join("\n")
      when "tasks"    then inbox = words.map { |w| "(B) 2026-12-01 #{w} due:2026-12-10" }
      else
        box = notes.create(nil, holder(kind, count), "", format: "markdown")
        words.each do |w|
          next notes.create(box.id, w, "2026-12-01 task of #{w}", format: "todotxt") if kind == "notes"
          Burl::Attachments.new(db).add(box.id, "#{w}.txt", w.to_slice, nil)
        end
      end
    end
    notes.create(nil, "Page", page.join("\n\n"), format: "markdown")
    notes.create(nil, "Inbox", inbox.join("\n"), format: "todotxt")
    notes.create(nil, "Out", "2026-12-01 anchor", format: "todotxt")
    notes.create(nil, "Board", "## H", format: "markdown")
    notes.create(nil, "Sheet", "## T\n\n| A | B |\n|---|---|", format: "markdown")
    notes.create(nil, "Folder", "", format: "markdown")
    notes.create(nil, "Tpl", "made", format: "markdown")
    notes.create(nil, "Target", "", format: "markdown")
    notes.create(nil, "R", text(draw), format: "recipe")
  end

  def self.text(draw : Draw) : String
    lines = ["Recipe: r"]
    draw.sources.each_with_index do |(kind, count), i|
      found = case kind
              when "tasks"    then "Find task like \"*tas#{count}item*\" in [[Inbox]]"
              when "lines"    then "Find line like \"*lin#{count}item*\" in [[Page]]"
              when "headings" then "Find heading like \"hea#{count}item*\" in [[Page]]"
              when "codes"    then "Find code like \"cod#{count}item*\" in [[Page]]"
              when "rows"     then "Find table named \"row#{count} rows\" in [[Page]]"
              when "notes"    then "Notes of [[#{holder(kind, count)}]]"
              else                 "Attachments of [[#{holder(kind, count)}]]"
              end
      lines << "  #{found} as it#{i}"
    end
    verbs = [] of String
    draw.steps.each_with_index do |step, n|
      kind, count = draw.sources[step.source]
      said = step.cell.step.gsub("[[BOX]]", "[[#{holder(kind, count)}]]")
      if step.direct
        (step.cell.pre + [said]).each do |line|
          line = line.gsub(/\bit\b/, "it#{step.source}")
          {"got", "left", "val", "given", "other"}.each { |name| line = line.gsub(/\b#{name}\b/, "#{name}#{n}") }
          lines << "  #{line}"
        end
      else
        verb = "Apply#{('a' + n)}"
        lines << "  #{verb} it#{step.source}"
        in_verb = (step.cell.pre + [said.gsub(/\bit\b/, "x")]).join("\n  ")
        verbs << clauses(kind, in_verb).gsub(/\bApply\b/, verb)
      end
    end
    ([lines.join("\n")] + verbs).join("\n\n")
  end

  # The first promise a drawn recipe breaks, as `{promise, what was seen}`.
  def self.broken(draw : Draw) : {String, String}?
    found = nil
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = drawn(notes, db.db, draw)
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      if mark = Burl::Recipe.marks(note.body, note.format, vocabulary, note.id).reject(&.info).first?
        next found = {"marked", "#{mark.line}: #{mark.message}"}
      end
      plan = Burl::Recipe::Run.plan(note.body, note.format, vocabulary, note.id)
      next found = {"did not plan", plan} if plan.is_a?(String)
      before = state(notes)
      sights = Burl::Recipe::Run.new(notes, plan, vocabulary, DAY).preview
      next found = {"the preview wrote", ""} unless state(notes) == before
      run = Burl::Recipe::Run.new(notes, plan, vocabulary, DAY)
      run.run!
      failed = run.records.flat_map { |r| [r] + r.leaves }.find(&.outcome.failed?)
      clean = sights.all? { |s| s.reason.nil? && s.unpredicted.empty? && s.failed_item.nil? }
      if failed && clean
        next found = {"stopped where the preview showed nothing", failed.reason.to_s}
      elsif clean
        foreseen = said(sights.flat_map(&.changes))
        done = said(run.records.flat_map(&.leaves).flat_map(&.changes))
        next found = {"the preview said otherwise", "preview #{foreseen} but run #{done}"} unless foreseen == done
      end
      begin
        run.undo!
      rescue ex
        next found = {"undo refused", ex.message.to_s}
      end
      left = state(notes) - before
      unless state(notes) == before || left.all? { |s| s.starts_with?("Archive|") || s.starts_with?("Deleted|") }
        found = {"undo left a change", left.first(2).to_s}
      end
    rescue ex
      found = {"raised", "#{ex.class}: #{ex.message}"}
    end
    found
  end

  private def self.without(all : Array(T), at : Int32) : Array(T) forall T
    all.dup.tap(&.delete_at(at))
  end

  # The same draw with less in it, while it still breaks the same promise.
  def self.shortest(draw : Draw, promise : String) : Draw
    loop do
      fewer = [] of Draw
      draw.steps.each_index do |i|
        fewer << Draw.new(draw.sources, without(draw.steps, i)) if draw.steps.size > 1
      end
      draw.sources.each_index do |i|
        next if draw.steps.any? { |s| s.source == i }
        steps = draw.steps.map { |s| Step.new(s.source > i ? s.source - 1 : s.source, s.cell, s.direct) }
        fewer << Draw.new(without(draw.sources, i), steps)
      end
      draw.sources.each_with_index do |(kind, count), i|
        next unless count == "many"
        fewer << Draw.new(draw.sources.map_with_index { |s, j| i == j ? {kind, "one"} : s }, draw.steps)
      end
      smaller = fewer.find { |d| broken(d).try(&.first) == promise }
      return draw unless smaller
      draw = smaller
    end
  end
end

private module Templates
  # The seeds every check runs, about half a minute of them on a busy desk. The last two
  # raised until 3196 was mended.
  FIXED = (1..250).to_a + [1190, 1477]

  PREVIEW = {"stopped where the preview showed nothing", "the preview said otherwise"}

  # Why `draw` breaks its promise, when that is known: nil is a new break,
  # whichever seed found it.
  def self.known(draw : Draw, wrong : {String, String}) : String?
    return unless wrong[0].in?(PREVIEW)
    # Each step by itself, on a list of one, keeps every promise: what
    # broke it is that a preview does not carry what came before (3189).
    alone = draw.steps.all? do |step|
      kind, count = draw.sources[step.source]
      one = {kind, count == "none" ? count : "one"}
      broken(Draw.new([one], [Step.new(0, step.cell, step.direct)])).nil?
    end
    "the preview does not carry what came before (3189)" if alone
  end

  CAUSES = {"the preview does not carry what came before (3189)"}
end

describe "random recipes made from the templates' parts" do
  # `BURL_RANDOM_RECIPES="20:5014"` runs new seeds from 5014 for 20 minutes,
  # outside the checks (note 3173). Without it the fixed seeds run.
  it "breaks no promise but the known ones, and each of those still" do
    asked = ENV["BURL_RANDOM_RECIPES"]?.try(&.split(':').map(&.to_i))
    budget = asked.try(&.[0].minutes)
    started = Time.instant
    seeds = asked ? (asked[1]..).each : Templates::FIXED.each
    tried = 0
    after = asked.try(&.[1])
    found = Hash(String, Int32).new(0)
    # The new breaks, by seed and promise.
    new = [] of String
    seeds.each do |seed|
      break if budget && Time.instant - started > budget
      tried += 1
      # Said before the recipe runs, so a crash or a hang leaves its seed.
      if budget
        STDOUT.puts "RND at #{seed}"
        STDOUT.flush
        after = seed + 1
      end
      draw = Templates.draw(Random.new(seed))
      next unless wrong = Templates.broken(draw)
      if cause = Templates.known(draw, wrong)
        found[cause] += 1
        next
      end
      new << "seed #{seed}: #{wrong[0]}"
      STDOUT.puts "RND new seed #{seed} | #{wrong[0]} | #{wrong[1][0, 260].gsub('\n', '/')}"
      STDOUT.flush
      # Cut the first few down, so a red says what to type.
      next if new.size > 8
      small = Templates.shortest(draw, wrong[0])
      STDOUT.puts "RND   recipe #{Templates.text(small).gsub('\n', " / ")[0, 600]}"
      STDOUT.flush
    end
    puts "RND tried #{tried} in #{(Time.instant - started).total_seconds.round(1)} s, pool #{Templates::POOL.size} cells, known #{found}, new #{new.size}"
    puts "RND next #{after}" if after
    new.should be_empty
    # A mended one turns the check red, not a night that hunts new ones.
    (Templates::CAUSES.to_a - found.keys).should be_empty unless asked
  end
end
