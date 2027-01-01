require "./app_code_block"
require "./app_recipe_names"
require "./app_verb_links"

module Burl
  module UI
    # A recipe fence in the reading view, drawn as a recipe note is (note
    # 2905, Paul's choice C; frames names-16 and names-17). The names and
    # the verb words are the editor's own lists. This file marks them in
    # the pieces of text the reading view keeps, and draws and finds them
    # by those marks. A recipe line that would not run has no mark here,
    # and a whole step no card, as ruled when the marks were built.
    @[Part("window")]
    class App
      # A run of a verb's words and where a click on it leads.
      record VerbWords, target : VerbTarget

      # What a piece of a fence's text is, besides text (`StyledSpan#recipe`).
      alias RecipePiece = BurlRecipe::Names::Place | VerbWords

      @body_fences_memo = RaylibWidgets::BodyMemo(Array(BurlRecipe::Fence), Nil).new
      NO_FENCES = [] of BurlRecipe::Fence

      # The names and verb words to mark, by note row, while the open note
      # is laid out. Nil for any other text laid out by the same code: a
      # card, guidance, or a version from the history.
      @fence_marks : {Hash(Int32, Array(BurlRecipe::Names::Place)), VerbRuns}? = nil

      # The recipe fences of the open markdown note; none for any other note.
      # Kept until the text changes, since finding them reads every line.
      private def body_fences : Array(BurlRecipe::Fence)
        return NO_FENCES unless @body_format == "markdown"
        @body_fences_memo.get(@body_editor, nil) { Burl::Recipe.fences(body_text) }
      end

      # Whether the open note is markdown with a recipe fence in it.
      private def recipe_fence_note? : Bool
        !body_fences.empty?
      end

      # `Complete.step_line?` of the open note's 0-based `row`.
      private def recipe_step_line?(row : Int32) : Bool
        return Burl::Recipe::Complete.fence_step_line?(body_fences, row) unless @body_format == Burl::Recipe::FORMAT
        Burl::Recipe::Complete.step_line?(body_text, Burl::Recipe::FORMAT, row)
      end

      # `StructuredKey`'s entry: a verb note or a title that changes what a
      # step reads as lays the note out again. Nil without a fence, since
      # the digest can cost a query over every note.
      private def recipe_fence_key : String?
        id = @body_note_id
        id && recipe_fence_note? ? recipe_inputs(id) : nil
      end

      # Lays the open note out through the block with its fences marked.
      private def with_fence_marks(& : -> Array(StyledLine)) : Array(StyledLine)
        if recipe_fence_note? && history_view_text.nil?
          verb_step_reads
          @fence_marks = {recipe_name_places.group_by { |place| place.line - 1 }, @verb_runs}
        end
        yield
      ensure
        @fence_marks = nil
      end

      # `spans`, line `i` of a recipe fence that opens at `source`'s offset
      # `opener`, with its names and verb words cut out. `raw` is the line
      # with its links' ids.
      private def mark_fence_line(spans : Array(StyledSpan), raw : String, i : Int32,
                                  opener : Int32, source : SourceAlign::Source) : Array(StyledSpan)
        marks = @fence_marks
        return spans if marks.nil? || @md_embedding
        row = source.row_of(opener) + 1 + i
        return spans unless row < @body_editor.line_count
        # cmark takes the opening line's indent off each line.
        indent = @body_editor.line(row).size - raw.size
        runs = BodyDisplay.runs(raw)
        column = ->(col : Int32) { BodyDisplay.visible_col(runs, {col - indent, 0}.max) }
        ranges = [] of {Int32, Int32, RecipePiece}
        marks[1][row]?.try &.each { |(from, to, target)| ranges << {column.call(from), column.call(to), VerbWords.new(target)} }
        marks[0][row]?.try &.each { |place| ranges << {column.call(place.start), column.call(place.stop), place} }
        cut_spans(spans, ranges) do |piece, mark|
          piece.copy_with(color: mark.is_a?(VerbWords) ? Palette.verb : Palette.recipe_name, recipe: mark)
        end
      end

      # One drawn piece, before its text: a name's box and lit ground, or
      # the dotted rule under a verb's words.
      private def draw_recipe_piece(placed : PlacedSpan) : Nil
        span = placed.span
        case piece = span.recipe
        in Nil                      then return
        in VerbWords                then rule_verb_words(piece.target, placed.x, placed.y, span_width(span), span.color)
        in BurlRecipe::Names::Place then ground_name(piece, placed.x, placed.y, span_width(span), span.color)
        end
      end

      private def fence_verb_at(lines : Array(StyledLine), px : Int32, py : Int32) : VerbTarget?
        structured_span_at(lines, px, py) { |span| span.recipe.is_a?(VerbWords) }.try(&.recipe.as?(VerbWords)).try(&.target)
      end

      # Whether a name's card may be asked for at this point of the reading
      # view: `#recipe_hover_row_at`'s conditions for a fence that is read.
      private def fence_pointer?(mx : Int32, my : Int32) : Bool
        @mode == Mode::Tree && recipe_fence_note? && !link_picker_open? && in_body_pane?(mx, my)
      end
    end
  end
end
