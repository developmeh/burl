module Burl
  module UI
    # Bringing this window forward when another process hands it a line
    # (#520's handoff: `open`, `import`, `note`), as the calls to make.
    # `restore` and `focus` are `Raylib.restore_window` and
    # `Raylib.set_window_focused`; `ui.cr` passes them in, so this is
    # raylib-free and `window_raise_spec.cr` can pin it without a display,
    # for the reason `WindowClamp` gives.
    #
    # **Restore only a minimized window** (Open line 349). `RestoreWindow`
    # is GLFW's restore, and on a *visible* maximized window it undoes the
    # maximize. It does NOT on an iconified one: burl-1d measured a window
    # maximized AND minimized at once (_NET_WM_STATE MAXIMIZED_* plus
    # HIDDEN, read back before the link) come back viewable, focused and
    # still 1600x978 MAXIMIZED_HORZ/VERT at +0.5/+3/+12 s after a link,
    # under marco (#577, seat check 2026-09-26). So the branch below is
    # safe for the one case it runs in, and the unconditional call it
    # replaced was only harmful to a window that was up. Called
    # unconditionally, as it was, every delivered link
    # dropped a maximized burl back to its un-maximized size -- Paul's
    # stored 800x450 -- and moved it to the linked note in the same frame,
    # which read as burl reloading the file. Measured on a private Xvfb
    # under marco, 1.57.0 and d8dbf08e alike: 1600x978 maximized became
    # 800x450 0.5 s after `xdg-open`; 1100x700 un-maximized kept its size;
    # a no-link hold stayed maximized for 12 s. The running burl stayed up
    # in every arm, so the link does not close it.
    #
    # Asking whether the window is minimized is a read of state the window
    # manager owns (the reason this used to restore without asking), but
    # the read is raylib's own flag, kept by GLFW's iconify callback, and
    # the two ways it can be stale are unequal: stale-true restores a
    # window that is up, which is what every link did before; stale-false
    # focuses an icon, which a window manager answering
    # `_NET_ACTIVE_WINDOW` de-iconifies anyway.
    module WindowRaise
      def self.raise!(minimized : Bool, restore : ->, focus : ->) : Nil
        restore.call if minimized
        focus.call
      end
    end
  end
end
