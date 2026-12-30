require "./spec_helper"
require "../src/burl/mcp"

# Every step with every kind of value (PLAN -- testing the recipe
# language, slice 2). Each row is an example, read off the vocabulary's
# signatures, so a new step adds its own. A column is one, many or none of
# each kind of value, in each note format. A cell is a result or a mark.
#
# Red: a crash; "No verb reads this step" for words a step has; "Say it so
# only one fits" for a value no clause takes; a run that stops on a blank
# note name or on burl's own shorthand; and a row no cell of which runs.

private TABLE_DAY = Time.utc(2026, 11, 18)
private FORMATS   = %w[plain markdown todotxt richtext code recipe]
private NO_STEP   = "No verb reads this step"

# A value of a kind: the lines that make it, and the word a slot takes.
private record Value, label : String, lines : Array(String), word : String

private def held(label : String, step : String, one : Bool) : Value
  Value.new(label, ["  #{step} as v#{" and _" if one}"], "v")
end

# One, many and none of each thing a recipe can hold, out of the notes of
# `format`.
private def values(format : String) : Array(Value)
  src, dir, bare = "Src #{format}", "Dir #{format}", "Bare #{format}"
  out = [Value.new("note one", [] of String, "[[#{src}]]"),
         held("note many", "Notes of [[#{dir}]]", false),
         held("note none", "Notes of [[#{bare}]]", false),
         Value.new("text one", [] of String, %("x")),
         Value.new("text none", [] of String, %("")),
         Value.new("date one", [] of String, %("{today}")),
         Value.new("date none", [] of String, %(""))]
  {"task" => "Tasks of [[%s]]", "heading" => "Find heading in [[%s]]", "line" => "Find line in [[%s]]",
   "code" => "Find code in [[%s]]", "row" => "Rows of [[%s]]", "attachment" => "Attachments of [[%s]]",
  }.each do |thing, step|
    out << held("#{thing} one", step % src, true)
    out << held("#{thing} many", step % src, false)
    out << held("#{thing} none", step % bare, false)
  end
  out
end

private TEXTS = {"c" => %("Item"), "tb" => %("Log"), "list" => %("changes"), "project" => %("home"),
                 "q" => %("+home"), "p" => %("home"), "xp" => %("home"),
                 "s" => %("open"), "xs" => %("done"), "v" => %("open"), "title" => %("Fresh")}

# What a slot takes while another one is being tried.
private def usual(slot : BurlRecipe::Slot, shape : BurlRecipe::Shape?, format : String) : Value
  plain = ->(word : String) { Value.new("usual", [] of String, word) }
  case shape
  when .nil?
  when .under?, .under_literal?
    return Value.new("usual", [] of String, "")
  when .place?  then return plain.call(%(heading named "Log" in [[Into #{format}]]))
  when .places? then return plain.call(%(line like "*" in [[Src #{format}]]))
  when .number? then return plain.call("2")
  when .taking? then return plain.call(".link")
  end
  case slot.kind
  when .note?
    return plain.call("[[Tpl]]") if slot.name == "template"
    plain.call(%w[from id x note].includes?(slot.name) ? "[[Src #{format}]]" : "[[Into #{format}]]")
  when .date? then plain.call(%("2026-12-31"))
  when .text? then plain.call(TEXTS[slot.name]? || %("x"))
  else
    name = slot.kind.to_s.downcase
    wanted = slot.kind.set? ? "#{name.rchop('s')} many" : "#{name} one"
    found = values(format).find { |value| value.label == wanted } || raise "no value for #{wanted}"
    Value.new("usual", found.lines.map(&.sub(" as v", " as u#{slot.name}")), "u#{slot.name}")
  end
end

private def fixture(path : String) : Nil
  db = Burl::Database.create(path)
  notes = Burl::Notes.new(db.db)
  text = "# Log\n\n- [ ] Call Ana +home\n- [x] Buy stamps +home\n\n| Item | Date |\n| --- | --- |\n| a | 2026-12-01 |\n\n```sh\nls\n```\n"
  todo = "Call Ana +home\nx 2026-11-01 Buy stamps +home\n"
  notes.create(nil, "Tpl", "A page\n")
  notes.create(nil, "Out", "")
  FORMATS.each do |format|
    body = format == "todotxt" ? todo : text
    {"Src", "Into"}.each do |name|
      note = notes.create(nil, "#{name} #{format}", body)
      notes.set_format(note.id, format)
      notes.attachments.add_sqlar(note.id, "a.png", "png".to_slice) if name == "Src"
    end
    dir = notes.create(nil, "Dir #{format}", "")
    {"One", "Two"}.each do |name|
      note = notes.create(dir.id, "#{name} #{format}", body)
      notes.set_format(note.id, format)
    end
    bare = notes.create(nil, "Bare #{format}", "")
    notes.set_format(bare.id, format)
  end
ensure
  db.try(&.close)
end

private class Table
  getter reds = [] of String
  getter done_rows = Set(String).new
  getter vocabulary : Burl::Recipe::Vocabulary

  def initialize(@fixture : String)
    fixture(@fixture)
    @db = Burl::Database.open(@fixture)
    @vocabulary = Burl::Recipe::Vocabulary.of(Burl::Notes.new(@db.db))
  end

  # Built once in each process that runs a row, and removed after its specs.
  @@shared : Table?

  def self.shared : Table
    @@shared ||= begin
      table = Table.new(File.tempname("burl-table-fixture", ".burl"))
      Spec.after_suite { table.close }
      table
    end
  end

  def close : Nil
    @db.close
    File.delete(@fixture)
  end

  # The reds the cells of `row` leave, and one for a row that never ran.
  def row(row : String, & : ->) : Array(String)
    before = @reds.size
    yield
    found = @reds[before..]
    found << "#{row} | no cell of this row runs" unless @done_rows.includes?(row)
    found
  end

  # One cell: linted against the fixture, and run on a copy of it when it
  # lints clean.
  def cell(row : String, column : String, body : String) : Nil
    issues = Burl::Recipe.lint(body, "recipe", @vocabulary)
    unless issues.empty?
      wrong = issues.find { |i| i.message.includes?(NO_STEP) || i.message.includes?("Say it so only one fits") }
      wrong.try { |issue| red(row, column, issue.message, body) }
      return
    end
    run(row, column, body)
  rescue error
    red(row, column, "#{error.class}: #{error.message}", body)
  end

  def red(row : String, column : String, why : String, body : String) : Nil
    @reds << "#{row} | #{column} | #{why}\n#{body}"
  end

  private def run(row : String, column : String, body : String) : Nil
    copy = File.tempname("burl-table", ".burl")
    File.copy(@fixture, copy)
    db = Burl::Database.open(copy)
    begin
      notes = Burl::Notes.new(db.db)
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
      return red(row, column, "not planned: #{plan}", body) if plan.is_a?(String)
      run = Burl::Recipe::Run.new(notes, plan, vocabulary, TABLE_DAY)
      run.run!
      @done_rows << row if run.status.done?
      run.records.each do |record|
        why = record.reason || next
        red(row, column, "stopped: #{why}", body) if why == "there is no note " || why == "rows are needed here"
      end
    ensure
      db.close
      File.delete(copy)
    end
  end
end

private def under?(shape : BurlRecipe::Shape?) : Bool
  !!shape && (shape.under? || shape.under_literal?)
end

# The words after the step's own that it needs to be a whole step.
private def names_of(sig : BurlRecipe::Signature) : String
  case sig.name
  when .starts_with?("decompose")   then " as one and _"
  when .starts_with?("destructure") then " as one"
  else                                   ""
  end
end

# The recipe for one cell of a step's row: `value` in the slot at `at`, and
# every other slot's usual value.
private def recipe(sig : BurlRecipe::Signature, format : String, at : Int32, value : Value?) : String
  lines = [] of String
  slot_at = -1
  words = sig.elements.compact_map do |element|
    case element
    in String then element
    in BurlRecipe::Slot
      slot_at += 1
      shape = sig.shapes[element.name]?
      next nil if under?(shape)
      taken = slot_at == at && value ? value : usual(element, shape, format)
      lines.concat(taken.lines)
      taken.word
    end
  end
  step = "  #{words.join(' ')}#{names_of(sig)}"
  # A `before` place is a line or a task, not a heading; a note's status
  # and a task's priority have words of their own.
  step = step.sub(%(before heading named "Log"), %(before task like "Call*")) if sig.pattern.starts_with?("Move")
  step = step.sub(%("open"), %("live")).sub(%("done"), %("archived")) if sig.pattern.starts_with?("Notes of")
  step = step.sub(%("open"), %("A")) if sig.pattern.starts_with?("Set priority")
  step += ":\n        \"\"\"\n        added\n        \"\"\"" if sig.shapes.values.any? { |s| under?(s) }
  "Recipe: cell\n#{(lines.uniq + [step]).join('\n')}"
end

private def step_row(table : Table, sig : BurlRecipe::Signature) : Nil
  FORMATS.each do |format|
    table.cell(sig.pattern, "usual, #{format}", recipe(sig, format, -1, nil))
    sig.slots.each_with_index do |slot, at|
      next if under?(sig.shapes[slot.name]?)
      values(format).each do |value|
        table.cell(sig.pattern, "{#{slot.name}} = #{value.label}, #{format}", recipe(sig, format, at, value))
      end
    end
  end
end

# A person's verb with a slot of `kind`, given every value. A list kind has
# its clause for an empty list too.
private def own_verb_row(table : Table, row : String, kind : BurlRecipe::Kind) : Nil
  name = kind.to_s.downcase
  verb = "Verb: Zz hold {a: #{name}}\n  Doc: d\n  a: the value\n  Add text \"held\" to [[Out]]"
  verb += "\n\nVerb: Zz hold {a: no #{name}}\n  Doc: d\n  a: none\n  Add text \"none\" to [[Out]]" if kind.set?
  FORMATS.each do |format|
    values(format).each do |value|
      body = "Recipe: cell\n#{(value.lines + ["  Zz hold #{value.word}"]).join('\n')}\n\n#{verb}"
      table.cell(row, "#{value.label}, #{format}", body)
    end
  end
end

# A verb worded as a built-in step, private and public, has to be marked.
private def taken_name(table : Table, sig : BurlRecipe::Signature, resolve) : Nil
  slots = sig.slots.map { |slot| "  #{slot.name}: it\n" }.join
  verb = "Verb: #{sig.pattern}\n  Doc: d\n#{slots}  Count [[Out]] as k\n"
  private_case = Burl::Recipe.lint("Recipe: r\n  Count [[Out]] as c\n\n#{verb}", "recipe", table.vocabulary)
  public_vocabulary = Burl::Recipe::Vocabulary.new([{999_i64, "Taken", verb}], resolve)
  public_case = Burl::Recipe.lint(verb, "recipe", public_vocabulary, 999_i64)
  {"private" => private_case, "public" => public_case}.each do |where, issues|
    next if issues.any?(&.message.includes?("built-in's name"))
    table.red("taken name #{sig.pattern}", where, "not marked: #{issues.map(&.message)}", verb)
  end
end

private def none(found : Array(String)) : Nil
  fail "#{found.size} red\n#{found.first(5).join("\n\n")}" unless found.empty?
end

describe "every step with every kind" do
  resolve = ->(_ref : Burl::WikiLinks::Ref) { nil.as(Int64?) }
  signatures = Burl::Recipe::Vocabulary.new([] of {Int64, String, String}, resolve).library.signatures
  # A reading step's filters are steps of their own here.
  steps = signatures.flat_map do |sig|
    next [sig] if sig.filters.empty?
    [sig] + sig.filters.map do |forms|
      BurlRecipe::Signature.new("#{sig.pattern} #{forms[0][0]}", sig.name, sig.result, sig.origin)
    end
  end

  steps.group_by(&.skeleton).each_value do |clauses|
    sig = clauses.first
    it "gives a result or a mark for #{sig.pattern}" do
      table = Table.shared
      none(table.row(sig.pattern) { step_row(table, sig) })
    end
  end

  BurlRecipe::Kind.values.each do |kind|
    name = kind.to_s.downcase
    it "gives a result or a mark for a person's verb with a slot of kind #{name}" do
      table = Table.shared
      row = "own verb {a: #{name}}"
      none(table.row(row) { own_verb_row(table, row, kind) })
    end
  end

  it "marks a person's verb worded as a built-in step, private and public" do
    table = Table.shared
    before = table.reds.size
    signatures.uniq(&.skeleton).each { |sig| taken_name(table, sig, resolve) }
    none(table.reds[before..])
  end

  it "has a value of every kind to try" do
    labels = values("plain").map(&.label)
    BurlRecipe::Kind.values.each do |kind|
      name = kind.to_s.downcase
      labels.should contain(kind.set? ? "#{name.rchop('s')} many" : "#{name} one")
    end
  end
end
