require "./shader_pragmas"

module Burl
  module UI
    # The bind panel's reach slider as a value (plan 1857 G5; REVIEW 2053
    # item 3 B, a slider with the number beside it, and item 4, grayed at 0
    # for a shader with no reach line). Raylib-free, so `bind_reach_spec.cr`
    # holds the clamp, the step and the grayed state without a window.
    #
    # `own` is the selected shader's `// burl: reach N`, and `chosen` the
    # binding's `decor.reach.<region>` when the selection is the shader the
    # region is bound to. A shader that declares no reach is never given
    # one: the slider sits at 0 and does not move.
    struct BindReach
      # 200 px of track for 0..96, as the approved frame draws it.
      TRACK_W = 200

      getter own : Int32
      getter value : Int32

      def initialize(@own : Int32, chosen : Int32? = nil)
        @value = live? ? (chosen || @own).clamp(0, ShaderPragmas::REACH_MAX) : 0
      end

      def live? : Bool
        @own > 0
      end

      # One step of Left (-1) or Right (+1).
      def step(delta : Int32) : BindReach
        at(@value + delta)
      end

      def at(value : Int32) : BindReach
        BindReach.new(@own, value)
      end

      # What Bind stores: nil when the value is the shader's own, so the
      # binding follows a later edit to the shader's reach line.
      def chosen : Int32?
        return nil unless live? && @value != @own
        @value
      end

      def label : String?
        "#{@value} px" if live?
      end

      # The grayed slider's words, for a shader that declares no reach.
      def self.hint(shader : String) : String
        "#{shader} sets no reach"
      end

      # The value a press or a drag `dx` px along a track `width` px long
      # means, clamped to the track's ends.
      def self.value_at(dx : Int32, width : Int32) : Int32
        (dx.clamp(0, width) * ShaderPragmas::REACH_MAX / width).round.to_i
      end
    end
  end
end
