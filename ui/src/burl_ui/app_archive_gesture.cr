require "./app"

module Burl
  module UI
    # #538's archive gesture: the tree row that asks before it archives,
    # and the footer sentence that says what archiving cost.
    #
    # ## One action, both halves
    #
    # `"archive"` arms on the first dispatch and archives on the second,
    # rather than an `arm`/`confirm` pair. That is `"dictionary-forget"`'s
    # rule (app_actions.cr) and it is here for its reason, which is about
    # what a *script* can reach rather than about tidiness: a separate
    # `"archive-arm"` would be a second way to reach the archive without
    # ever having drawn the question, and a scenario could then photograph
    # a note going into the Archive with no confirm having appeared. The
    # two presses a person makes are the two dispatches a script makes.
    #
    # ## Why an armed row rather than a dialog
    #
    # Settled by `app_attachments.cr`'s armed attachment row, and the
    # reasoning transfers whole. Not a raygui confirm button: raygui reads
    # raylib's input from inside its own draw call, which makes it
    # unscriptable (`app_find.cr#draw_find_field`), so a raygui confirm
    # would be **a destructive action no render scenario could ever
    # reach**. Not a modal either -- a heavy answer to a one-row question.
    #
    # What is left needs no widget: the row redraws as its own question,
    # in the same band, using the tree's existing row primitive. It is
    # visible, it names the note it is about, it goes into the render
    # manifest so a scenario can assert the armed state itself, and it is
    # reachable by a real mouse and by a scripted dispatch alike.
    #
    # ## The sentence, and the number in it
    #
    # The question is `Archive "Foo"? older versions are dropped` and it
    # deliberately does **not** carry a count, though a count is what a
    # person would rather have. Getting one before the fact means running
    # `Merkle::REACHABLE_CTE` with the DELETE removed, which was measured
    # at **0.212s warm** against a 28.2 MB store (25,137 objects, 29,539
    # edges, 24 roots) -- about thirteen frames of a 60fps budget, paid on
    # the UI thread every single time the menu arms. So the question says
    # what *kind* of thing happens and the footer says how much of it
    # happened, afterwards, from the count `Archive.archive!` already
    # returns for free.
    #
    # That split turned out to be better than the count-before it
    # replaced, for a reason that is not about cost: a predicted count is
    # a claim about a store the squash is then about to change, and the
    # reported one is the number that actually happened.
    #
    # **Zero is stated affirmatively**, never printed as a bare `0`. On a
    # notebook carried across #542's migration every note drops nothing
    # until new versions accumulate, so `dropped 0 older versions` would
    # be the common case and would read as the feature failing. `no older
    # versions to drop` is a finding; `0` is a suspiciously round number.
    class App
      # The note the question is currently about, or nil.
      #
      # An id rather than a row index, because the row a given index names
      # changes when anything above it expands, collapses or is deleted --
      # and an arm that silently re-points at a different note is the one
      # state a confirm step exists to make impossible. `app_attachments.cr`
      # keeps `@armed_note_id` beside its index for exactly this and pays
      # a comparison on every frame; an id needs no such check.
      @armed_archive : Int64? = nil

      # Drops the question without answering it. Called from `"escape"`,
      # and from every gesture that changes what is selected -- an arm is
      # about one row and does not survive leaving it.
      def disarm_archive! : Nil
        @armed_archive = nil
      end

      # True when this row is the one being asked about. `app_draw.cr`
      # uses it to decide what the row says and what colour it is in;
      # `app_manifest.cr` reports it.

      # The armed note's title for the manifest, or the empty string.
      #
      # Resolved against `Notes` rather than against `@tree`'s rows,
      # deliberately: the row list is the scrolled window and the arm
      # survives scrolling out of it, so looking the id up in the rows
      # would report "nothing armed" for precisely the frame the field
      # was added to describe.
      def armed_archive_title : String
        id = @armed_archive
        return "" unless id
        @notes.find(id).try(&.title) || ""
      end

      def armed_archive?(note : Burl::Note) : Bool
        @armed_archive == note.id
      end

      # How much width an armed row's question has: everything from the
      # title pen to the right edge of the tree pane, which is
      # `app_dictionary.cr`'s idiom for the same question.
      #
      # A method rather than the expression written twice, because it IS
      # needed twice -- once to paint the row and once to record what was
      # painted -- and those two must not be able to disagree. A manifest
      # reporting a question truncated at a different width than the one
      # on screen is the exact drift `DrawnRow` exists to prevent.
      #
      # `title_pen_x` is a `Float32` (the gutter is proportional), and
      # the measurement side is integer pixels, so the rounding happens
      # here, once.
      def armed_archive_budget(row) : Int32
        (PANEL_X + @panel_w - title_pen_x(row, @settings.font_size)).round.to_i
      end

      # The armed row's text, and the whole of the confirm step.
      #
      # It degrades in two steps rather than one, because the tree pane is
      # narrow -- and draggable narrower still -- and this sentence is long.
      # `Footer.truncate_keeping` alone would hold the trailing clause
      # whole and eat the **title** down to nothing to do it, which gets
      # the priority backwards: a person needs to know which note is being
      # asked about before they need to be told what archiving does.
      #
      # So: try the whole sentence; failing that, drop the consequence
      # clause and keep the question, truncating the title only if even
      # that will not fit. `Archive "some-very-long-ti..."?` still says
      # exactly what the next press will do. That is
      # `#armed_attachment_label`'s rule -- the verb goes first so
      # truncation eats the name rather than the question -- extended by
      # the one clause this sentence has that that one does not.
      def armed_archive_label(title : String, max_w : Int32) : String
        font = @settings.font_size
        whole = %(Archive "#{title}"? older versions are dropped)
        return whole if measure_text(whole, font) <= max_w
        Footer.truncate_keeping(%(Archive "), title, %("?), max_w) do |s|
          measure_text(s, font)
        end
      end

      # The gesture. First dispatch arms, second archives.
      #
      # The refusals are `EditController#archive_selected`'s and are not
      # repeated here -- but the **arm** is refused for them too, so that
      # a row which cannot be archived never draws a question it would
      # then decline to answer. That asymmetry is the point: arming is
      # free and answering is not, so the cheap half is where a refusal
      # belongs.
      private def archive_selected! : Nil
        row = @tree.selected_row
        return unless row
        note = row.item
        return if note.archived?
        return if Burl::Archive.section?(note)
        unless @armed_archive == note.id
          @armed_archive = note.id
          return
        end
        disarm_archive!
        title = note.title
        begin
          dropped = @ctl.archive_selected
        rescue SQLite3::Exception
          refuse_write!("archive")
          return
        end
        return unless dropped
        @link_status = Footer.archived_note(title, dropped)
        @link_status_frame = @frame
        @tail_autosaver.edited
      end
    end
  end
end
