require "raylib-cr"
require "raylib-widgets/clipboard"
require "./router_form"

module Burl
  module UI
    module RouterWindow
      # raylib's keyboard, fed into the attach form's focused field (plan 1629,
      # ROUTER-4b). It is the raylib-bound half of the form, and the half no
      # render scenario can reach: a scenario states the form's content and
      # draws it, and never presses a key, so what these chords do was driven
      # by hand against the real binary (REVIEW 1647 says which).
      #
      # Typing, Backspace and Delete, Left and Right (Ctrl for a word, Shift to
      # select), Home and End, and Ctrl+A, C, X and V. Tab moves between the
      # two fields, Enter attaches and Escape cancels.
      module Input
        # What a frame of keys asked of the form beyond editing it.
        enum Ask
          None
          Submit
          Cancel
        end

        def self.form_keys(form : AttachForm) : Ask
          ctrl = Raylib::KeyboardKey::LeftControl.down? || Raylib::KeyboardKey::RightControl.down?
          shift = Raylib::KeyboardKey::LeftShift.down? || Raylib::KeyboardKey::RightShift.down?
          # A chord's letter is also a character on raylib's queue; it is not text.
          while (code = Raylib.get_char_pressed) > 0
            form.edited! if !ctrl && form.field.insert_char(code.chr)
          end
          edit = form.field
          changed = false
          if ctrl
            edit.select_all if key?(Raylib::KeyboardKey::A)
            edit.copy if key?(Raylib::KeyboardKey::C)
            changed = true if key?(Raylib::KeyboardKey::X) && edit.cut
            changed = true if key?(Raylib::KeyboardKey::V) && edit.insert(RaylibWidgets::Clipboard.read)
          end
          changed = true if key?(Raylib::KeyboardKey::Backspace) && edit.delete_backward
          changed = true if key?(Raylib::KeyboardKey::Delete) && edit.delete_forward
          if key?(Raylib::KeyboardKey::Left)
            ctrl ? edit.move_word_left(shift) : edit.move_left(shift)
          end
          if key?(Raylib::KeyboardKey::Right)
            ctrl ? edit.move_word_right(shift) : edit.move_right(shift)
          end
          edit.move_home(shift) if key?(Raylib::KeyboardKey::Home)
          edit.move_end(shift) if key?(Raylib::KeyboardKey::End)
          form.edited! if changed
          form.toggle_focus! if Raylib::KeyboardKey::Tab.pressed?
          return Ask::Submit if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          return Ask::Cancel if Raylib::KeyboardKey::Escape.pressed?
          Ask::None
        end

        # The keys of the open file browser: Up and Down move, Enter takes the selection, Backspace goes up a
        # folder, Escape comes back to the form.
        def self.browser_keys(form : AttachForm) : Ask
          return Ask::None unless browser = form.browser
          browser.move_selection(-1) if key?(Raylib::KeyboardKey::Up)
          browser.move_selection(1) if key?(Raylib::KeyboardKey::Down)
          browser.go_up if key?(Raylib::KeyboardKey::Backspace)
          return Ask::Submit if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          return Ask::Cancel if Raylib::KeyboardKey::Escape.pressed?
          Ask::None
        end

        # A key pressed this frame, or held long enough to repeat.
        private def self.key?(key : Raylib::KeyboardKey) : Bool
          key.pressed? || Raylib.key_pressed_repeat?(key.to_i)
        end
      end
    end
  end
end
