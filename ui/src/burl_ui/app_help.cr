require "./app"
require "./app_kit"
require "./help_panel"

module Burl
  module UI
    # burl-ui(1) shown in-app (#352), so "how do I..." has an answer that
    # does not require a terminal. Follows on from #350 (the man pages
    # themselves) once that ticket had a page to show and nowhere in the
    # app pointed at it.
    #
    # **The panel itself is `HelpPanel` (`help_panel.cr`), a panel of the
    # composition kit since #571 slice 1.** What is left here is `App`'s
    # side of it: the one instance, rebuilt by the "help" action. The
    # draw, the regions, the overlay label and the update reach it
    # through `app_kit.cr`'s four generic calls, gated on `Mode::Help`
    # where the old per-panel calls were.
    #
    # ## Baked in at compile time, not shelled out to at runtime
    #
    # The text itself -- `HelpText::TEXT`/`LINES`/`.available?` -- lives
    # in `help_text.cr`, not here, on `fonts_charset.cr`'s own precedent:
    # this file `require`s `./app`, which wants raylib-cr, and
    # `checks.burl-ui-spec` vendors none, so the one thing worth
    # asserting about (that `mandoc`'s output stays inside
    # `Fonts::CODEPOINTS`, `help_text_spec.cr`) has to live somewhere a
    # raylib-free spec can reach. See that file for what it's built from
    # and why a missing build artifact degrades instead of failing the
    # compile.
    @[Part("window")]
    class App
      # Rebuilt fresh every time the "help" action opens the panel
      # (`app_actions_modes.cr`) -- see `Mode::Help`'s own comment for
      # why `"escape"` needs no arm to match.
      @help_panel = HelpPanel.new(MENU_FONT_SIZE)
    end
  end
end
