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

      # `Keymap#dispatch` for this frame's keys.
      private def dispatch_keys(chain : Keys::Chain, & : Keys::Binding -> Bool) : Bool
        @keymap.dispatch(chain, key_input) { |row| yield row }
      end

      # Runs a row's action, and records the row as one that ran.
      private def fire!(row : Keys::Binding) : Nil
        @actions[row.action].call
        traced!(row)
      end

      # Records a row whose code ran something other than an action: a
      # `direct?` row, or a guard's own branch. A row that is taken and
      # runs nothing (a swallowed key, a guard that declines) is not
      # recorded, so the trace lists what a key did.
      private def traced!(row : Keys::Binding) : Nil
        @key_trace.try(&.<< row.action)
      end
    end
  end
end
