require "./app"
require "./path_row"

module Burl
  module UI
    # The row above the open note that names its whole path (DESK-TREENAV,
    # plan 285, note 1675; Paul, 2026-11-22: "Every note, as ticked"). It
    # sits at the top of the middle column, one `ROW_HEIGHT` tall, and
    # everything the column draws starts that much lower while it shows:
    # `#path_row_h` is one more term where `#note_find_inset` already is
    # (`#guidance_section_top`, `#body_visible_rows`, the tasks header and
    # the rich-text toolbar), which is the whole of the offset.
    #
    # What it shows and when: the open note's ancestors, root first, each a
    # link that selects that note, and the note itself last, dimmed and not a
    # link, so a root note shows just its own title and the row is never
    # empty. It shows wherever the pane draws a note's body, in every mode,
    # and not on a reference, the Updates view or an empty pane (the same
    # predicate `app_manifest.cr`'s `body` region uses). Ctrl+F's bar takes
    # the same strip while it is open, so the row gives way to it and the
    # two never share the top.
    class App
      PATH_ROW_H         = ROW_HEIGHT
      PATH_ROW_TEXT_SIZE = 14
      PATH_ROW_PAD       =  6

      @path_row_cache : {Int64, Int32, Array(PathRow::Part)}? = nil
      # A text measurer to use instead of the font's, set only by a spec:
      # a headless `App` has no font atlas, so every width measures 0 and
      # no click could land on a piece.
      @path_row_measure : Proc(String, Int32)? = nil

      def path_row_shown? : Bool
        !@body_note_id.nil? && @shown.nil? && !updates_shown? && !to_accept_page_shown? && !note_find_open?
      end

      # Pixels the column's contents are moved down by, 0 when no row shows.
      def path_row_h : Int32
        path_row_shown? ? PATH_ROW_H : 0
      end

      # The same in rows, for `#body_visible_rows`.
      def path_row_rows : Int32
        path_row_shown? ? 1 : 0
      end

      # The open note's chain, root first and itself last. Read from the
      # database only when the note or the tree's items change
      # (`TreeView#revision`), not every frame.
      private def path_row_parts : Array(PathRow::Part)
        id = @body_note_id || return [] of PathRow::Part
        if cache = @path_row_cache
          return cache[2] if cache[0] == id && cache[1] == @tree.revision
        end
        parts = @notes.ancestors(id).map { |n| PathRow::Part.new(n.id, n.title) }
        @path_row_cache = {id, @tree.revision, parts}
        parts
      end

      # The heading's titles, root first, for the manifest; none while it
      # is not shown. The chain the last frame drew, never a query: the
      # manifest is written after the database has closed
      # (`ManifestReadError`), and an edit moves `TreeView#revision` past
      # the cache's, so `#path_row_parts` would read again.
      private def path_row_titles : Array(String)
        return [] of String unless path_row_shown?
        cache = @path_row_cache || return [] of String
        cache[0] == @body_note_id ? cache[2].map(&.title) : [] of String
      end

      private def path_row_segs : Array(PathRow::Seg)
        measure = @path_row_measure || ->(s : String) { measure_text(s, PATH_ROW_TEXT_SIZE) }
        PathRow.layout(path_row_parts, @body_pane_width - 2 * PATH_ROW_PAD, measure)
      end

      def draw_path_row : Nil
        return unless path_row_shown?
        x0 = @body_pane_x + PATH_ROW_PAD
        y = (PATH_ROW_H - PATH_ROW_TEXT_SIZE) // 2
        record_region("body.path", @body_pane_x, 0, @body_pane_width, PATH_ROW_H)
        Raylib.draw_rectangle(@body_pane_x, PATH_ROW_H - 1, @body_pane_width, 1, Chrome.rule)
        segs = path_row_segs
        segs.each_with_index do |seg, i|
          draw_text(PathRow::SEPARATOR, x0 + seg.x - measure_text(PathRow::SEPARATOR, PATH_ROW_TEXT_SIZE), y,
            PATH_ROW_TEXT_SIZE, Chrome.hint) if i > 0
          color = seg.link ? Palette.link : (i == segs.size - 1 ? Chrome.ink : Chrome.hint)
          draw_text(seg.text, x0 + seg.x, y, PATH_ROW_TEXT_SIZE, color)
        end
      end

      # The press is on the row: inside the pane's width and the row's
      # height, while it shows. A real press asks this in `#update_tree`: the
      # row is above `#in_body_pane?`'s top, so without it
      # `PressRoute.tree_press` hands the press to the tree, which drops it,
      # while a scripted `click:` reaches `#handle_click` directly and passes
      # either way (measured on a real display, 2026-11-23).
      def path_row_hit?(px : Int32, py : Int32) : Bool
        path_row_shown? && py >= 0 && py < PATH_ROW_H &&
          px >= @body_pane_x && px < @body_pane_x + @body_pane_width
      end

      # A press on the row. An ancestor selects that note (revealing it, as a
      # find hit does); the note itself and the gaps do nothing. True for any
      # press on the row, so nothing underneath answers it too.
      def path_row_click(px : Int32, py : Int32) : Bool
        return false unless path_row_hit?(px, py)
        if id = PathRow.hit(path_row_segs, px - @body_pane_x - PATH_ROW_PAD)
          @tree.reveal(id)
        end
        true
      end

      # The row and the footer's targets (the recipe bar and panel with them)
      # as one question, for `#handle_click`'s branch count: the row is at the
      # top, they are at the bottom, so neither can hide the other.
      private def pane_chrome_clicked!(px : Int32, py : Int32) : Bool
        path_row_click(px, py) || click_link_search?(px, py) || click_empty_recent?(px, py) || click_get_any?(px, py) ||
          footer_or_run_clicked!(px, py)
      end
    end
  end
end
