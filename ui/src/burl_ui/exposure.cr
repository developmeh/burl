module Burl
  module UI
    # Whether the window system has thrown away what burl last put on
    # screen, so the next pass has to draw it again (plan 1509 IDLECPU;
    # a redraw reason since NOTARGET, `Composite::Reason::Expose`).
    #
    # An idle window no longer swaps (`Composite.quiet?`), so what is on
    # screen is whatever the last swap left there. On a compositing
    # desktop, macOS or Wayland that stays put. On an X11 desktop with no
    # compositor, a window uncovered by another one comes back blank
    # until it is drawn again, and X says so with an Expose event, which
    # GLFW passes on as a refresh callback. raylib does not register
    # one, so it is registered here.
    #
    # The callback is looked up by name, like `CURSOR_ON_SCREEN_FN`:
    # raylib-cr does not bind GLFW, and on this machine raylib links GLFW
    # as a shared library (`ldd libraylib.so` lists `libglfw.so.3`), so the
    # symbols are in the process. Where they are not, as in a static
    # build, nothing is registered and the 60 s floor is what repaints an
    # exposed window.
    module Exposure
      GET_CONTEXT_FN = LibC.dlsym(LibC::RTLD_DEFAULT, "glfwGetCurrentContext")
      SET_REFRESH_FN = LibC.dlsym(LibC::RTLD_DEFAULT, "glfwSetWindowRefreshCallback")

      @@pending = false
      @@registered = false
      @@previous = Pointer(Void).null

      # Registers the refresh callback on raylib's window. Called once,
      # after `InitWindow`. Answers whether it was registered.
      def self.register! : Bool
        return @@registered if @@registered
        return false if GET_CONTEXT_FN.null? || SET_REFRESH_FN.null?
        window = Proc(Void*).new(GET_CONTEXT_FN, Pointer(Void).null).call
        return false if window.null?
        callback = ->(win : Void*) do
          Exposure.exposed!
          previous = Exposure.previous
          Proc(Void*, Nil).new(previous, Pointer(Void).null).call(win) unless previous.null?
          nil
        end
        set = Proc(Void*, Void*, Void*).new(SET_REFRESH_FN, Pointer(Void).null)
        @@previous = set.call(window, callback.pointer)
        @@registered = true
      end

      def self.registered? : Bool
        @@registered
      end

      # The callback another part of the process had registered before
      # this one, called after it so nothing is taken away.
      def self.previous : Void*
        @@previous
      end

      # The window system discarded what was on screen.
      def self.exposed! : Nil
        @@pending = true
      end

      # Whether a redraw is owed since the last frame drawn.
      def self.pending? : Bool
        @@pending
      end

      # A frame was drawn and swapped, so what was discarded is back.
      def self.presented! : Nil
        @@pending = false
      end
    end
  end
end
