require "./app"
require "./key_bindings"

module Burl
  module UI
    # Changing a key in the key bindings view (plan 1501 slice 3-3, frames
    # KB4, KB5 and KB6 on note 1520, under burl-coordinator's rulings of
    # 2026-11-19). The selection is a key: Up and Down move between rows,
    # Alt+Left and Alt+Right between a row's keys. Enter waits for one press
    # (KB4); the press is refused by name (KB5) or accepted and stored as
    # yours (KB6). Delete, or the row's button, puts the row's defaults back.
    @[Part("window")]
    class App
      # The key a row is waiting to change: the action and its old chord,
      # or nil for an action with no key.
      @kb_capture : {String, Keys::Chord?}? = nil
      # KB5's refusal or KB6's acceptance, until the next change starts.
      @kb_message : String? = nil

      private def kb_change_reset! : Nil
        @kb_capture = nil
        @kb_message = nil
      end

      private def kb_selected_row : KeyBindings::Row?
        kb_groups.flat_map(&.rows)[@kb_selected]?
      end

      # `"key-bindings-next-key"` and `"key-bindings-prev-key"`.
      private def kb_step_key!(delta : Int32) : Nil
        row = kb_selected_row || return
        kb_select!(@kb_selected, (@kb_chip + delta).clamp(0, {row.chips.size - 1, 0}.max))
      end

      # `"key-bindings-change"`: the selected key waits for one press. A row
      # with no keys waits for its first action's (ruling 1).
      private def kb_begin_change! : Nil
        row = kb_selected_row || return
        chip = row.chips[@kb_chip]?
        if chip.nil? && row.actions.size > 1
          # A keyless row of several actions has no key to say which one a
          # new key is for (burl-support2's note on slice 3-3).
          @kb_message = "#{row.label} has no keys to pick from. Put its defaults back (Delete) first."
          return
        end
        @kb_capture = chip ? {chip.action, chip.chord} : {row.actions.first, nil}
        @kb_message = nil
      end

      # `"key-bindings-default"`: the row's actions get their defaults back.
      private def kb_put_back_default! : Nil
        row = kb_selected_row || return
        default = Keys::Keymap.default
        mine = @settings.key_overrides || {} of String => String
        stored = row.actions.reduce(mine) { |acc, action| KeyBindings.restore(acc, default, action) }
        return if stored == mine
        kb_store!(stored)
        @kb_message = "#{row.label}: the default keys are back."
      end

      # One press while a key waits (KB4). Escape cancels and keeps the old
      # key; any other key is the new chord, with whatever is held.
      private def kb_update_capture : Nil
        while Raylib.get_char_pressed != 0
          # Typed characters are the press itself, never the filter's.
        end
        input = key_input
        if input.pressed?(Keys::Key::Escape)
          @kb_capture = nil
          return
        end
        key = Keys::Key.values.find { |k| input.pressed?(k) } || return
        kb_take_press!(Keys::Chord.new(key, input.mods))
      end

      # The pressed `chord` for the waiting key: refused (KB5), the row
      # keeps waiting; accepted (KB6), it is stored as yours.
      def kb_take_press!(chord : Keys::Chord) : Nil
        capture = @kb_capture || return
        action, old = capture
        mine = @settings.key_overrides || {} of String => String
        outcome = KeyBindings.change(mine, Keys::Keymap.default, action, old, chord)
        @kb_message = outcome.message
        stored = outcome.overrides || return
        kb_store!(stored)
        @kb_capture = nil
      end

      # A scenario's `key-bindings-press:<chord>` step: a press, written in
      # `Keys::ChordText`'s form, for a key that is waiting.
      def kb_scripted_press(text : String) : Nil
        chord = Keys::ChordText.parse(text) || raise "burl: key-bindings-press: #{text.inspect} is not a chord"
        kb_take_press!(chord)
      end

      private def kb_store!(stored : Hash(String, String)) : Nil
        @settings.key_overrides = stored.empty? ? nil : stored
        @settings.save
        rebuild_keymap!
      end

      private def key_bindings_change_actions : Hash(String, Proc(Nil))
        verb_table({
          "key-bindings-change"   => -> { kb_begin_change! },
          "key-bindings-default"  => -> { kb_put_back_default! },
          "key-bindings-next-key" => -> { kb_step_key!(1) },
          "key-bindings-prev-key" => -> { kb_step_key!(-1) },
        })
      end

      # The row's button (KB2, KB6): "change" waits for its first key,
      # "default" puts it back.
      private def kb_button_x(x : Int32, w : Int32) : Int32
        x + w - KB_PAD - 96
      end

      private def kb_draw_button(row : KeyBindings::Row, x : Int32, ly : Int32, w : Int32) : Nil
        bx = kb_button_x(x, w)
        _keys_x, from_x = kb_columns(w)
        return if bx < x + from_x + 64
        Raylib.draw_rectangle(bx, ly + 3, 80, 20, Chrome.control)
        draw_thin_outline(bx, ly + 3, 80, 20, Chrome.border_quiet)
        draw_text_at(row.yours ? "default" : "change", (bx + 10).to_f32, ly + 7, KB_SMALL, Chrome.text)
      end

      # A press on a row's button, `index` being the row's place in the
      # list: true when it was taken.
      private def kb_button_click?(px : Int32, py : Int32, line_y : Int32, index : Int32, row : KeyBindings::Row) : Bool
        x, _y, w, _h = key_bindings_bounds
        bx = kb_button_x(x, w)
        return false unless px >= bx && px < bx + 80 && py >= line_y + 3 && py < line_y + 23
        kb_select!(index, 0)
        row.yours ? kb_put_back_default! : kb_begin_change!
        true
      end

      # KB4's line while a key waits, KB2's otherwise.
      private def kb_footer_hint : String
        if capture = @kb_capture
          old = capture[1]
          keeps = old ? " Esc cancels and keeps #{KeyBindings.chord_text(old)}." : " Esc cancels."
          "Any key with #{ACCEL} or Alt, or a function key.#{keeps}"
        else
          "Up, Down move  -  Alt+Left, Alt+Right pick a key  -  Enter changes it  -  " \
          "Delete puts back the default  -  Esc closes"
        end
      end
    end
  end
end
