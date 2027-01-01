require "./app"
require "./bind_reach"
require "./edge_band"
require "./ground"
require "./starter_shaders"

module Burl
  module UI
    # The bind panel's reach row (plan 1857 G5; REVIEW 2053 item 3 B, the
    # frame g5-reach-slider): "reach", a slider from 0 at the left to 96 at
    # the right with a tick at the shader's own reach, and the number. It
    # sits after the list, before the "current:" line, for the regions that
    # reach: the four layout edges and a floating panel. Left and Right step
    # it, a press or a drag on the track sets it, and Bind stores it.
    #
    # The slider opens at the binding's own reach when the selection is the
    # shader the region is bound to, and at the selected shader's own reach
    # otherwise. Moving it previews on the edge at once (`#reach_for`).
    @[Part("window")]
    class App
      # The value Left, Right or the mouse moved the slider to, and the pick
      # and selection it was moved on. Any other pick or selection opens the
      # slider afresh, so moving the selection resets it.
      @bind_reach_moved : Int32? = nil
      @bind_reach_moved_for : {String?, Int32} = {nil, -1}
      @bind_reach_dragging = false

      BIND_REACH_LABEL   = "reach"
      BIND_REACH_TRACK_X =  66
      BIND_REACH_LABEL_X = 278

      # The selected row's shader, the file's or a starter; nil on "none"
      # and on "+ new shader".
      private def bind_reach_shader : String?
        bind_selected_starter || bind_selected_shader
      end

      def bind_reach : BindReach
        name = bind_reach_shader || return BindReach.new(0)
        own = ShaderPragmas.reach(@shader_sources[name]? || StarterShaders::ALL[name]?)
        moved = @bind_reach_moved if @bind_reach_moved_for == {@decorate_picked, @bind_selected}
        BindReach.new(own, moved || bind_reach_stored(name))
      end

      # The binding's own reach, when `name` is what the pick is bound to.
      private def bind_reach_stored(name : String) : Int32?
        region = @decorate_picked || return
        refresh_edge_bindings!
        @edge_reaches[region]? if @edge_bindings[region]? == name
      end

      # Whether the slider previews on the edge `region`: the pick is the
      # binding that edge would take. Another edge bound to the same shader
      # keeps its own reach, which `#bind_preview_for` cannot tell apart.
      private def bind_reach_previews?(region : String) : Bool
        picked = @decorate_picked || return false
        EdgeBand.binding_region_for(@edge_bindings.merge({picked => ""}), region) == picked
      end

      # Whether the panel shows the row: a pick that reaches, with a shader
      # selected. "none" and "+ new shader" have no row, and the panel is
      # 22 px shorter while either is selected (REVIEW 2053, the reach slider
      # review, item 2: Paul, 2026-12-03).
      def bind_reach_row? : Bool
        region = @decorate_picked || return false
        return false unless bind_reach_shader
        EdgeBand::LAYOUT_REACH_EDGES.includes?(region) || Ground.panel?(region) ||
          !Ground.panel_of_border(region).nil?
      end

      private def set_bind_reach!(value : Int32) : Nil
        @bind_reach_moved = value
        @bind_reach_moved_for = {@decorate_picked, @bind_selected}
      end

      # Left (-1) and Right (+1). A grayed slider does not move.
      def bind_reach_step!(delta : Int32) : Nil
        return unless @mode == Mode::DecorateBind && bind_reach_row?
        reach = bind_reach
        set_bind_reach!(reach.step(delta).value) if reach.live?
      end

      # The row's top, after "none", the file's shaders, the starters with
      # their label, and "+ new shader".
      private def bind_reach_row_y(y : Int32) : Int32
        rows = @bind_rows.size + (@bind_starters.empty? ? 0 : @bind_starters.size + 1)
        rows += 1 if bind_has_shaders?
        y + 56 + rows * BIND_ROW_H
      end

      # A press on the row's track sets the value and starts a drag. True
      # when the press was the row's.
      private def bind_reach_press!(mx : Int32, my : Int32) : Bool
        return false unless bind_reach_row?
        x, y, w, _ = bind_panel_bounds
        ry = bind_reach_row_y(y)
        return false unless my >= ry && my < ry + BIND_ROW_H && mx >= x + 8 && mx < x + w - 8
        reach = bind_reach
        if reach.live?
          set_bind_reach!(BindReach.value_at(mx - (x + BIND_REACH_TRACK_X), BindReach::TRACK_W))
          @bind_reach_dragging = true
        end
        true
      end

      # The drag, once a frame while the button is held.
      private def update_bind_reach_drag : Nil
        return unless @bind_reach_dragging
        unless Raylib::MouseButton::Left.down?
          @bind_reach_dragging = false
          return
        end
        x, _, _, _ = bind_panel_bounds
        set_bind_reach!(BindReach.value_at(Raylib.get_mouse_x - (x + BIND_REACH_TRACK_X), BindReach::TRACK_W))
      end

      # The row as g5-reach-slider draws it: the track 4 px tall at y + 9,
      # filled in the selection's blue up to the value; a tick above it at
      # the shader's own reach; a 10 by 16 knob centered on the value; the
      # number at x + 278. Grayed, for a shader with no reach line, the knob
      # sits at 0 under a wash of the panel's background, with no tick, and
      # the hint is written along the track in place of the number (the
      # reach slider review on 2053, item 1: Paul, 2026-12-03).
      private def draw_bind_reach_row(x : Int32, ry : Int32) : Nil
        draw_text(BIND_REACH_LABEL, x + 16, ry + 4, 14, Palette.text)
        reach = bind_reach
        tx = x + BIND_REACH_TRACK_X
        vx = tx + BindReach::TRACK_W * reach.value // ShaderPragmas::REACH_MAX
        Raylib.draw_rectangle(tx, ry + 9, BindReach::TRACK_W, 4, Chrome.rule)
        Raylib.draw_rectangle(tx, ry + 9, vx - tx, 4, Chrome.accent) if vx > tx
        if reach.live?
          ox = tx + BindReach::TRACK_W * reach.own // ShaderPragmas::REACH_MAX
          Raylib.draw_rectangle(ox, ry + 2, 1, 5, Chrome.hint)
        end
        Raylib.draw_rectangle(vx - 5, ry + 3, 10, 16, Chrome.border)
        Raylib.draw_rectangle(vx - 4, ry + 4, 8, 14, Chrome.rule)
        if label = reach.label
          draw_text(label, x + BIND_REACH_LABEL_X, ry + 4, 14, Palette.text)
          return
        end
        bg = Palette.background
        Raylib.draw_rectangle(x + 60, ry, 292, BIND_ROW_H, Raylib::Color.new(r: bg.r, g: bg.g, b: bg.b, a: 153_u8))
        if name = bind_reach_shader
          draw_text(BindReach.hint(name), tx + 10, ry + 7, 11, Palette.muted)
        end
      end

      # The manifest's line for the row: "64 own 64" when live, "0 grayed:
      # <hint>" when not, and "none" with no row.
      private def bind_reach_manifest : String
        return "none" unless @mode == Mode::DecorateBind && bind_reach_row?
        name = bind_reach_shader || return "none"
        reach = bind_reach
        reach.live? ? "#{reach.value} own #{reach.own}" : "0 grayed: #{BindReach.hint(name)}"
      end
    end
  end
end
