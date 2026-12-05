require "./app"

module Burl
  module UI
    # A note an example left, opened from the EXAMPLES panel (plan 430
    # RL7; REVIEW 2152 item 2, A, frame rl7-05; item 5, A, its words).
    # It opens in this window, over the body pane, read only, under a band
    # naming the example; "back to recipe" or Escape returns to the panel
    # as it was. The tree stays this notebook's and the recipe stays the
    # open note: the view is drawn from the text read once out of the
    # example's notebook, which is opened read-only and closed at once, so
    # nothing here can write to it or to this notebook.
    class App
      # The note being read: its title, format and body, the example that
      # left it, and when that example ran.
      record RecipeExampleNoteView, title : String, format : String, body : String,
        example : String, ran_at : String

      @recipe_example_view : RecipeExampleNoteView? = nil

      # The open view, while the panel shows one.
      def recipe_example_view : RecipeExampleNoteView?
        return nil unless recipe_run_state.try(&.panel.example_note?)
        @recipe_example_view
      end

      # Opens note `index` of the selected example's notes.
      def recipe_example_open!(index : Int32 = 0) : Nil
        examples = recipe_examples_state || return
        state = recipe_run_state || return
        return unless state.panel.examples?
        shown = examples.shown[examples.selected]? || return
        left = shown.result.notes[index]? || return say_status!("This example left no notes.")
        path = shown.result.path || return
        view = recipe_example_read(path, left.id, shown.name, examples.ran_at) ||
               return say_status!("That example's notes are gone: run it again.")
        @recipe_example_view = view
        state.panel = RecipePanel::ExampleNote
      end

      # The note's text, read once from the example's notebook, which is
      # opened read-only; nil when the file or the note is gone.
      private def recipe_example_read(path : String, id : Int64, example : String, ran_at : String) : RecipeExampleNoteView?
        return nil unless File.exists?(path)
        db = Burl::Database.open_reader(path, read_only: true)
        begin
          note = Burl::Notes.new(db.db).find(id) || return nil
          RecipeExampleNoteView.new(note.title, note.format, note.body, example, ran_at)
        ensure
          db.close
        end
      rescue Burl::Database::NotFoundError
        nil
      end

      # The bar over the view.
      def recipe_example_view_bar(view : RecipeExampleNoteView) : {String, Array({String, String}), String}
        {view.title, [{"back to recipe", "recipe-close"}], "Made by an example. Read only."}
      end

      # The lines under the bar: which example, then the note's own text.
      def recipe_example_view_lines(view : RecipeExampleNoteView) : Array({String, Symbol})
        out = [{"From the example \"#{view.example}\", run #{view.ran_at}.", :hint},
               {"Read only. Replaced when the example runs again.", :hint},
               {"", :ink}] of {String, Symbol}
        view.body.split('\n').each { |line| out << {line, :ink} }
        out
      end

      @drawn_example_view = [] of String

      private def draw_recipe_example_note(top : Int32) : Nil
        view = recipe_example_view || return
        lines = recipe_example_view_lines(view)
        @drawn_example_view = lines.map(&.[0])
        x = @body_pane_x + RUN_PAD
        room = @body_pane_x + @body_pane_width - RUN_PAD - x
        y = top
        lines.each do |text, ink|
          recipe_run_wrap(text, room).each do |piece|
            draw_text(piece, x, y, MENU_FONT_SIZE, recipe_ink(ink))
            y += RUN_DOC_ROW
          end
          break if y > content_h - RUN_DOC_ROW
        end
      end

      # The view's lines as this frame drew them, for the manifest.
      def recipe_example_view_drawn : Array(String)
        recipe_example_view ? @drawn_example_view : [] of String
      end

      # The note rows of the EXAMPLES panel the last frame drew, each
      # `{x, y, w, h, index}`: a click on one opens that note.
      @drawn_example_notes = [] of {Int32, Int32, Int32, Int32, Int32}

      private def forget_drawn_example_notes! : Nil
        @drawn_example_notes = [] of {Int32, Int32, Int32, Int32, Int32}
      end

      private def note_drawn_example_note!(x : Int32, y : Int32, w : Int32, index : Int32) : Nil
        @drawn_example_notes << {x, y, w, RUN_DOC_ROW, index}
      end

      # A click on a note row of the panel: opens it. True when it was one.
      def recipe_example_note_clicked!(px : Int32, py : Int32) : Bool
        return false unless recipe_run_state.try(&.panel.examples?)
        hit = @drawn_example_notes.find { |x, y, w, h, _| px >= x && px < x + w && py >= y && py < y + h } || return false
        recipe_example_open!(hit[4])
        true
      end
    end
  end
end
