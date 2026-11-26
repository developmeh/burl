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

    # One lint mark: the 1-based note line, the columns it underlines
    # (half-open, in characters), and the reason, written for a person.
    record Issue, line : Int32, start : Int32, stop : Int32, message : String

    # "a note", "an attachment", "a date", "text".
    def self.a(kind : Verbs::Kind) : String
      case kind
      in Verbs::Kind::Note       then "a note"
      in Verbs::Kind::Attachment then "an attachment"
      in Verbs::Kind::Date       then "a date"
      in Verbs::Kind::Text       then "text"
      end
    end

    # The marks on a body, read as a note of `format`: the whole body for
    # a recipe note, each ```recipe fence for a markdown note, and nothing
    # for any other format.
    def self.lint(body : String, format : String, vocabulary : Vocabulary, note_id : Int64? = nil) : Array(Issue)
      graph = Graph.new(vocabulary)
      docs = case format
             when FORMAT     then [Document.new(body.split('\n'))]
             when "markdown" then fences(body)
             else                 [] of Document
             end
      docs.flat_map { |doc| Linter.new(doc, vocabulary, graph, note_id).run }
    end
  end
end

require "./recipe/phrase"
require "./recipe/schedule"
require "./recipe/schedule_rule"
require "./recipe/todo_lint"
require "./recipe/schedule_runs"
require "./recipe/schedule_table"
require "./recipe/todo_schedule"
require "./recipe/document"
require "./recipe/vocabulary"
require "./recipe/graph"
require "./recipe/linter"
require "./recipe/linter_calls"
require "./recipe/complete"
require "./recipe/run"
require "./recipe/acceptance"
