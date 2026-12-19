module Burl
  module Recipe
    # Running one of a recipe note's examples (ADR-0064, section 8; plan
    # 430, RL7). The example runs in a throwaway notebook of its own
    # (`Run::VerbsHost#scratch`) holding its samples, the note itself and
    # the public verb notes the note's steps reach, and nothing else. It is
    # read there, so a link names a note a sample made, and run there: the
    # `Background:` block's steps first, then the example's lines in
    # order, where `Run` runs the recipe.
    #
    # Nothing is written to this notebook and no run is recorded; an
    # example needs no acceptance (ruling 11). The throwaway notebook stays
    # on disk, so its notes can be opened, until the example runs again.
    class ExampleRun
      # One note the throwaway notebook holds after the run, other than the
      # note under test and the verb notes copied beside it: its id there,
      # its title, and how it came to be there, in words.
      record ExampleNote, id : Int64, title : String, what : String

      # How a run ended. `path` is the throwaway notebook's file. `status`
      # is the run's, or nil when it could not start, and then `reason`
      # says why and `issues` holds the marks that stopped it, read in the
      # throwaway notebook. `run` keeps each step's record, and `notes`
      # lists what the example left, to be opened (REVIEW 2152 item 2).
      # `checks` holds each `Expect` line as it was found, in the order
      # written; none when the run could not start.
      record Result, path : String?, status : BurlRecipe::Run::Status?, reason : String?,
        issues : Array(Issue), run : BurlRecipe::Run?, notes : Array(ExampleNote) = [] of ExampleNote,
        checks : Array(Checked) = [] of Checked do
        # Passed: it ran to the end, or failed where an `Expect` said it
        # would, and every `Expect` line is true.
        def passed? : Bool
          return false if reason || checks.any? { |c| !c.verdict.truth }
          return true if status.try(&.done?)
          status.try(&.failed?) == true && checks.any?(&.fails_at)
        end
      end

      # One `Expect` line checked: its note line, its clause as written,
      # what was found, and whether it says the run fails, so a failed run
      # can pass.
      record Checked, line : Int32, text : String, verdict : BurlRecipe::Clause::Verdict, fails_at : Bool

      # `example` is the line of the note's `Example:` header.
      def initialize(@notes : Notes, @vocabulary : Vocabulary, @note : Note, @example : Int32,
                     @today : Time, @examples_dir : String = Run::VerbsHost.examples_dir)
        @body = ExampleRun.unbound(@note.body)
      end

      # `body` with each link's id taken out, so it names its note by title
      # alone. An id names a note of this notebook, which the throwaway one
      # does not hold; there a link names a sample, the note under test or
      # a verb note copied beside it, by title.
      def self.unbound(body : String) : String
        out = body
        WikiLinks.extract(body).select(&.bound?).sort_by!(&.id_at).reverse_each do |ref|
          out = out[0, ref.id_at] + out[ref.id_end..]
        end
        out
      end

      def run! : Result
        parsed = BurlRecipe::Parser.note(@body)
        examples = BurlRecipe::Examples.blocks(parsed)
        index = examples.index(&.line.== @example) || return failed("There is no example on line #{@example}.")
        samples = BurlRecipe::Examples.samples(parsed, examples[index])
        under_test = [BurlRecipe::SampleNote.new(@note.title, @note.format, @body)] + reached
        if clash = samples.find { |s| under_test.any? { |n| n.title.compare(s.title, case_insensitive: true) == 0 } }
          return failed("Sample [[#{clash.title}]] has the same title as this recipe or a verb it uses. Rename the sample.")
        end
        host = Run::VerbsHost.new(@notes, @vocabulary, @examples_dir)
        scratch = host.scratch("#{@note.stable_id}-#{index + 1}", samples + under_test).as(Run::VerbsHost)
        begin
          before = scratch.notes.all.to_h { |n| {n.id, n} }
          copied = before.values.select { |n| under_test.any? { |u| u.title == n.title } }.map(&.id).to_set
          result = checked(run_in(scratch, parsed, examples[index]), scratch, examples[index], before)
          result.copy_with(notes: left(scratch, before, copied))
        ensure
          scratch.close
        end
      end

      # The notes the example left, in the order the notebook lists them,
      # each said as a sample as it was given, a sample the run changed, or
      # a note the run made. `before` is every note the notebook started
      # with, and `copied` the note under test and its verbs, left out.
      private def left(scratch : Run::VerbsHost, before : Hash(Int64, Note), copied : Set(Int64)) : Array(ExampleNote)
        scratch.notes.all.compact_map do |note|
          next if copied.includes?(note.id)
          was = before[note.id]?
          what = if was.nil?
                   "made by the run"
                 elsif same?(was, note)
                   "sample"
                 else
                   "sample, changed by the run"
                 end
          ExampleNote.new(note.id, note.title, what)
        end
      end

      private def same?(was : Note, note : Note) : Bool
        was.title == note.title && was.body == note.body && was.archived? == note.archived? && was.parent_id == note.parent_id
      end

      # `result` with the example's `Expect` lines checked against the
      # notebook as the run left it, while it is still open. A line burl
      # cannot read was marked, and the run did not start.
      private def checked(result : Result, scratch : Run::VerbsHost, example : BurlRecipe::Block,
                          before : Hash(Int64, Note)) : Result
        run = result.run || return result
        changed = changed(scratch, before)
        # A local of its own name: ameba reads `.lines.each` as String#lines.
        written = example.lines
        checks = written.compact_map do |line|
          next unless line.is_a?(BurlRecipe::Expect)
          clause = BurlRecipe::Expectations.parse(line.tokens)
          next if clause.is_a?(String)
          verdict = BurlRecipe::Expectations.check(clause, run, changed)
          text = (@body.split('\n')[line.line - 1]? || "").strip.lchop("Expect").strip
          Checked.new(line.line, text, verdict, clause.is_a?(BurlRecipe::Expectations::FailsAt))
        end
        result.copy_with(checks: checks)
      end

      # How many notes the run made, changed or took away, for `the run
      # changed nothing`.
      private def changed(scratch : Run::VerbsHost, before : Hash(Int64, Note)) : Int32
        now = scratch.notes.all
        touched = now.count { |n| before[n.id]?.try { |was| same?(was, n) } != true }
        touched + (before.size - now.count { |n| before.has_key?(n.id) })
      end

      # The public verb notes the note's own steps reach, directly or
      # through one another, each once: what acceptance hashes beside the
      # note (`Acceptance`), copied so the example calls the same verbs.
      private def reached : Array(BurlRecipe::SampleNote)
        library = @vocabulary.library
        seen = [] of Int64
        queue = BurlRecipe::Accept.calls(@note.body, library, @note.id).map(&.callee)
        until queue.empty?
          id = queue.shift
          next if seen.includes?(id) || id == @note.id
          seen << id
          queue.concat((library.calls[id]? || [] of BurlRecipe::Call).map(&.callee))
        end
        seen.compact_map do |verb_id|
          verb = @notes.find(verb_id) || next
          BurlRecipe::SampleNote.new(verb.title, verb.format, ExampleRun.unbound(verb.body))
        end
      end

      private def run_in(scratch : Run::VerbsHost, parsed : BurlRecipe::NoteModule, example : BurlRecipe::Block) : Result
        path = scratch.path
        library = scratch.vocabulary.library
        own = scratch.child(nil, @note.title)
        linter = BurlRecipe::Linter.new(@body, library, BurlRecipe::Graph.new(library), own, example: example.line)
        issues = linter.run.reject(&.info).map { |p| Issue.new(p.line, p.start, p.stop, p.message) }
        return failed(Run.problems(issues.size), path, issues) unless issues.empty?
        steps = planned(parsed, example, linter.reads, library, own)
        return failed(steps, path) if steps.is_a?(String)
        run = BurlRecipe::Run.new(scratch, steps, @today)
        run.run!
        Result.new(path, run.status, nil, [] of Issue, run)
      end

      # The steps the example runs, in order: the background's, then the
      # example's own lines, where `Run` is the recipe's steps. A string
      # when a line cannot run yet.
      private def planned(parsed : BurlRecipe::NoteModule, example : BurlRecipe::Block, reads : Array(StepRead),
                          library : BurlRecipe::Vocabulary, own : Int64?) : Array(Run::Step) | String
        steps = [] of Run::Step
        if background = BurlRecipe::Examples.background(parsed)
          steps.concat(BurlRecipe::Run.planned(reads.select(&.block.== background.line), reads, library, own, body: @body))
        end
        export = parsed.export || return "This note has no recipe to run."
        # A local of its own name: ameba reads `.lines.each` as String#lines.
        written = example.lines
        written.each do |line|
          case line
          when BurlRecipe::Step
            steps.concat(BurlRecipe::Run.planned(reads.select(&.line.== line.line), reads, library, own, body: @body))
          when BurlRecipe::RunLine
            return "Line #{line.line}: an example of a verb note cannot run yet." if line.call || !export.kind.recipe?
            steps.concat(BurlRecipe::Run.planned(reads.select(&.block.== export.line), reads, library, own, body: @body))
          end
        end
        steps
      end

      private def failed(reason : String, path : String? = nil, issues = [] of Issue) : Result
        Result.new(path, nil, reason, issues, nil)
      end
    end
  end
end
