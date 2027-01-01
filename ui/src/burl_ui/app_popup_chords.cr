require "json"
require "./app"
require "./app_accept_menu_row"

module Burl
  module UI
    # The key shown at the right edge of a File menu row (#189, plan 285
    # REVIEW 1751): where it comes from, how a row draws it, and how the
    # manifest reports it. Split out of `app_draw.cr` and
    # `app_manifest_pickers.cr`, which are at their line limits.
    @[Part("window")]
    class App
      # The least space between a label and the chord at its row's right
      # edge.
      MENU_CHORD_GAP = 12

      # Draws one popup row's label, and its chord at the row's right
      # edge in the grey of a heading. The label gets what the chord
      # leaves of the row; a label that still does not fit is shortened
      # and recorded in `@menu_overflow`, as `#draw_popup_entries` always
      # has.
      private def draw_popup_label(menu : RaylibWidgets::PopupMenu, b : RaylibWidgets::PopupMenu::Bounds,
                                   entry : RaylibWidgets::PopupMenu::Entry, colour : Raylib::Color) : Nil
        # Only the File menu's rows carry a chord, and it shows only while
        # Alt is held (`#file_menu_chords_shown?`): the entry holds the key
        # either way, so releasing Alt needs no rebuilt row.
        chord = file_menu_chords_shown? ? entry.chord : nil
        chord_w = chord ? measure_text(chord, MENU_FONT_SIZE) : 0
        taken = chord ? chord_w + MENU_CHORD_GAP : 0
        drawn = Footer.truncate(entry.label, menu.width - MENU_LABEL_PAD - 1 - taken) { |s| measure_text(s, MENU_FONT_SIZE) }
        @menu_overflow << entry.label unless drawn == entry.label
        draw_text(drawn, b.x + MENU_LABEL_PAD, b.y + 3, MENU_FONT_SIZE, colour)
        draw_text(chord, b.x + menu.width - 1 - MENU_LABEL_PAD - chord_w, b.y + 3, MENU_FONT_SIZE, Chrome.text) if chord
        entry.note.try { |note| draw_popup_note(menu, b, note) }
      end

      # Each File menu row the keymap binds, as `label=chord`, in drawn
      # order, while they are drawn: none without Alt held. A golden shows
      # the chords are drawn; this says which key each row names.
      private def manifest_menu_chords(j : JSON::Builder) : Nil
        j.field "menu_chords" do
          j.array do
            next unless file_menu_chords_shown?
            @file_menu.entries.each { |e| e.chord.try { |c| j.string "#{e.label}=#{c}" } }
          end
        end
      end

      # Each File menu row that has a line under its label, as
      # `label=line`, in drawn order, while the menu is open (REVIEW 3101).
      private def manifest_menu_notes(j : JSON::Builder) : Nil
        j.field "menu_notes" do
          j.array do
            next unless @mode == Mode::FileMenu
            @file_menu.entries.each { |e| e.note.try { |n| j.string "#{e.label}=#{n}" } }
          end
        end
      end
    end
  end
end
