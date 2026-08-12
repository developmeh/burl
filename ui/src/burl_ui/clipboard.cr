require "raylib-cr"
require "raylib-widgets/clipboard"

module Burl
  module UI
    # Hands the real OS clipboard to `raylib-widgets`, which owns the
    # editing logic and deliberately knows nothing about raylib (see
    # `RaylibWidgets::Clipboard`). This is the whole raylib-specific
    # half of copy/cut/paste, and it is why the widget shard can keep
    # its zero dependencies while Ctrl-C in burl still reaches a
    # browser window.
    #
    # raylib's own two calls forward to GLFW, which owns the X11
    # selection for this process's window -- so `#install!` has to run
    # *after* `InitWindow`, and there is nothing to install before
    # then.
    module Clipboard
      extend self

      def install! : Nil
        RaylibWidgets::Clipboard.provide(->read_system, ->write_system(String))
      end

      # `GetClipboardText` returns NULL when the selection owner offers
      # no text -- an image, a file list, a window that exited holding
      # it -- and `nil` is exactly what `RaylibWidgets::Clipboard`
      # wants to hear for that, so it can fall back to this process's
      # own last copy rather than pasting nothing.
      #
      # The pointer type needs a cast, not just a `String.new`:
      # raylib-cr declares this binding as `Char*`, and Crystal's
      # `Char` is a 4-byte codepoint, not C's byte. Reading a UTF-8 C
      # string through `Pointer(Char)` would walk four bytes per step.
      # (raylib itself is `const char *`; the neighbouring
      # `SetClipboardText` binding spells that `LibC::Char*`, which is
      # the byte-sized one.)
      def read_system : String?
        ptr = Raylib.get_clipboard_text
        return nil if ptr.null?
        # GLFW's buffer is only valid until the next clipboard call,
        # so this copies immediately -- `String.new` does.
        String.new(ptr.as(UInt8*))
      end

      # GLFW copies the string into its own storage before returning,
      # so nothing here has to outlive the call.
      def write_system(text : String) : Nil
        Raylib.set_clipboard_text(text)
      end
    end
  end
end
