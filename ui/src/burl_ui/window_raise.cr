module Burl
  module UI
    # Bringing this window forward when another process hands it a line
    # (#520's handoff: `open`, `import`, `note`), as the calls to make.
    # `restore` and `focus` are `Raylib.restore_window` and
    # `Raylib.set_window_focused`; `ui.cr` passes them in, so this is
    # raylib-free and `window_raise_spec.cr` can pin it without a display,
    # for the reason `WindowClamp` gives.
    #
    # **On X11 this never restores; focusing is the whole raise**
    # (RAISE-SPIN, note 2346). GLFW 3.4's X11 restore maps a window
    # whose WM_STATE is Iconic, then waits for a VisibilityNotify. That
    # wait loops without polling while any other event is queued, so its
    # 0.1 s timeout never runs out. budgie-wm, Paul's window manager,
    # keeps a minimized window mapped, so the map changes nothing and
    # the VisibilityNotify never comes. One link to a minimized burl then
    # spun a core inside `RestoreWindow` until burl was killed, with no
    # frame drawn. Measured on a private Xvfb with burl-ui 1.81.0 while root
    # properties changed: 300 ticks in 3 s under budgie-wm, with the window
    # still Iconic. Under marco the same run used 6 ticks, because marco
    # unmaps a minimized window and the map brings the event.
    #
    # Focusing sends `_NET_ACTIVE_WINDOW`, and an EWMH window manager
    # un-minimizes the window it activates. window_raise_spec.cr's
    # comment has the measurements under both window managers.
    #
    # **Elsewhere, restore only a minimized window** (Open line 349).
    # `RestoreWindow` on a *visible* maximized window undoes the maximize:
    # every delivered link used to drop a maximized burl back to its
    # stored size, which read as burl reloading the file. Focusing alone
    # leaves a window that is up as it is.
    module WindowRaise
      # Whether this build's windows are X11 windows: everything but
      # macOS and Windows. `ui.cr` never passes it; the spec does, to pin
      # both platforms from one machine.
      X11 = {{ !flag?(:darwin) && !flag?(:win32) }}

      def self.raise!(minimized : Bool, restore : ->, focus : ->, x11 : Bool = X11) : Nil
        restore.call if minimized && !x11
        focus.call
      end
    end
  end
end
