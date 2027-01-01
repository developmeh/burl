require "./app"

module Burl
  module UI
    # Leaving the guidance editor when something else wants the window, and
    # keeping its text when no leave can write it (plan 285,
    # GUIDEHIDESTRAND). `app_guidance.cr` opens the box and writes it.
    @[Part("window")]
    class App
      # True when the guidance editor is not open, or has just been left;
      # false when the leave was refused, and then the caller does nothing
      # (plan 285, GUIDEHIDESTRAND). Asked by everything that would take
      # the window somewhere else while the box is being edited -- `[ hide ]`,
      # a click-away, a dropped file, an arriving link, opening another
      # notebook -- so the text is written first or stays, with its line,
      # and is never left behind in a buffer nothing will write.
      #
      # **An arrival is not the person leaving again** (burl-coordinator,
      # 2026-10-31). After a from-home refusal the next leave drops the
      # text, as that line says, and only the person's own leave -- Escape,
      # `[ hide ]`, a press -- may make that choice. A dropped file, a link
      # or a notebook switch (`arrival: true`) keeps the text in the
      # recovered folder instead, then goes ahead.
      def guidance_editor_left?(arrival : Bool = false) : Bool
        return true unless @mode == Mode::EditGuidance
        if arrival && @guidance_write_failed == GUIDANCE_NOT_SAVED_FROM_HOME
          keep_unwritable_guidance!(Recovered::Why::FromHome)
          return true
        end
        leave_guidance_editor!
        @mode != Mode::EditGuidance
      end

      # A press while the box is being edited, when it is the box's to
      # take rather than the editor's: true when it was taken. The real
      # press in `#update_edit_guidance` and the `guidance-press:x:y` step
      # both come here, so a scenario reaches what a real press does in
      # this mode;
      # a scripted `click:` goes straight to `#handle_click` and never
      # did.
      private def guidance_editor_press?(mx : Int32, my : Int32) : Bool
        # **The CONTEXT column's `[ hide ]`, and only that row.** This
        # mode once read no press at all, so on a real display the
        # button did nothing while the box was being edited; a scripted
        # `toggle-guidance-box` dispatches by name and never came
        # through here, which is why no scenario could see it. The
        # section's other rows jump to an ancestor, which changes the
        # selection, and `#write_guidance!` writes to whichever note is
        # selected -- so a jump here would save this text under another
        # note. The click-away below leaves first, and acts on the press
        # only when the leave went.
        if guidance_context_row_at(mx, my) == guidance_button_row
          toggle_guidance_box!
          return true
        end
        # A press anywhere outside the box saves, leaves, and then does
        # what was clicked (Paul, 2026-09-24, G2): what a press outside
        # the body does while a note is being edited. The box's own bar
        # is in the gutter, outside the box, and its press is a scroll.
        return false if guidance_at?(mx, my) || on_guidance_scrollbar?(mx, my)
        # **A refused leave takes the press and does nothing with it**
        # (plan 285, GUIDEHIDESTRAND). The mode is still EditGuidance and
        # the box says why; a tree row or a CONTEXT link would move the
        # selection under it, and a press on the body would drop the text
        # into EditBody.
        return true unless guidance_editor_left?
        handle_click(mx, my)
        true
      end

      # The box's text when no leave can write it: its note is gone or
      # archived, or it is a fork's guidance from home and an arrival is
      # taking the window. To the clipboard and the recovered folder, with
      # the footer saying where, as `#keep_refused_buffer!` keeps an
      # archived note's body (plan 285, GUIDEHIDESTRAND).
      #
      # **Nothing typed, nothing kept** (burl-support H1, on burl-ff's R1
      # for the body): text unchanged since the box opened, or empty, is
      # not the person's typing, so the clipboard is theirs and is left
      # alone, no file is written, and an archived note's footer says only
      # the refusal.
      #
      # The editor is left here as well, so a Ctrl+S that keeps does not
      # leave the box open to keep the same text again (burl-support L1).
      private def keep_unwritable_guidance!(why : Recovered::Why, close : Bool = true) : Nil
        text = @guidance_editor.text
        title = @guidance_note_title
        if close
          close_guidance_editor!
        else
          mark_guidance_kept_at_quit!
        end
        if text.strip.empty? || text.rstrip == @guidance_opened_text.rstrip
          say_refusal!(Footer.archived_refused("save guidance", title)) if why.archived?
          return
        end
        RaylibWidgets::Clipboard.write(text)
        kept = Recovered.write!(@db.path, [Recovered::Entry.new(%(The guidance being edited on "#{title}"), text)],
          why: why, archived_title: title)
        folder = kept && Recovered.dir_for_footer
        line = case why
               when .deleted?   then Footer.deleted_unsaved(title, folder)
               when .from_home? then Footer.from_home_unsaved(folder)
               else                  Footer.archived_unsaved(title, folder)
               end
        say_refusal!(line)
        @guidance_kept_frame = @frame
      end

      # The frame a keep last said where the text went. An arrival that
      # kept the text and then reports its own outcome in the same frame
      # would put its line over this one, and nothing on screen would say
      # where the text is (GUIDEHIDESTRAND residual J1). So the arrival's
      # line gives way in that frame, through `#guidance_kept_this_frame?`.
      @guidance_kept_frame = -1

      private def guidance_kept_this_frame? : Bool
        @guidance_kept_frame == @frame
      end

      # Asked first on every frame of the box being edited (burl-support
      # H2). Another program deleting the box's note clamps the tree's
      # selection onto the next row, and the box, drawn for the selection,
      # vanished while the mode went on editing it. So the editor leaves at
      # once, through the write to its own note or, with that note gone,
      # the keep. True when it left.
      #
      # As an arrival, because another program moving the selection is not
      # the person leaving: over a from-home line a plain leave would drop
      # the text, and this keeps it (burl-support K1).
      private def left_moved_guidance_box? : Bool
        return false unless sid = @guidance_note_sid
        return false if @tree.selected_row.try(&.item.stable_id) == sid
        guidance_editor_left?(arrival: true)
      end
    end
  end
end
