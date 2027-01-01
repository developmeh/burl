require "./app"
require "./footer"

module Burl
  module UI
    # Fork a note (plan 412, slice F1), as the frames on REVIEW 924 draw
    # it: *Fork...* on a note's right-click menu opens the file browser
    # with a box section above the folder list (`fork-dialog`), and Fork
    # writes the file, records it at home, and leaves the window on home
    # with the footer saying what was written (`fork-written`).
    #
    # The browser is the same panel every other "write a file here" verb
    # uses, so the name field, the folder list, the taken-name check and
    # the buttons are its own. This file adds only what the frame adds:
    # the boxes, their counts, the sentence naming the notes, and what
    # Fork does.
    @[Part("window")]
    class App
      FORK_ROW_H     =  26
      FORK_LABEL_H   =  18
      FORK_SUMMARY_H =  20
      FORK_LINE_H    =  18
      FORK_PANEL_W   = 560

      # The boxes, top to bottom, as the fork-dialog frame names them.
      # The first is always ticked and greyed: the note itself is the fork.
      FORK_BOX_LABELS = ["the note itself", "its children, every level", "notes it links to",
                         "notes that link to it", "home's guidance, read-only, for agents"]

      FORK_IMPORT_HINT = "Import it back later with File > Import from a copy."

      @fork_note_id : Int64? = nil
      @fork_choices = Burl::Fork::Choices.new
      @fork_candidates : Burl::Fork::Candidates? = nil
      @fork_selection : Burl::Fork::Selection? = nil
      @fork_left_out = [] of String

      # The context menu's *Fork...* row: the browser, for the selected
      # note, with the boxes as the dialog starts them.
      private def open_fork_dialog! : Nil
        return unless row = @tree.selected_row
        @fork_note_id = row.item.id
        @fork_choices = Burl::Fork::Choices.new
        @fork_candidates = Burl::Fork.candidates(@db, row.item.id)
        recount_fork!
        open_file_browser!(BrowsePurpose::Fork)
      end

      # Asked again on every box change, so the counts and the named notes
      # change before anything is written (F1's second AC).
      private def recount_fork! : Nil
        return unless id = @fork_note_id
        selection = Burl::Fork.choose(@db, id, @fork_choices)
        @fork_selection = selection
        @fork_left_out = Burl::Fork.left_out_links(@db, selection)
      rescue ex : Burl::Fork::Error
        # The note went while the dialog was open (another program, or an
        # agent). Said on the hint line, as a failed Fork is; Fork then
        # refuses with the same error.
        browse_failed!(ex.message)
      end

      private def fork_title : String
        title = @fork_selection.try(&.note.title) || ""
        %(Fork "#{title}")
      end

      # The proposed file name: the note's title, lowercased, with runs of
      # anything else turned into one hyphen ("Fork a note" ->
      # "fork-a-note", as the frame draws it).
      private def fork_stem : String
        title = @fork_selection.try(&.note.title) || "fork"
        stem = title.scrub.downcase.gsub(/[^a-z0-9]+/, "-").strip('-')
        stem.empty? ? "fork" : stem
      end

      # Home's guidance cannot be carried and the box asks for it, so Fork
      # is refused until the box is unticked (Paul, F1 review item 2,
      # "Refuse, with a line"; frame fork-dialog-guidance-refused).
      private def fork_refused? : Bool
        @fork_choices.guidance && !@fork_candidates.try(&.guidance_blocked).nil?
      end

      private def fork_hint : String?
        return nil unless @browse_purpose.fork?
        if fork_refused? && (why = @fork_candidates.try(&.guidance_blocked))
          return "Guidance blocked: #{why}."
        end
        FORK_IMPORT_HINT
      end

      private def fork_hint_error? : Bool
        @browse_purpose.fork? && fork_refused?
      end

      # The box section's height: a label, five rows, a rule, the summary,
      # the named notes and, when there are any, the left-out links.
      private def fork_section_h : Int32
        return 0 unless @browse_purpose.fork?
        h = FORK_LABEL_H + FORK_BOX_LABELS.size * FORK_ROW_H + FILE_BROWSER_PAD + FORK_SUMMARY_H + FORK_LINE_H
        h += FORK_LINE_H unless @fork_left_out.empty?
        h + FILE_BROWSER_PAD
      end

      # The count drawn at the right of each row, as the frame writes it.
      private def fork_row_count(index : Int32) : String
        candidates = @fork_candidates || return ""
        case index
        when 0 then "1 note"
        when 1 then notes_count(candidates.children)
        when 2 then notes_count(candidates.links_out)
        when 3 then notes_count(candidates.backlinks)
        else
          if candidates.guidance_blocked
            "blocked"
          elsif candidates.guidance_levels == 0
            "none"
          else
            "from #{candidates.guidance_levels} #{candidates.guidance_levels == 1 ? "level" : "levels"}"
          end
        end
      end

      private def notes_count(n : Int32) : String
        n == 1 ? "1 note" : "#{n} notes"
      end

      private def fork_box_on?(index : Int32) : Bool
        case index
        when 0 then true
        when 1 then @fork_choices.children
        when 2 then @fork_choices.links_out
        when 3 then @fork_choices.backlinks
        else        @fork_choices.guidance
        end
      end

      # The note itself always goes, so its box cannot be unticked.
      private def fork_box_locked?(index : Int32) : Bool
        index == 0
      end

      private def set_fork_box!(index : Int32, on : Bool) : Nil
        @fork_choices =
          case index
          when 1 then @fork_choices.copy_with(children: on)
          when 2 then @fork_choices.copy_with(links_out: on)
          when 3 then @fork_choices.copy_with(backlinks: on)
          when 4 then @fork_choices.copy_with(guidance: on)
          else        @fork_choices
          end
        recount_fork!
      end

      # "Fork a note, its 3 children, Roadmap, Identity and trust", cut
      # with an ellipsis when it does not fit the panel.
      private def fork_named_notes(width : Int32) : String
        selection = @fork_selection || return ""
        parts = [selection.note.title]
        below = selection.top.size - 1
        parts << (below == 1 ? "its child" : "its #{below} children") if below > 0
        parts.concat(selection.linked.map(&.title))
        fit_line(parts.join(", "), width)
      end

      private def fit_line(text : String, width : Int32) : String
        App.fit_line(text, width) { |shown| measure_text(shown, MENU_FONT_SIZE) }
      end

      # `text` cut to `width` with an ellipsis, where the block gives a text's
      # width.
      def self.fit_line(text : String, width : Int32, & : String -> Int32) : String
        return text if yield(text) <= width
        cut = text
        while cut.size > 1 && yield(cut + Footer::ELLIPSIS) > width
          cut = cut[0...-1]
        end
        cut.rstrip + Footer::ELLIPSIS
      end

      # Drawn between the title bar and the folder list.
      private def draw_fork_section : Nil
        return unless @browse_purpose.fork?
        x, y, w, _ = file_browser_bounds
        left = x + FILE_BROWSER_PAD
        right = x + w - FILE_BROWSER_PAD
        top = y + FILE_BROWSER_TITLE_H + browse_header_h
        draw_text("What goes in the fork", left, top + 2, MENU_FONT_SIZE, Palette.muted)
        row = top + FORK_LABEL_H
        FORK_BOX_LABELS.each_with_index do |label, i|
          locked = fork_box_locked?(i)
          on = fork_box_on?(i)
          box = Raylib::Rectangle.new(x: left.to_f32, y: (row + 5).to_f32, width: 16_f32, height: 16_f32)
          Raygui.lock if locked
          # `GuiCheckBox` toggles through the pointer and its return value
          # says nothing (`app_serve.cr`), so the change is read back.
          ticked = on
          Raygui.check_box(box, Pointer(LibC::Char).null, pointerof(ticked))
          Raygui.unlock if locked
          set_fork_box!(i, ticked) if !locked && ticked != on
          ink = locked ? Palette.muted : Chrome.ink
          draw_text(label, left + 24, row + 5, MENU_FONT_SIZE, ink)
          count = fork_row_count(i)
          draw_text(count, right - measure_text(count, MENU_FONT_SIZE), row + 5, MENU_FONT_SIZE, Palette.muted)
          row += FORK_ROW_H
        end
        row += FILE_BROWSER_PAD // 2
        draw_hrule(left, row, right - left, file_browser_border_color)
        row += FILE_BROWSER_PAD // 2
        count = @fork_selection.try(&.count) || 0
        draw_text("#{notes_count(count)} go#{count == 1 ? "es" : ""} in the fork:", left, row + 2, MENU_FONT_SIZE, Chrome.ink)
        row += FORK_SUMMARY_H
        draw_text(fork_named_notes(right - left), left, row, MENU_FONT_SIZE, Palette.muted)
        row += FORK_LINE_H
        unless @fork_left_out.empty?
          line = "Links to notes left out (#{@fork_left_out.join(", ")}) stay as text in the fork."
          draw_text(fit_line(line, right - left), left, row, MENU_FONT_SIZE, Palette.muted)
        end
      end

      # Fork: write the file, record it at home, and stay on home. The
      # footer's left side says what was written; its right side says
      # "forked", as an export says "exported" (fork-written, marks 1-2).
      # False when Fork is refused, so the panel stays open.
      private def fork_to!(path : String) : Bool
        return false if fork_refused?
        return false unless id = @fork_note_id
        result = Burl::Fork.write!(@db, id, path, @fork_choices)
        # Home's record is a committed write; the save puts it in the
        # file's tail too, before the footer's note is pinned to it.
        save_now!
        name = File.basename(path)
        say_status!(Footer.fork_written(name, result.note_count, result.bytes))
        note_written!(Footer.forked(name))
        @fork_note_id = nil
        true
      end
    end
  end
end
