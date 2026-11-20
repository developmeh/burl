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
    # ## The sentence, and the number that is NOT in it
    #
    # The question is `Archive "Foo"? it becomes read-only`, and it names
    # the consequence rather than the verb because that consequence is
    # the whole reason the step exists: archiving **reparents** the note
    # into `Archive` and makes it refuse edit, rename, and every move but
    # back out. That state persists until somebody moves it back, and it
    # arrives from one click on a row one place from `Delete`.
    #
    # ## What this comment used to say, and the shape of being wrong
    #
    # Both the question and the footer used to carry a **count of
    # versions dropped**, on the premise that `Archive.archive!` ends in
    # `Merkle#squash_note!` and archiving therefore costs history. A
    # great deal was built on that premise and all of it was sound:
    #
    # - a count *before* the fact was priced honestly and rejected --
    #   `Merkle::REACHABLE_CTE` without the DELETE measured **0.212s
    #   warm** on a 28.2 MB store (25,137 objects, 29,539 edges), about
    #   thirteen frames of a 60fps budget on the UI thread
    # - a count *after* was taken instead, free, from the value
    #   `#squash_note!` already returns -- and argued to be better than
    #   the prediction it replaced, since a predicted count describes a
    #   store the squash is about to change
    # - the zero case was reasoned about and given an affirmative
    #   sentence rather than a bare `0`, because a suspiciously round
    #   number at the moment of an action reads as a failure to check
    # - a spec asserted both branches and was mutation-verified
    #
    # The premise was false. `#squash_note!` deletes
    # `<this note> AND hash NOT IN reachable`; `Merkle#gc!` deletes
    # `hash NOT IN reachable`, the same CTE with no filter, and
    # `Database#compact!` calls it behind `App#save_or_compact!` on the
    # app's own schedule. The squash is a **strict subset** of collection
    # that happens anyway. Archiving costs no version that was not
    # already going.
    #
    # So the number was true, correctly measured, carefully presented,
    # well tested -- and attributed a loss to the gesture that the
    # gesture does not cause, **in the one place a person is watching**.
    # A figure shown at the moment of an action reads as that action's
    # price.
    #
    # It is kept written down because none of the rigour above could
    # have caught it. Every check ran downstream of the premise, and a
    # premise is the one thing a test built on it cannot question. What
    # would have caught it is reading `gc!` -- eight lines, one file
    # over, and nobody opened it.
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
      # Resolved against the tree's notes (`@tree.items`, every note it
      # holds) rather than against its rows, deliberately: the row list is
      # the scrolled window and the arm survives scrolling out of it, so
      # looking the id up in the rows would report "nothing armed" for
      # precisely the frame the field was added to describe. Not against
      # `Notes` either: the manifest asks this after the database has
      # closed, where a read opens a new connection and raises while the
      # notebook is away (plan 430's audit; archive-away-armed).
      def armed_archive_title : String
        id = @armed_archive
        return "" unless id
        @tree.items.find { |note| note.id == id }.try(&.title) || ""
      end

      def armed_archive?(note : Burl::Note) : Bool
        @armed_archive == note.id
      end

      # How much width an armed row's question has: everything from the
      # title pen to the right edge of the tree pane, which is
      # `app_dictionary.cr`'s idiom for the same question. With note ids
      # on it stops where the row's title is cut, 8 px before the id, so
      # the question is shortened rather than clipped mid-word (#354).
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
        font_size = @settings.font_size
        right = note_id_pen_x(row, font_size).try { |x| x - NOTE_ID_GAP } ||
                (PANEL_X + @panel_w).to_f32
        (right - title_pen_x(row, font_size)).round.to_i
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
        whole = %(Archive "#{title}"? it becomes read-only)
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
        rescue ex : SQLite3::Exception
          refuse_write!("archive", cause: ex)
          return
        end
        return unless dropped
        # Replaces an earlier "could not archive", so this site needs no
        # `#retract_refusal!`.
        say_status!(Footer.archived_note(title))
        @tail_autosaver.edited
      end
    end
  end
end
