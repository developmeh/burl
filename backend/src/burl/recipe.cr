require "burl-recipe"
require "./notes"
require "./verbs"

module Burl
  # Recipes (plan 430, slice 2): a note kind whose lines are steps, each a
  # phrase one of burl's verbs reads, linted so that every line that
  # would not run is marked with its reason before anything runs.
  #
  # A recipe note starts with `Recipe: <name>`; a verb note, a recipe
  # note that defines a step others can call, starts with
  # `Verb: <pattern>`. A ```recipe fence in any markdown note holds steps
  # alone. Nothing here runs a step: that is slice 3. Verb notes are read
  # for linting and completion; running and accepting them is slice 4.
  #
  # A step is a verb's pattern with each slot filled by one value:
  #
  #   - a `[[link]]`, which is a note;
  #   - a binding, a name an earlier step bound with `as name` (taking
  #     the verb's declared `result` kind) or one of a verb note's slots;
  #   - a "quoted" string: text, a filename, a date
  #     ("{today}", "2026-11-18") or a path to a note ("Todo > {today}").
  #
  # The last is lane recipekind's reading of review 1483's open "whether
  # a note slot takes a quoted path", approved by burl-coordinator on
  # 2026-11-18, as the review's frames draw it.
  module Recipe
    # The note format a recipe is (`Note::FORMATS`).
    FORMAT = "recipe"

    # How deep verb notes may call one another before a step is marked:
    # burl-recipe's limit, named here for the backend's specs and messages.
    MAX_DEPTH = BurlRecipe::MAX_DEPTH

    # One lint mark: the 1-based note line, the columns it underlines
    # (half-open, in characters), and the reason, written for a person. An
    # `info` mark is drawn gray and is no problem (REVIEW 2114 item 2).
    # `fix` is set on a mark with one right answer (RECIPEFIX, REVIEW 2151).
    # `fix_word` is the button's word when it is not "fix": such a fix chooses
    # something, so only its own row makes it and "fix N" does not count it.
    record Issue, line : Int32, start : Int32, stop : Int32, message : String, info : Bool = false,
      fix : BurlRecipe::Edit? = nil, waits : Bool = false, fix_word : String? = nil

    # `body` with every mark that has a fix fixed, as go fmt rewrites a
    # file (`BurlRecipe::Fix`): a recipe note whole, a markdown note's
    # ```recipe fences in place, any other format as it is. Lines move and
    # indent, and no word changes, except where a verb's clause for an
    # empty list is written in (RL8).
    def self.fixed(body : String, format : String) : String
      BurlRecipe::Fix.lines(fixed_shape(body, format))
    end

    # `#fixed`, as its lines, each naming the line of `body` it came from,
    # or nil for a line a fix added: what an editor writes as one change,
    # keeping the ids of the lines it keeps.
    def self.fixed_shape(body : String, format : String) : BurlRecipe::Fix::Shape
      case format
      when FORMAT     then BurlRecipe::Fix.note_shape(body)
      when "markdown" then BurlRecipe::Fix.markdown_shape(body)
      else                 BurlRecipe::Fix.origin(body)
      end
    end

    # The 1-based lines of `body` with a mark a fix answers, as `#fixed`
    # reads them. Only the shape marks have fixes, and they are the
    # parser's, so this needs no vocabulary.
    def self.fixable_lines(body : String, format : String) : Array(Int32)
      problems = case format
                 when FORMAT     then BurlRecipe::Parser.note(body).problems
                 when "markdown" then fences(body).flat_map { |f| BurlRecipe::Parser.fence(f.lines, f.first).problems }
                 else                 [] of BurlRecipe::Problem
                 end
      problems.select(&.fix).map(&.line).uniq!.sort!
    end

    # The step line whose unused names say nothing yet, while the caret is on
    # line `caret` and still writing below it (`BurlRecipe::Unused.waiting`).
    def self.waiting_line(body : String, format : String, caret : Int32) : Int32?
      case format
      when FORMAT
        BurlRecipe::Unused.waiting(BurlRecipe::Parser.note(body), caret)
      when "markdown"
        doc = fences(body).find { |fence| caret >= fence.first && caret < fence.first + fence.lines.size }
        doc.try { |fence| BurlRecipe::Unused.waiting(BurlRecipe::Parser.fence(fence.lines, fence.first), caret) }
      end
    end

    # The problems on a body, read as a note of `format`: the whole body
    # for a recipe note, each ```recipe fence for a markdown note, and
    # nothing for any other format. A recipe with any of them does not
    # run, and every count of a recipe's problems counts these.
    #
    # burl-recipe's linter reads each document once, through its parser:
    # the note's shape, each block's header and meta lines, and which verb
    # or clause each step calls (plan 430, slices RL1 and RL2). A fence is
    # read as its own lines, numbered from the note.
    def self.lint(body : String, format : String, vocabulary : Vocabulary, note_id : Int64? = nil) : Array(Issue)
      marks(body, format, vocabulary, note_id).reject(&.info)
    end

    # The problems and the information marks together, read once: what the
    # editor draws. An information mark (`Issue#info`) is no problem.
    def self.marks(body : String, format : String, vocabulary : Vocabulary, note_id : Int64? = nil) : Array(Issue)
      library = vocabulary.library
      graph = BurlRecipe::Graph.new(library)
      problems = case format
                 when FORMAT     then BurlRecipe::Linter.new(body, library, graph, note_id).run
                 when "markdown" then fences(body).flat_map { |doc| fence_problems(doc, library, graph, note_id) }
                 else                 [] of BurlRecipe::Problem
                 end
      issues = problems.map { |p| Issue.new(p.line, p.start, p.stop, p.message, p.info, p.fix) }
      issues += by_itself_marks(body, library, note_id) if format == FORMAT
      # The tables and the notes its steps name, where the notebook can be
      # read (RL9a; `NoteMarks`).
      if notes = vocabulary.notes
        reads = step_reads(body, format, vocabulary, note_id)
        issues += TableRefs.marks(notes, body, reads, vocabulary)
        issues += PlaceRefs.lost_marks(notes, body, reads, vocabulary)
        issues += PlaceRefs.call_marks(notes, reads, vocabulary)
        issues += NoteMarks.marks(notes, body, reads, vocabulary)
      end
      issues
    end

    # The mark on the step that keeps a recipe from running by itself (note
    # 3044). It is no problem: a run by hand takes the step.
    private def self.by_itself_marks(body : String, library : BurlRecipe::Vocabulary, note_id : Int64?) : Array(Issue)
      none = [] of Issue
      recipe = BurlRecipe::Parser.note(body).blocks.first?
      return none unless recipe && recipe.kind.recipe?
      reads = BurlRecipe::Calls.step_reads(body, library, note_id)
      steps = BurlRecipe::Run.planned(reads.select(&.block.== recipe.line), reads, library, note_id, body: body)
      step = BurlRecipe::Find.not_by_itself(steps) || return none
      text = body.split('\n')[step.line - 1]
      [Issue.new(step.line, text.size - text.lstrip.size, text.rstrip.size, BurlRecipe::Find::PRESS_RUN_MARK, true, nil)]
    end

    # Every ```recipe fence in a markdown body, its lines numbered as the
    # note's (`BurlRecipe::Fences`).
    def self.fences(body : String) : Array(BurlRecipe::Fence)
      BurlRecipe::Fences.of(body)
    end

    private def self.fence_problems(doc : BurlRecipe::Fence, library : BurlRecipe::Vocabulary, graph : BurlRecipe::Graph,
                                    note_id : Int64?) : Array(BurlRecipe::Problem)
      BurlRecipe::Linter.new(doc.lines.join('\n'), library, graph, note_id, fence: true, first: doc.first).run
    end
  end
end

require "./recipe/schedule"
require "./recipe/schedule_rule"
require "./recipe/todo_lines"
require "./recipe/todo_lint"
require "./recipe/schedule_runs"
require "./recipe/schedule_table"
require "./recipe/schedule_pass"
require "./recipe/todo_schedule"
require "./recipe/trigger_limits"
require "./recipe/trigger_seen"
require "./recipe/trigger_watch"
require "./recipe/trigger_because"
require "./recipe/trigger_run"
require "./recipe/trigger_words"
require "./recipe/vocabulary"
require "./recipe/table_refs"
require "./recipe/note_marks"
require "./recipe/calls"
require "./recipe/complete"
require "./recipe/run"
require "./recipe/working"
require "./recipe/fields"
require "./recipe/find"
require "./recipe/found_limit"
require "./recipe/place_refs"
require "./recipe/carry"
require "./recipe/name_pass"
require "./recipe/example_run"
require "./recipe/acceptance"
require "./recipe/accepted_read"
require "./recipe/due_list"
