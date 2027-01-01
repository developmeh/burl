require "./app"
require "./keymap"

module Burl
  module UI
    # The app's `Keys::KeyInput`: raylib's keys, with the app's own held-key
    # repeat. `@accel_down` decides what Accel is, so Cmd counts on macOS.
    class RaylibKeyInput
      include Keys::KeyInput

      def initialize(@repeat : Proc(Raylib::KeyboardKey, Bool), @accel : Proc(Bool),
                     @shift : Proc(Bool), @alt : Proc(Bool))
      end

      def pressed?(key : Keys::Key) : Bool
        Raylib::KeyboardKey.new(key.value).pressed?
      end

      def repeated?(key : Keys::Key) : Bool
        @repeat.call(Raylib::KeyboardKey.new(key.value))
      end

      def mods : Keys::Mods
        mods = Keys::Mods::None
        mods |= Keys::Mods::Accel if @accel.call
        mods |= Keys::Mods::Shift if @shift.call
        mods |= Keys::Mods::Alt if @alt.call
        mods
      end
    end

    @[Part("window")]
    class App
      @keymap = Keys::Keymap.default
      @key_input : Keys::KeyInput? = nil
      # Every row a chain took, in order, when set. The dispatch spec reads
      # it for the rows that call the text editor directly, which reach no
      # named action and so write nothing to `BURL_UI_ACTION_LOG`.
      @key_trace : Array(String)? = nil

      private def key_input : Keys::KeyInput
        @key_input ||= RaylibKeyInput.new(->(key : Raylib::KeyboardKey) { key_repeated?(key) },
          @accel_down, @shift_down, @alt_down)
      end

      # The live table: your own keys (`Settings#key_overrides`, ADR-0057
      # §2's first layer) over the default. Rows the layer cannot use are
      # ignored and stay in the file (`Keys::Layer.entries`).
      private def rebuild_keymap! : Nil
        @keymap = Keys::Keymap.effective(Keys::Keymap.default, @settings.key_overrides || {} of String => String)
      end

      # `Keymap#dispatch` for this frame's keys.
      private def dispatch_keys(chain : Keys::Chain, accept : Proc(Keys::Binding, Bool)? = nil,
                                & : Keys::Binding -> Bool) : Bool
        @keymap.dispatch(chain, key_input, accept) { |row| yield row }
      end

      # Runs a row's action, and records the row as one that ran. The action
      # table's observer clears a question result's tint before the action
      # runs (`#new_action_table`), so an action that sets a tint keeps it.
      private def fire!(row : Keys::Binding) : Nil
        with_action_input("key:#{row.chord.key}") do
          typed_action?(row.action) ? as_typed(history_action?(row.action)) { @actions[row.action].call } : @actions[row.action].call
        end
        @key_trace.try(&.<< row.action)
      end

      # Records a row whose code ran something other than an action: a
      # `direct-*` row, or a guard's own branch. A row that is taken and
      # runs nothing (a swallowed key, a guard that declines) is not
      # recorded, so the trace lists what a key did.
      #
      # It also clears a question result's tint, which lasts until the next
      # key that does anything. This is the rule the observer applies to an
      # action, here for a key that runs a method instead, so no key that
      # acts leaves the tint behind (plan 1501 slice 2c1).
      private def traced!(row : Keys::Binding) : Nil
        @key_trace.try(&.<< row.action)
        clear_asked_tint!
      end
    end
  end
end
