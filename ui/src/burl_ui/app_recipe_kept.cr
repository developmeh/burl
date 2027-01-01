require "./app"
require "./find_notes"
require "./name_card"
require "./name_pass_clock"

module Burl
  module UI
    @[Part("window")]
    class App
      # Everything the window keeps about recipes from one frame to the next.
      #
      # Each answer is about the open notebook, and its key does not name the
      # notebook. So `#forget_recipes!` replaces this whole object when another
      # notebook opens. Keep a new answer here and not in the app:
      # `recipe_swap_app_spec.cr` fails otherwise.
      class RecipeKept
        # Each note's run, preview or step through, by note id.
        getter runs : Hash(Int64, RecipeRunState)
        # Each note's examples as they last ran, by note id.
        getter examples = {} of Int64 => RecipeExamples
        property example_view : RecipeExampleNoteView? = nil
        property example_lines : {UInt64, Array(Int32)}? = nil

        # `App#recipe_inputs`, and what it was read for.
        property inputs = ""
        property inputs_when : {Int64, Int64, Int64}? = nil
        property inputs_waiting = 0_i64
        # `App#recipe_vocabulary`, which reads the notebook it was made from.
        property vocab : Burl::Recipe::Vocabulary? = nil
        property vocab_key : {Int64, UInt64, String}? = nil
        # `App#recipe_marks`: the note, its text, and `App#recipe_inputs`,
        # which is everything else a check reads.
        property marks_key : {Int64, UInt64, String}? = nil
        property marks = [] of Burl::Recipe::Issue
        # The same, for the marks the rows were made from.
        property lint_key : {Int64, UInt64, String}? = nil
        # A todo.txt note's marks: the note, the commits and the day.
        property todo_marks_key : {Int64, Int64, String}? = nil

        property verb_reads_key : {Int64, UInt64, String, String}? = nil
        property verb_vocab : Burl::Recipe::Vocabulary? = nil
        property used_by_key : {Int64, String}? = nil
        property verb_picks_key : {String, Int32}? = nil
        property hover : {Int32, UInt64, RecipeHoverCard?}? = nil

        # `App#recipe_waiting_row`, for a text and the caret's row.
        property waiting_key : {UInt64, Int32}? = nil
        property waiting : Int32? = nil

        # `App#recipe_name_places`.
        property name_places_key : {Int64, UInt64, String, String}? = nil
        property name_places = [] of BurlRecipe::Names::Place
        # When the names are read, and what the last pass read: for which
        # note, and at what time.
        getter name_clock = NamePassClock(NamesKey).new
        property names_known = [] of BurlRecipe::Run::Known
        property find_notes : FindNotes = FindNotes.none
        property names_note : Int64? = nil
        property names_read_at = ""
        property? names_failed = false
        # The same for the read of the first calls (`App#recipe_calls_tick!`),
        # and what it last gave.
        getter calls_clock = NamePassClock(NamesKey).new
        property calls_read : CallsRead? = nil
        property name_card_memo : { {BurlRecipe::Names::Place, NamesKey, String, Int32, Bool, UInt64?}, NameCard }? = nil

        # A list call that starts once its frame has been shown.
        property starting : RecipeListStart? = nil

        # Each recipe whose list is being worked out, by note id.
        getter working = {} of Int64 => RecipeWork

        # The last status the bar showed for each recipe note.
        getter status = {} of Int64 => String

        # Kept under `App#recipe_memo_key`.
        property scheduled : {String, Bool}? = nil
        property changed : {String, {Int64, Int32}?}? = nil
        property callers : {String, Int32}? = nil
        # The accept panel's. Each walks every note, and is asked in every
        # frame the panel is open.
        property report : {String, Array({Int64, Int32, Bool})}? = nil
        property lines : {String, Array({Int32, String, Symbol})}? = nil
        property rows : {String, Array({Int32, String, Symbol})}? = nil
        # What accepting would record (`Acceptance#fingerprint`), read with
        # `lines`; nil when those were not read this way (a kept answer while
        # the notebook is away).
        property shown : {String, {String, Hash(String, String)}}? = nil

        def initialize(@runs = {} of Int64 => RecipeRunState)
        end
      end

      @recipe_kept = RecipeKept.new

      # From `#reset_to!`, before `@db` is `db`. A paused run ends with its
      # notebook. After a merge into the open notebook the runs stay, since
      # that is the same one.
      private def forget_recipes!(db : Database) : Nil
        recipe_abandon_work!
        @recipe_kept.name_clock.leave # a pass still reading stops
        @recipe_kept.calls_clock.leave
        forget_leave_question! unless db.same?(@db)
        @recipe_kept = db.same?(@db) ? RecipeKept.new(@recipe_kept.runs) : RecipeKept.new
      end
    end
  end
end
