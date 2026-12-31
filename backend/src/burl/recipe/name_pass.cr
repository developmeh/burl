module Burl
  module Recipe
    # What a recipe's names hold, read from the notebook for the card a
    # name shows (plan 430, slice NAMES). It compiles the steps as a
    # preview does and writes nothing.
    #
    # `Run.plan` answers a count of problems for a recipe with any mark. A
    # recipe still being written nearly always has one, so this takes the
    # steps above the first marked line instead.
    module NamePass
      # What one pass read: the names, and in a recipe note each Find that
      # finds nothing now. A fence gives none of those (burl-coordinator,
      # 2026-12-22).
      record Read, names : Array(BurlRecipe::Run::Known), nothing : Array(BurlRecipe::Find::Nothing)

      # What a background read of the first calls gave (REVIEW 3201), or the
      # condition that would stop the run, when nothing is read.
      record Calls, calls : Array(BurlRecipe::Run::FirstCall), stopped : BurlRecipe::Run::Checked? = nil

      # The value each name set inside one of a recipe note's verbs holds in
      # the first call that sets it (`BurlRecipe::Run#background_first_calls`),
      # read above the first marked line as `#read` reads. It writes
      # nothing. A markdown note's fences hold no verbs.
      def self.calls(notes : Notes, body : String, format : String, note_id : Int64, today : Time,
                     before_step : Proc(Nil)? = nil) : Calls
        none = [] of BurlRecipe::Run::FirstCall
        return Calls.new(none) unless format == FORMAT
        vocabulary = Vocabulary.of(notes, {note_id, body})
        marked = Recipe.lint(body, format, vocabulary, note_id).min_of?(&.line)
        recipe = recipes(body, format, vocabulary, note_id).first? || return Calls.new(none)
        reads, all = recipe.reads, recipe.all
        if marked
          reads = reads.select { |read| read.line < marked }
          all = all.select { |read| read.line < marked }
        end
        steps = BurlRecipe::Run.planned(reads, all, vocabulary.library, note_id, 0, recipe.text)
        run = Run.new(notes, steps, vocabulary, today, pressed: true)
        run.conditions = Run.conditions(BurlRecipe::Parser.note(body))
        if stopped = run.foresee_conditions.last?.try { |checked| checked if checked.stops? }
          return Calls.new(none, stopped)
        end
        run.before_step = before_step
        Calls.new(run.background_first_calls)
      end

      # The date words, then every name `body`'s own steps bind, by the
      # line that binds it. Each fence of a markdown note is a recipe of
      # its own. A verb note gives the date words alone: its own names have no
      # value until a step calls it. `before_step` is
      # `BurlRecipe::Run#before_step`.
      def self.known(notes : Notes, body : String, format : String, note_id : Int64, today : Time,
                     before_step : Proc(Nil)? = nil) : Array(BurlRecipe::Run::Known)
        read(notes, body, format, note_id, today, before_step).names
      end

      # `#known`, and each Find that finds nothing now.
      def self.read(notes : Notes, body : String, format : String, note_id : Int64, today : Time,
                    before_step : Proc(Nil)? = nil) : Read
        vocabulary = Vocabulary.of(notes, {note_id, body})
        marked = Recipe.lint(body, format, vocabulary, note_id).map(&.line)
        known = [] of BurlRecipe::Run::Known
        nothing = [] of BurlRecipe::Find::Nothing
        recipes(body, format, vocabulary, note_id).each do |recipe|
          stop = marked.select { |line| recipe.lines.includes?(line) }.min?
          reads = stop ? recipe.reads.select { |read| read.line < stop } : recipe.reads
          run = Run.new(notes, planned(reads, recipe, vocabulary, note_id), vocabulary, today, pressed: true)
          run.before_step = before_step
          names = run.known_names
          known.concat(known.empty? ? names : names.reject(&.line.zero?))
          nothing.concat(nothing_in(run, reads, body)) if format == FORMAT
        end
        Read.new(known, nothing)
      end

      private def self.nothing_in(run : Run, reads : Array(BurlRecipe::StepRead), body : String) : Array(BurlRecipe::Find::Nothing)
        return [] of BurlRecipe::Find::Nothing if run.nothing_found.empty?
        lines = body.lines
        run.nothing_found.compact_map do |line, stops|
          reads.find(&.line.== line).try { |read| BurlRecipe::Find::Nothing.of(lines[line - 1], read, stops) }
        end
      end

      # `reads` planned with no verb's steps under a call, by starting at the
      # depth where planning stops. `Run#known_names` goes into no verb, and
      # planning them all could take without end: each call plans every call
      # under it.
      private def self.planned(reads : Array(BurlRecipe::StepRead), recipe : Source, vocabulary : Vocabulary, note_id : Int64) : Array(BurlRecipe::Run::Step)
        BurlRecipe::Run.planned(reads, recipe.all, vocabulary.library, note_id, MAX_DEPTH, recipe.text)
      end

      # One recipe of a note: its own steps, every step they may call (`all`),
      # the text those were read from, and the note lines it is on.
      private record Source, reads : Array(BurlRecipe::StepRead), all : Array(BurlRecipe::StepRead),
        text : String?, lines : Range(Int32, Int32)

      private def self.recipes(body : String, format : String, vocabulary : Vocabulary, note_id : Int64) : Array(Source)
        found = [] of Source
        case format
        when FORMAT
          export = BurlRecipe::Parser.note(body).export
          return found if export.nil?
          all = Recipe.step_reads(body, format, vocabulary, note_id)
          own = export.kind.verb? ? all.first(0) : all.select(&.block.== export.line)
          found << Source.new(own, export.kind.verb? ? own : all, body, 1..body.count('\n') + 1)
        when "markdown"
          Recipe.fences(body).each do |fence|
            reads = BurlRecipe::Calls.step_reads(fence.lines.join('\n'), vocabulary.library, note_id, fence: true, first: fence.first)
            found << Source.new(reads, reads, nil, fence.first..fence.first + fence.lines.size - 1)
          end
        end
        found
      end
    end
  end
end
