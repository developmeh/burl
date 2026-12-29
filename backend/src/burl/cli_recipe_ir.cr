require "./recipe/run"

module Burl
  module CLI
    # How long `recipes ir --plan` may work out a plan. A list of 2,000
    # tasks takes under 0.1 s; a list that archives takes longer, about
    # 1 ms a note.
    class_property recipe_ir_limit : Time::Span = 5.seconds

    RECIPE_IR_USAGE = "usage: burl-backend recipes ir PATH NOTE [--plan] [--text]"

    # `burl-backend recipes ir PATH NOTE [--plan] [--text]` (REVIEW 3150):
    # a recipe's IR, parsed or planned. It opens PATH read only and runs
    # nothing. Nothing reaches stdout unless the whole IR will.
    private def self.recipe_ir(argv : Array(String), plan : Bool, text : Bool,
                               stdout : IO, stderr : IO) : Int32
      unless argv.size == 2
        stderr.puts RECIPE_IR_USAGE
        return REFUSED
      end
      path = argv[0]
      if File.file?(path) && (stamped = Migrate.stamped_version(path)) && stamped > Migrate::CURRENT_VERSION
        raise NewerNotebook.new(path, stamped)
      end
      with_reader(path) do |db|
        notes = Notes.new(db.db)
        note = resolve_note(notes, argv[1])
        fences = note.format == "markdown" ? Recipe.fences(note.body) : [] of BurlRecipe::Fence
        unless note.format == Recipe::FORMAT || !fences.empty?
          stderr.puts "burl-backend: note #{note.id} is not a recipe: it is neither a recipe note nor a note with a ```recipe fence"
          next REFUSED
        end
        if plan
          recipe_plan_ir(db, notes, note, text, stdout, stderr)
        else
          recipe_parsed_ir(note, fences, text, stdout)
        end
      end
    end

    private def self.recipe_parsed_ir(note : Note, fences : Array(BurlRecipe::Fence), text : Bool,
                                      stdout : IO) : Int32
      mod = if fences.empty?
              BurlRecipe::Parser.note(note.body)
            else
              parsed = fences.map { |fence| BurlRecipe::Parser.fence(fence.lines, fence.first) }
              BurlRecipe::NoteModule.new(parsed.flat_map(&.blocks), parsed.flat_map(&.problems))
            end
      if text
        BurlRecipe::IrText.parsed(stdout, mod)
      else
        BurlRecipe::IrWrite.parsed(stdout, mod, note.id, note.title)
        stdout.puts
      end
      OK
    end

    private def self.recipe_plan_ir(db : Database, notes : Notes, note : Note, text : Bool,
                                    stdout : IO, stderr : IO) : Int32
      unless note.format == Recipe::FORMAT
        stderr.puts "burl-backend: --plan needs a recipe note: a fence in a markdown note cannot run"
        return REFUSED
      end
      Burl::Trace.tracer.span("burl.cli.recipe_ir") do |span|
        span.attributes["burl.recipe.ir.limit_ms"] = recipe_ir_limit.total_milliseconds.to_i64
        vocabulary = Recipe::Vocabulary.of(notes)
        issues = Recipe.lint(note.body, note.format, vocabulary, note.id)
        unless issues.empty?
          span.attributes["burl.recipe.ir.outcome"] = "problems"
          stderr.puts "burl-backend: note #{note.id} has #{Recipe::Run.problems(issues.size)}, so it has no plan:"
          issues.each { |issue| stderr.puts "  line #{issue.line}: #{issue.message}" }
          next REFUSED
        end
        steps = Recipe::Run.plan(note.body, note.format, vocabulary, note.id)
        if steps.is_a?(String)
          span.attributes["burl.recipe.ir.outcome"] = "none"
          stderr.puts "burl-backend: #{steps}"
          next REFUSED
        end
        planned = planned_ir(notes, note, vocabulary, steps)
        unless planned
          span.attributes["burl.recipe.ir.outcome"] = "time"
          stderr.puts "burl-backend: planning note #{note.id} took more than " \
                      "#{recipe_ir_limit.total_seconds.to_i} s and was stopped"
          next REFUSED
        end
        span.attributes["burl.recipe.ir.outcome"] = "written"
        conditions, nodes, day = planned
        refs = BurlRecipe::IrWrite::Refs.new(
          ->(id : Int64) { notes.find(id).try(&.title) },
          ->(ref : BurlMd::WikiLinks::Ref) { vocabulary.resolve.call(ref) })
        if text
          BurlRecipe::IrText.resolved(stdout, nodes, conditions, refs)
        else
          BurlRecipe::IrWrite.resolved(stdout, nodes, note.id, note.title, day, conditions, refs)
          stdout.puts
        end
        OK
      end
    end

    # The compile the window's preview makes, with the day it is made for,
    # or nil when it passes `recipe_ir_limit`. The limit is checked before
    # each step and each item of a list, so one long step finishes first.
    private def self.planned_ir(notes : Notes, note : Note, vocabulary : Recipe::Vocabulary,
                                steps : Array(Recipe::Run::Step))
      now = Time.local
      run = Recipe::Run.new(notes, steps, vocabulary, now, pressed: true)
      run.conditions = Recipe::Run.conditions(BurlRecipe::Parser.note(note.body))
      deadline = Time.instant + recipe_ir_limit
      check = -> { raise BurlRecipe::Run::GaveWay.new if Time.instant >= deadline }
      run.before_step = check
      run.each_item = check
      conditions = run.foresee_conditions
      nodes = conditions.last?.try(&.stops?) ? [] of BurlRecipe::Run::Plan::Node : run.compile
      {conditions, nodes, now.to_s("%Y-%m-%d")}
    rescue BurlRecipe::Run::GaveWay
      nil
    end
  end
end

module Burl
  module CLI
    # Whether `argv` asks for an IR as JSON, which leaves a pipe byte for
    # byte, as `DATA_COMMANDS` do.
    private def self.recipe_ir_json?(argv : Array(String)) : Bool
      argv[0]? == "recipes" && argv[1]? == "ir" && !argv.includes?("--text")
    end
  end
end
