require "raylib-cr"

module Burl
  module UI
    # Every colour burl draws *text* in, named for the role it plays
    # rather than for the pigment it happens to be (ticket #163).
    #
    # Before this module the ten colours below were ten stock `Raylib::`
    # names picked one at a time -- `MD_MARKER = Raylib::DARKBLUE` in
    # `app_markdown.cr`, `:keyword => Raylib::DARKBLUE` in
    # `app_body.cr`'s `TOKEN_COLORS` -- and the interesting thing about
    # that pair is that *nothing recorded whether it was on purpose*.
    # Two reaches into the same small box of names look exactly like a
    # deliberate relationship, so nobody could change a list bullet
    # without first working out whether they were also changing every
    # keyword in every fenced block. That question is what this file
    # answers, and answering it is most of the value here; the rename is
    # the easy half.
    #
    # **The rule the constants below encode:** one name where two views
    # draw the same *role*, two names where two roles merely landed on
    # the same *value*. So `STRONG` is a single name used by markdown's
    # `**bold**`, the editing view's `:strong` token and the richtext
    # toolbar's B button, because those three are one idea; while
    # `STRONG` and `CODE_STRING` are two names holding one `MAROON`,
    # because emphasis in prose and a quoted literal in code have
    # nothing to do with each other and the day one of them moves the
    # other must not follow. Same for `MARKER` and `CODE_KEYWORD`,
    # both `DARKBLUE` and both coincidence.
    #
    # That is not a hypothetical worry. `TOKEN_COLORS` used to hold
    # *copies* of these values rather than references, and the two
    # palettes drifted until pressing Enter on a markdown note
    # recoloured nearly every run on screen (#155). A copied colour is
    # how these things come apart; a name shared on purpose is how they
    # stay together, and a second name with an equal value is how a
    # coincidence survives contact with a theme.
    #
    # ## Scope: this is the text palette, not the whole app's colours
    #
    # Sixteen other files under `ui/src/` still name a stock `Raylib::`
    # colour directly, and that is fine. The line is **ink that forms a
    # glyph in a note's own content**. Panel fills, borders, toolbar
    # buttons, the footer's chips, the find bar, menu chrome and
    # markdown's table rules draw the app's furniture rather than the
    # user's words, and stay beside the widget that draws them, where
    # their reasoning already lives.
    #
    # Three cases sit close enough to the line to say so where they
    # live, because the omission would otherwise read as an oversight:
    # `MD_TABLE_RULE`/`MD_TABLE_COLUMN` in `app_markdown.cr`;
    # `LINK_DANGLING` in `app_body.cr`, which is `LINK` desaturated and
    # so is a rule about another colour rather than a role (`MISSPELLED`
    # beside it draws a squiggle *under* glyphs, not the glyphs); and
    # `app_todotxt.cr`'s six, a fourth token palette whose relationship
    # to this one nobody has decided yet.
    #
    # A theme (#164, #166) will eventually want more of that surface
    # than this module covers. Growing it is fine; what must not happen
    # is a constant arriving here because its value matched one already
    # present. That is precisely the mistake this file exists to stop
    # recording.
    #
    # ## Two constraints any theme inherits
    #
    # * **There is no italic atlas.** `Fonts.load` bakes regular and
    #   bold over ~95 ASCII glyphs and raylib does no synthetic
    #   slanting, which is *why* `EMPHASIS` is a colour and not a slant.
    #   A scheme that expects italic comments loses that half silently.
    # * **`BACKGROUND` is a test invariant, not just a colour.**
    #   `app_manifest.cr` publishes it and `ui/spec/render/rules.cr`
    #   fails any frame with a pixel outside a declared region that is
    #   not exactly it. A dark scheme therefore re-records all 133
    #   goldens; a light one costs nothing.
    module Palette
      # The page. Named here so a theme has one place to find it, but
      # still reached through `App::BACKGROUND` by everything that
      # already used that name -- `ui.cr`'s `clear_background`, the
      # popup panels, the manifest. See the note on that alias.
      BACKGROUND = Raylib::RAYWHITE

      # --- prose roles ------------------------------------------------
      #
      # Shared by all three text views on purpose: the structural
      # markdown renderer (`app_markdown.cr`), the editing view's
      # tokenizer (`app_body.cr#TOKEN_COLORS`) and the richtext toolbar
      # (`app_rich_text.cr`). A reader who has learnt one of burl's
      # formats has learnt the others, and a caret appearing is not
      # supposed to look like the document being swapped out.

      # Body prose. Also what the *plain* (unformatted) path draws in,
      # deliberately: a markdown note that is one paragraph of prose
      # should render identically whether it went through the markdown
      # producer or not, so the only visible difference is real
      # structure.
      TEXT = Raylib::DARKGRAY

      # Headings, at every level. Also drawn in the bold atlas. Colour
      # rather than size does most of the work at `MAX_FONT_SIZE`, where
      # `HEADING_BUMP` has run out of atlas to magnify (see
      # `app_markdown.cr`), and *all* of it in the editing view, which
      # draws on a fixed row grid and cannot make a line taller.
      HEADING = Raylib::BLACK

      # `**strong**`, the editing view's `:strong`, the richtext B
      # button. Drawn in the bold atlas too since #64 -- the colour
      # stayed alongside the weight because at `MIN_FONT_SIZE` on a
      # 2x-reduced atlas the weight is a stem one pixel wider and the
      # colour is what a reader actually sees.
      #
      # **Equal to `CODE_STRING` by coincidence.** See that constant.
      STRONG = Raylib::MAROON

      # `*emphasis*`, the editing view's `:emphasis`, the richtext I
      # button. A colour and nothing else, because there is no oblique
      # atlas to switch to -- the constraint noted above.
      EMPHASIS = Raylib::DARKPURPLE

      # Markdown's own punctuation: list bullets, the `- - - - -` a
      # horizontal rule is drawn as, the fence lines around a code
      # block. The ink that says "this is markup" rather than "this is
      # what you wrote".
      #
      # **Equal to `CODE_KEYWORD` by coincidence, and the two must stay
      # free to move apart.** A list bullet and the word `def` are not
      # the same idea, share no view (one is only ever outside a fence,
      # the other only ever inside one) and were never chosen with
      # reference to each other -- they are two independent reaches for
      # raylib's only dark blue. A base16-style scheme has separate
      # roles for punctuation and for keywords and will map these to
      # different slots; that is expected, not a regression.
      MARKER = Raylib::DARKBLUE

      # Links, both real markdown links and `[[wiki links]]`. Blue
      # because a century of ink and thirty years of browsers say so.
      # `app_body.cr`'s `LINK_DANGLING` is this colour desaturated for a
      # link that points at nothing yet.
      LINK = Raylib::BLUE

      # --- code roles -------------------------------------------------
      #
      # The four kinds `body_tokens.cr` emits inside a fenced block, and
      # the base the rest of the fence is drawn in. These are picked to
      # be legible *against each other* inside a block of `CODE` green,
      # which is the background they actually have -- not against
      # `TEXT`. #160 is about to make them far more visible than the
      # occasional fence does today.

      # Inline `code`, and the base colour of a fenced block: everything
      # the tokenizer did not claim as one of the three kinds below.
      # Both views use it as the fallback for a token kind they have
      # never heard of, so an unrecognised kind degrades to "this is
      # still code" rather than to "this is prose".
      CODE = Raylib::DARKGREEN

      # A language keyword inside a fence.
      #
      # **Equal to `MARKER` by coincidence** -- see `MARKER` for why
      # that is a statement and not an oversight.
      CODE_KEYWORD = Raylib::DARKBLUE

      # A string literal inside a fence.
      #
      # **Equal to `STRONG` by coincidence.** Bold prose and a quoted
      # literal are unrelated roles that both landed on raylib's only
      # maroon. They share a value, never a name, and either may move
      # without the other.
      CODE_STRING = Raylib::MAROON

      # A comment inside a fence. The one code role that is meant to
      # recede: grey against the block's green, dimmer than the code it
      # annotates.
      CODE_COMMENT = Raylib::GRAY
    end
  end
end
