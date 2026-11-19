require "./app"
require "./composition"
require "./frame_stats"

module Burl
  module UI
    # The composition view (plan 186, REVIEW 1532 RV4; Paul: Q3 "Approved
    # as drawn", Q4 "This session only; binding none removes for good").
    #
    # A floating panel, `Mode::Composition`, under the frame view: one row
    # per (region, shader) the last redraw painted or that is switched off,
    # with whether it moves, its last and 10 s average cost, and a switch.
    # "all on" switches every row. While it is open, each switched-on
    # region is outlined, padded so a 1-2 px rule can be seen, and tagged
    # with its last cost. The panel covers the outlines where they overlap.
    #
    # Opened by the frame view's "details" or the `composition-view`
    # action. It leaves by `"escape"` or a click outside, like the bell.
    # Before `ShaderFeature::ENABLED` flips, nothing decorates, so it says
    # so in one line.
    #
    # Times are UI-thread time from the gate's records. GPU time is not
    # measured, and the panel says so.
    class App
      COMP_W           = 436
      COMP_Y           = 150
      COMP_PAD         =  12
      COMP_ROW_H       =  24
      COMP_HEAD_H      =  50
      COMP_FOOT_H      =  56
      COMP_TEXT        =  12
      COMP_SMALL       =  11
      COMP_BOX         =  12
      COMP_OUTLINE     =   2
      COMP_OUTLINE_PAD =   4

      # Set only by the `composition-fixture` script step, so a render
      # scenario photographs RV4's rows: nothing decorates before the flip.
      @composition_fixture : CompositionStats? = nil
      # The last whole frame's regions, the manifest RV4 outlines from. Taken
      # only while the view is open (`#clear_drawn_regions`), so the frames
      # before it pay nothing; its first frame has none and outlines nothing.
      @composition_regions = [] of Regions::Region

      def snapshot_composition_regions! : Nil
        @composition_regions = frame_regions if @mode == Mode::Composition
      end

      # Nil before the flip, when nothing decorates and the panel says so.
      private def composition_stats : CompositionStats?
        if fixture = @composition_fixture
          return fixture
        end
        return nil unless ShaderFeature::ENABLED
        drawn = nil.as(Float64?)
        @frame_ring.each { |entry| drawn = entry.draw_ms if entry.drawn }
        forced = FrameStats.from(@frame_ring).try(&.forced_per_s) || 0.0
        CompositionStats.from(@animation_gate.composition, @animation_gate.last_draws, drawn, forced)
      end

      def composition_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        x = @body_pane_x + @body_pane_width - FRAME_VIEW_MARGIN - COMP_W
        rows = composition_stats.try(&.rows.size)
        h = rows ? COMP_HEAD_H + rows * COMP_ROW_H + COMP_FOOT_H : COMP_HEAD_H
        left = {x, @body_pane_x}.max
        {left, COMP_Y, COMP_W, h}
      end

      # Column x offsets inside the panel, as RV4 draws them.
      private def comp_cols(x : Int32) : {Int32, Int32, Int32, Int32, Int32, Int32}
        {x + COMP_PAD, x + 130, x + 196, x + 300, x + 368, x + COMP_W - COMP_PAD - COMP_BOX}
      end

      private def draw_composition_panel : Nil
        stats = composition_stats
        draw_composition_outlines(stats) if stats
        x, y, w, h = composition_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        record_thin_outline("panel.composition.border", x, y, w, h)
        draw_text_at("Decoration in this frame", (x + COMP_PAD).to_f32, y + 10, COMP_TEXT + 1,
          Chrome.text, Fonts::Face::Bold)
        unless stats
          draw_text_at("No decoration runs: shaders are off in this build.",
            (x + COMP_PAD).to_f32, y + 30, COMP_TEXT, Chrome.hint)
          return
        end
        c_region, c_shader, c_moves, c_last, c_avg, c_on = comp_cols(x)
        all_x = c_on
        draw_text_at("all on", (all_x - 44).to_f32, y + 10, COMP_TEXT, Chrome.text)
        draw_comp_box(all_x, y + 10, @animation_gate.composition.all_on? && !stats.rows.empty?)
        head_y = y + 32
        {"region" => c_region, "shader" => c_shader, "moves" => c_moves,
         "last ms" => c_last, "avg 10 s" => c_avg, "on" => c_on}.each do |label, cx|
          draw_text_at(label, cx.to_f32, head_y, COMP_SMALL, Chrome.hint)
        end
        stats.rows.each_with_index do |row, i|
          ry = y + COMP_HEAD_H + i * COMP_ROW_H + 4
          ink = row.on ? Chrome.text : Chrome.hint
          draw_text_at(row.region, c_region.to_f32, ry, COMP_TEXT, ink)
          draw_text_at(row.shader, c_shader.to_f32, ry, COMP_TEXT, ink)
          draw_text_at(row.moves ? "yes" : "no", c_moves.to_f32, ry, COMP_TEXT, ink)
          draw_text_at(row.last_ms.try { |v| "%.2f" % v } || "-", c_last.to_f32, ry, COMP_TEXT, ink)
          draw_text_at(row.avg_ms.try { |v| "%.2f" % v } || "-", c_avg.to_f32, ry, COMP_TEXT, ink)
          draw_comp_box(c_on, ry, row.on)
        end
        foot_y = y + COMP_HEAD_H + stats.rows.size * COMP_ROW_H + 8
        Raylib.draw_rectangle(x + 6, foot_y - 4, w - 12, 1, Chrome.rule)
        draw_text_at(stats.total_line, (x + COMP_PAD).to_f32, foot_y + 4, COMP_TEXT, Chrome.text)
        draw_text_at("UI-thread time; GPU time is not measured", (x + COMP_PAD).to_f32, foot_y + 24,
          COMP_SMALL, Chrome.hint)
      end

      # A switch: filled when on, an outline when off.
      private def draw_comp_box(x : Int32, y : Int32, on : Bool) : Nil
        if on
          Raylib.draw_rectangle(x, y, COMP_BOX, COMP_BOX, Chrome.text)
        else
          draw_thin_outline(x, y, COMP_BOX, COMP_BOX, Chrome.text)
        end
      end

      # Each switched-on row's region, outlined and tagged with its last
      # cost. A region's rectangles are the last frame's manifest, padded
      # out to at least `COMP_OUTLINE_PAD` each side, so a 1 px rule is
      # visible. A row that carries its painted cells (`Row#rects`: the
      # tree's icons, which the gate records per cell while this view is
      # open) is outlined at those, not at the region of its name -- for
      # the tree, that region is the whole pane. The fixture carries cells
      # the same way, so a golden photographs the live geometry.
      private def draw_composition_outlines(stats : CompositionStats) : Nil
        stats.rows.each do |row|
          next unless row.on
          rects = composition_rects(row)
          rects.each do |(rx, ry, rw, rh)|
            ox, oy = rx - COMP_OUTLINE_PAD, ry - COMP_OUTLINE_PAD
            ow, oh = rw + 2 * COMP_OUTLINE_PAD, rh + 2 * COMP_OUTLINE_PAD
            COMP_OUTLINE.times do |t|
              draw_thin_outline(ox + t, oy + t, ow - 2 * t, oh - 2 * t, Palette.link)
              record_thin_outline("panel.composition.outline", ox + t, oy + t, ow - 2 * t, oh - 2 * t)
            end
          end
          next unless (first = rects.first?) && (last = row.last_ms)
          tag = "%.2f ms" % last
          tw = measure_text(tag, COMP_SMALL) + 8
          tx, ty = composition_tag_at(first, tw)
          Raylib.draw_rectangle(tx, ty, tw, COMP_TAG_H, Palette.link)
          record_region("panel.composition.tag", tx, ty, tw, COMP_TAG_H)
          draw_text_at(tag, (tx + 4).to_f32, ty + 2, COMP_SMALL, Palette.background)
        end
      end

      COMP_TAG_H = 16

      # Where a cost tag goes: right of the region's first rectangle, beside
      # its middle (or 140 px down a tall one). Kept inside the window: a
      # region that reaches the right edge -- `footer.rule` spans it -- has
      # its tag pulled back in, and one that would land on the footer sits
      # above the outline instead.
      def composition_tag_at(rect : {Int32, Int32, Int32, Int32}, tw : Int32) : {Int32, Int32}
        x, y, w, h = rect
        tx = {x + w + COMP_OUTLINE_PAD + 4, @window_w - tw}.min
        ty = y + {h // 2, 140}.min
        ty = y - COMP_OUTLINE_PAD - COMP_TAG_H - 2 if ty + COMP_TAG_H > @window_h - FOOTER_H
        { {tx, 0}.max, {ty, 0}.max }
      end

      # Where a row is outlined: the cells it painted, else the last frame's
      # regions of its name. Not the tree's: its icons are cells in the
      # `tree` pane, and the region named `tree` is the whole pane. On the
      # frame the view opens, the draws were made before cells were
      # collected, so an icon row has none and is outlined nowhere for that
      # frame rather than at the pane (burl-support2's re-read of RV4).
      def composition_rects(row : CompositionStats::Row) : Array(AnimationGate::Rect)
        return row.rects unless row.rects.empty?
        return [] of AnimationGate::Rect if row.region == "tree"
        @composition_regions.select(&.name.==(row.region)).map { |r| {r.x, r.y, r.w, r.h} }
      end

      private def update_composition : Nil
        return if dispatch_keys(Keys::Chain::CompositionCommit) { |row| fire!(row); true }
        return unless Raylib::MouseButton::Left.pressed?
        composition_click(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # A click outside closes the panel, as the bell's does. Inside, the
      # "all on" box and each row's box switch; nothing else takes a click.
      def composition_click(px : Int32, py : Int32) : Nil
        x, y, w, h = composition_panel_bounds
        unless px >= x && px < x + w && py >= y && py < y + h
          @actions["escape"].call
          return
        end
        stats = composition_stats || return
        log = @animation_gate.composition
        on_x = comp_cols(x)[5]
        return unless px >= on_x - 4 && px < on_x + COMP_BOX + 4
        if py >= y + 6 && py < y + 6 + COMP_BOX + 8
          log.all_on? ? stats.all_off!(log) : log.all_on!
          return
        end
        index = (py - y - COMP_HEAD_H) // COMP_ROW_H
        return if index < 0
        if row = stats.rows[index]?
          log.toggle!(row.region, row.shader)
        end
      end

      # The tree icon's shader, or nil while its row is switched off here
      # (`#paint_slot` then leaves the cell empty, as for an untrusted one).
      def tree_icon_shader(name : String) : Raylib::Shader?
        @animation_gate.composition.muted?("tree", name) ? nil : icon_shader(name)
      end

      # `composition-fixture`, a script step: RV4's rows and the tree
      # icons' cells, so a scenario photographs the panel after the flip.
      def load_composition_fixture! : Nil
        rows = [
          CompositionStats::Row.new("tree", "diamond", true, 0.31, 0.30, true,
            [{8, 10, 14, 18}, {8, 54, 14, 18}, {8, 120, 14, 18}]),
          CompositionStats::Row.new("context.rule", "inkpool", true, 0.27, 0.27, true),
          CompositionStats::Row.new("divider", "grain", false, 0.04, 0.04, true),
          CompositionStats::Row.new("footer.rule", "grain", false, 0.04, 0.05, true),
        ]
        @composition_fixture = CompositionStats.new(rows, 0.66, 4.1, 15.0)
      end
    end
  end
end
