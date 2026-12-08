require "./platform"
require "json"

module Burl
  module UI
    # App-level preferences -- deliberately outside the `.burl` file
    # (font size isn't document data, and a setting should follow the
    # person, not travel with whichever database they happen to have
    # open) so this lives in its own small XDG-style JSON file instead.
    #
    # A plain mutable class, not a `record`: `App` holds one instance for
    # its whole lifetime and mutates it in place as the settings panel
    # adjusts values, the same shape `Autosaver` already uses for
    # long-lived state that changes under it.
    class Settings
      include JSON::Serializable

      DEFAULT_FONT_SIZE = 18
      # `ROW_HEIGHT` (app.cr) is a fixed 22px; a font past this starts
      # crowding a row's own vertical padding. Not derived from
      # `ROW_HEIGHT` itself to avoid a load-order dependency between two
      # files that reopen different classes -- just kept in sync by eye,
      # same as the "10px/char" comment this whole feature replaces used
      # to be.
      MAX_FONT_SIZE = 20
      MIN_FONT_SIZE = 10

      # How long continuous editing may go before `Database#save` runs
      # anyway -- `Autosaver`'s `max_interval_seconds`, which used to be a
      # hardcoded constructor default with no way to reach it (see
      # `autosaver.cr`). 30s is the number the settings-expansion plan
      # specifies for this row (the mockup revision it cites for the
      # Settings panel is not the one committed here -- committed
      # `docs/design/mockups.html` predates that section entirely, so the
      # plan is the only source for it). It deliberately replaces the 60s
      # the tail autosaver was built with: a default nobody could see was
      # never a policy anyone had chosen.
      #
      # The floor is not cosmetic: `Database#save` is O(every note) (it
      # rebuilds the lean ZIP tail, ADR-0011), so a 1s interval on a large
      # database would spend the session saving. The ceiling is ten
      # minutes, past which "autosave" stops being a claim worth making.
      DEFAULT_AUTOSAVE_INTERVAL_SECONDS =  30
      MIN_AUTOSAVE_INTERVAL_SECONDS     =   5
      MAX_AUTOSAVE_INTERVAL_SECONDS     = 600

      # Whether quitting runs `Database#save` (WAL checkpoint + lean-tail
      # rebuild) for a database with unsaved changes.
      #
      # What it does *not* gate is `App#flush_body!` -- the in-memory
      # editor buffer still lands in SQLite on the way out either way.
      # That write is a single cheap `UPDATE`, WAL makes it durable the
      # instant it runs, and dropping it would be data loss the user did
      # not ask for. Turning this off costs the *derived* tail its
      # freshness (it is rebuilt on the next save), not any note's text.
      DEFAULT_SAVE_ON_CLOSE = true

      # Where the body pane wraps: `"window"` (the pane's own width,
      # which is what burl has always done) or a fixed column count as a
      # decimal string.
      #
      # A string rather than an `Int32?` because that is what rides the
      # JSON file most legibly ("window" says what it means where a
      # `null` would not), and because the panel's dropdown is a list of
      # these exact values. `#wrap_columns` below is the one place the
      # string is turned back into the number `App#update` needs, so a
      # hand-edited or future-version value degrades to "window" rather
      # than crashing.
      DEFAULT_WRAP_AT = "window"
      WRAP_AT_OPTIONS = ["window", "60", "80", "100"]
      # The same list as raygui wants it: `GuiDropdownBox` takes one
      # `;`-separated string plus an index into it, not an array (checked
      # against raygui.h's `GuiTextSplit(text, ';', ...)`, not assumed).
      # Kept next to `WRAP_AT_OPTIONS` because the two must stay the same
      # length and the same order; a spec asserts exactly that.
      WRAP_AT_LABELS = "window;60 columns;80 columns;100 columns"

      # Which base16 scheme the text palette draws in (ticket #164) --
      # a `Theme#id` from `Theme::ALL`, and `"burl"` is burl's own ten
      # colours, which is what it has always looked like and stays the
      # default.
      #
      # **Deliberately the same four-part shape as `wrap_at` above**: a
      # `String` property, an options array, a `;`-separated label
      # string for `Raygui.dropdown_box`, and a `#theme_index`. It is
      # the second dropdown in the settings panel and copying the first
      # one whole is worth more than any improvement on it.
      #
      # The names are written out here rather than derived from
      # `Theme::ALL`, and that is not laziness: this file is the
      # preferences record and holds nothing but JSON-shaped values,
      # while `theme.cr` is the *colour* vocabulary -- a `Settings` that
      # could not be constructed without the scheme table would be a
      # worse trade than a list in two places. `theme_spec.cr` asserts
      # the two agree in length, order and text -- the same guard the
      # wrap pair already has, for the same reason.
      #
      # **`"custom"` is the fourth entry, and it is not the inert
      # control `app_settings.cr` refuses to ship** (see the note beside
      # `SETTINGS_ROW_ATTACH_THRESHOLD` for that standard). It is a
      # complete scheme that always exists: `custom_theme`
      # below holds it once #166's editor has been used, and until then
      # it resolves to a copy of whichever scheme it was derived from.
      # Selecting it is also the only way back to your own colours after
      # trying one of the shipped three, which is a job no other entry
      # in this list can do.
      #
      # It is last on purpose: `"theme-next"` steps this array, and the
      # three render scenarios #164 recorded step it from `"burl"`, so
      # inserting anywhere else would move a golden to say nothing.
      DEFAULT_THEME = "burl"
      THEME_OPTIONS = ["burl", "solarized-light", "one-light", "custom"]
      THEME_LABELS  = "burl;Solarized Light;One Light;Custom"

      # `#rrggbb`, the one shape a stored slot is allowed to take. Used
      # by `#custom_theme_hexes` to decide whether what came off disk is
      # a scheme or a hand-edit that got away, and by the editor's own
      # text field to decide whether what has been typed is finished.
      # Anchored at both ends: `#1d2021 nonsense` is not a colour.
      HEX_COLOUR = /\A#[0-9a-fA-F]{6}\z/

      # How many slots a stored `custom_theme` may hold, and it is two
      # numbers rather than one (#173).
      #
      # `CUSTOM_THEME_SLOTS` is what this burl writes: base16's sixteen
      # plus `burl00`. `CUSTOM_THEME_SLOTS_BASE16` is what every
      # `settings.json` written before #173 holds, and it is still
      # accepted -- `Theme.derive` fills the seventeenth from `base09`
      # by the format's own compatibility rule, so a scheme somebody
      # spent an afternoon on survives the upgrade instead of being
      # discarded for being the wrong length. Anything else is a
      # hand-edit that got away; see `#custom_theme_hexes`.
      #
      # Spelled out here rather than read from `Theme::SLOT_COUNT`,
      # exactly as `THEME_OPTIONS` spells out `Theme::ALL`'s ids and for
      # the same reason: this file has no dependencies past `json` and
      # keeps it that way. `theme_spec.cr` asserts the two agree, which
      # is the guard that pair already has.
      CUSTOM_THEME_SLOTS        = 17
      CUSTOM_THEME_SLOTS_BASE16 = 16

      # Where `Reflow.fill` hard-wraps the *source* (ticket #158), and
      # emphatically **not** `wrap_at`.
      #
      # The two look like the same number and are opposites. `wrap_at`
      # is a view preference: it moves where the pane soft-wraps what it
      # draws and never touches the buffer. This one is a number a user
      # invokes explicitly, and the invocation rewrites text on disk.
      # Keeping them one field -- or even letting this one *default*
      # from that one -- would mean choosing "80 columns" in Settings
      # silently changed what a later Apply writes, which is a data
      # change offered as a display toggle. So this has its own default
      # and its own key in `settings.json`, and nothing reads one to
      # decide the other.
      #
      # 72 because that is where markdown in the wild sits, this repo's
      # own prose included, and because a default nobody has to think
      # about is the point of having one.
      DEFAULT_FILL_COLUMNS = 72
      # The range the CONTEXT column's steppers can reach. Narrow enough
      # that both ends are findable by a person holding the button down,
      # which is what makes `Button#enabled` at the clamps mean
      # something rather than being theatre.
      MIN_FILL_COLUMNS =  20
      MAX_FILL_COLUMNS = 200

      # The size at which an attachment stops being embedded in the
      # `.burl` file and becomes a link to the file where it already is
      # (`shortcuts` in `backend/db/schema.sql`) -- the mockup's
      # "Link instead above [50] MB" row (docs/design/mockups.html §3),
      # and the concrete form of HANDOFF.md's A3 attachment-ceiling
      # question. The whole database is resident in memory, so this is
      # not a taste preference: it is where "embed by default" stops
      # being affordable.
      #
      # 50 is the mockup's own number, kept rather than re-derived.
      #
      # The ceiling is 64 and that is not a round number picked to look
      # like one: `schema.sql`'s tier-1 table carries
      # `CHECK (sz <= 67108864)` -- 64 MiB -- so a threshold above 64
      # would be a setting that authorises embedding something the
      # schema will then refuse to store. 64 is safe under either
      # reading of "MB" too (64 * 1000^2 = 64_000_000 < 67_108_864, and
      # 64 MiB is the CHECK exactly), so whichever unit convention the
      # attachment writer settles on, this ceiling stays inside it.
      #
      # The floor is 1, not 0. A 0 would read as "never embed anything",
      # which is a real behaviour but not one this row should be the
      # back door to -- that is the "Default: embed in file" dropdown's
      # job if it ever earns real backing (see `app_settings.cr` for why
      # it was deliberately not shipped with this row). A spinner
      # bottoming out at a meaningful "embed only what is genuinely
      # small" is honest; one bottoming out at a mode change disguised as
      # a number is not.
      DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB = 50
      MIN_ATTACHMENT_LINK_THRESHOLD_MB     =  1
      MAX_ATTACHMENT_LINK_THRESHOLD_MB     = 64

      # How many spaces one press of Tab puts in the body (#187).
      #
      # **A count of spaces, not a tab stop and not a `\t`.** burl's Tab
      # is a soft tab: the buffer, and therefore the `.burl` file, only
      # ever holds spaces. `Fonts::CODEPOINTS` starts at codepoint 32, so
      # codepoint 9 is below the atlas entirely -- a literal tab has no
      # glyph, no width anything here computes, and no tab stop anything
      # here expands it to. See `App#indent_body_lines!` for the whole of
      # that argument.
      #
      # **A spinner, not the four-part dropdown shape `wrap_at` has**,
      # and that is a deliberate departure rather than an oversight.
      # `wrap_at`'s `OPTIONS`/`LABELS`/`#..._index` exist because one of
      # its values is the word `"window"`: the list is not a range, so
      # it has to be an enumeration, and `#wrap_columns` exists to turn
      # the string back into the number the pane wants. A tab size has
      # no such member. Every value is a number, the range is small and
      # contiguous, and this panel already has three numbers in it
      # (`font_size`, `autosave_interval_seconds`,
      # `attachment_link_threshold_mb`) that are each a `MIN_`/`MAX_`
      # pair and a clamping setter behind a `Raygui.spinner`. Copying
      # *that* shape whole is what "do not invent a second shape" means
      # here; copying the dropdown would mean an array of numerals, a
      # label string, an index round trip and a parser back to `Int32`
      # -- a second representation for a value that has one.
      #
      # 4 because it is what every editor a person is arriving from
      # defaults to. It has one consequence worth stating rather than
      # discovering: four leading spaces is markdown's own indented-code
      # -block marker (#161's lexer reads it, and so does cmark), so Tab
      # at the start of a paragraph in a markdown note makes that
      # paragraph code. That is the format's rule being honoured, not
      # burl doing something surprising, and it is visible immediately
      # in the structural view -- but it is the reason somebody who
      # writes nested markdown lists all day will want 2 here.
      #
      # The floor is 1 rather than 0: a 0 would be "Tab does nothing",
      # which is a real preference and not one this row should be the
      # back door to -- the same standard `MIN_ATTACHMENT_LINK_THRESHOLD_MB`
      # is set by above. The ceiling is 8, past which an indent is wider
      # than the narrowest body pane burl can be asked to draw.
      DEFAULT_TAB_SIZE = 4
      MIN_TAB_SIZE     = 1
      MAX_TAB_SIZE     = 8

      # How large an inline image is drawn, as a percentage of the size
      # #87's bounds would give it (ticket #261).
      #
      # **The bounds are not what this moves.** ADR-0029 fixed three of
      # them and #87 calls them non-negotiable: fit the pane, never
      # scale *up* past natural size, cap the height at
      # `InlineImages::MAX_ROWS` body rows. What was missing was any way
      # to ask for a *smaller* picture than those bounds allow, and a
      # percentage of them is the shape that cannot repeal any of the
      # three -- it multiplies what `App#image_max_width` and
      # `App#image_max_height` return, and `InlineImages.fit` still
      # refuses to enlarge whatever comes out of them.
      #
      # **The ceiling is 100 for exactly that reason.** A value above it
      # would raise the height cap, which is the one bound the ticket
      # says may not move: a note is allowed to hold a photograph and it
      # is not allowed to become one. So this is a reduction or it is
      # nothing, and the default is the "nothing" the previous release
      # shipped -- no committed golden moves because this field exists.
      #
      # The floor is 10 rather than 0, on `MIN_TAB_SIZE`'s standard: a 0
      # would mean "do not draw images", which is a real preference and
      # not one a size spinner should be the back door to. Ten percent
      # of the height cap is seventeen pixels, which is still a legible
      # marker that something is there.
      #
      # **A spinner over a contiguous range, not a list of named sizes**
      # -- the argument `MIN_TAB_SIZE` makes above, unchanged: every
      # value here is a number and the range is contiguous, so
      # `wrap_at`'s `OPTIONS`/`LABELS`/index round trip would be a
      # second representation for a value that has one.
      DEFAULT_IMAGE_SCALE_PERCENT = 100
      MIN_IMAGE_SCALE_PERCENT     =  10
      MAX_IMAGE_SCALE_PERCENT     = 100

      # How far one press moves the thumbnail scale, from the panel's
      # spinner (`SETTINGS_ROW_IMAGE_SCALE`) and from the
      # `image-scale-increase` / `-decrease` verbs alike: both go through
      # `.image_scale_step`, so they cannot disagree about what one press
      # means (Paul's ruling on #467: the spinner moves to ten, not the
      # keyboard to one).
      #
      # Ten, rather than the 1 every other numeric setting steps by, and
      # the reason is the range: `tab_size` spans eight values and this
      # spans ninety-one, so a step of 1 would need fifty presses to halve
      # a thumbnail. A percentage is also the one number in this file
      # nobody wants to the unit -- "half size" is a decision somebody
      # makes and "63%" is not.
      #
      # raygui's spinner arrows move by 1, and the row turns that one into
      # this step. That is sound because an arrow press is the only thing
      # that can change the spinner: burl passes `editMode: false` and
      # never takes up raygui's request to edit, so a click on the value
      # box and typing change nothing (measured on a real display,
      # 2026-10-18, on BUG 467).
      IMAGE_SCALE_STEP_PERCENT = 10

      # The scale one press up (`up`) or down moves `from` to: the next
      # multiple of `IMAGE_SCALE_STEP_PERCENT` in that direction, so an
      # off-grid value snaps to the grid (55 goes up to 60 and down to 50)
      # and an on-grid one moves by a whole step (50 to 60 or 40), within
      # the range. A hand-edited `settings.json` is how a value gets off
      # the grid (burl-fb's ruling on #467, 2026-10-18).
      def self.image_scale_step(from : Int32, up : Bool) : Int32
        step = IMAGE_SCALE_STEP_PERCENT
        to = up ? (from // step + 1) * step : ((from - 1) // step) * step
        to.clamp(MIN_IMAGE_SCALE_PERCENT, MAX_IMAGE_SCALE_PERCENT)
      end

      # Whether the body editor checks spelling (ADR-0022, ticket #117).
      #
      # On by default: a spellchecker nobody switches on is a dependency
      # with no feature attached, and every editor a person is coming to
      # burl from has one on.
      #
      # Off means the check never *runs* -- `App` drops the `Checker`
      # and the per-line word walk with it, rather than computing
      # squiggles and drawing them in a transparent colour. That is the
      # whole cost being avoided: hunspell answers a word in
      # microseconds, but the walk is over every word of every line of
      # the buffer, and #34 already established that buffer-wide work
      # per frame is what a body pane cannot afford.
      #
      # *Which* dictionary is deliberately not a setting yet.
      # `hunspellDicts` has ~100 languages and `Spell::Checker.open`
      # takes a path, so the code side is already language-agnostic --
      # but each language is another store path in every user's closure,
      # and which ones ship is a packaging decision nobody has made.
      # `BURL_UI_DICT_PATH` in the environment is the override until
      # then.
      DEFAULT_SPELLCHECK = true
      # On by default (Paul, 2026-11-18, REVIEW note 1514, *"On: another
      # writer's change keeps your scroll and expansion"*): the nav tree keeps
      # the person's place when another writer adds, moves or deletes notes
      # (plan 285, BUG TREEJUMP). Off is the tree as it was, always bringing
      # the selection back into view.
      DEFAULT_KEEP_PLACE = true

      # #324's frame gates, and **the reason they live here rather than
      # in an environment variable** (#326).
      #
      # They shipped in 1.28.0 behind `BURL_UI_COMPOSITE=1`, which on
      # the macOS build cannot be set at all: a `.app` launched from
      # Finder, the Dock or Spotlight inherits launchd's environment
      # rather than a shell's, and `Info.plist` carries no
      # `LSEnvironment`. The gate was not off there, it was
      # unreachable -- reported from a real machine as "no change in CPU
      # on a large file or any file", at the ~11% that is exactly the
      # un-composited baseline.
      #
      # A `settings.json` key is reachable however the app was started,
      # which an environment variable is not. That is the whole lesson
      # and it applies to the next flag as much as this one.
      # **True, and both halves of #326 have now landed.**
      #
      # The reachability half came first: this key exists, `settings.json`
      # is readable however the app was launched, and a macOS `.app`
      # started from the Dock can turn compositing on -- which it could
      # not when the only gate was `BURL_UI_COMPOSITE`, because a bundle
      # inherits launchd's environment and `Info.plist` carries no
      # `LSEnvironment`. That was the reported bug: ~11% CPU on a large
      # file with no way to change it. Measured at 10.3% -> 0.8% of one
      # core on a 370 KB note at 1600x1000.
      #
      # The default stayed `false` because three of the 245 render
      # scenarios failed with it on and the cause was recorded as not
      # found. **It was two causes, and the suspect this comment used to
      # name was innocent.** That suspect was the skipped draw -- "what
      # is left is that a skipped *draw* changes what frame N contains".
      # All three of those scenarios reuse **no frame at all**:
      # `App#repaint_hint?` is true throughout each of them, so every
      # frame is drawn. Running with `BURL_UI_COMPOSITE_FLOOR=0`, which
      # redraws unconditionally, reproduces all three failures with the
      # identical pixel counts.
      #
      # What it actually was:
      #
      # - `Composite#present` alpha-blended the finished frame over the
      #   framebuffer's previous contents, because raylib's default
      #   blend applies `GL_ONE_MINUS_SRC_ALPHA` to the *alpha* channel
      #   too and so leaves every anti-aliased glyph edge in the render
      #   texture at alpha < 1. That is `footer-writing`'s ~5000 pixels,
      #   and it is a real defect on a real window rather than a golden
      #   artifact -- text edges ghosting the frame before last, every
      #   frame. Fixed in `composite.cr`.
      # - `Raylib.draw_rectangle_lines` is four `RL_LINES` segments on
      #   pixel centres, and OpenGL's endpoint rule resolves the corner
      #   differently depending on the framebuffer's y orientation --
      #   which Mesa gives opposite values for a window and for an FBO.
      #   That is one pixel on each of eleven scenarios, and burl draws
      #   its own outlines now (`App#draw_thin_outline`).
      #
      # The two together are why the failures looked unrelated. The
      # first shrinks with each present into the same buffer, so what a
      # scenario sees depends on which frame it photographs:
      # `footer-writing` at frame 2 saw ~5000 pixels past the fuzz, and
      # the `theme-editor-*` pair at frame 4 saw a quarter of that,
      # which fell under it and left only the corner.
      DEFAULT_COMPOSITE_FRAMES = true

      # Note ids in the tree start hidden, so a first launch looks the
      # way it did before ids could be shown (#354).
      DEFAULT_SHOW_NOTE_IDS = false

      # 15 is measured, not chosen: on a 370 KB note in a 1600x1000
      # window, an idle window costs 10.3% of a core at 60fps and 0.8%
      # here. The cost is that the first event after a pause waits out
      # the current slow frame -- ~66ms -- so 30 is the setting for
      # somebody who would rather have half the saving and half the
      # wait. `Pacer` will not go below 1.
      #
      # **#330 asked what it should be, having given it a panel row, and
      # the answer is that it stays 15.** The saving is paid every
      # second the window is idle; the cost is paid once, by the first
      # event after half a second of complete stillness
      # (`Pacer::IDLE_AFTER_SECONDS`), where 66ms is at the edge of
      # noticing and 33ms is under it. Doubling to 30 halves both, and
      # halves the second benefit as well -- `pacer.cr`'s note that
      # idling slower is also what takes `App#update`'s `data_version`
      # poll from ~120 file-header reads a second to ~30, narrowing the
      # checkpoint-truncate window a racing `burl-mcp` save can land in.
      # A default that trades a continuous saving and a narrower race
      # for 33ms once per resumption is the wrong way round.
      #
      # What actually changed the calculus is the row itself: this was
      # a number nobody could reach without editing JSON, so getting the
      # default wrong was expensive. It is two clicks now.
      DEFAULT_IDLE_FPS = 15

      # The size burl opens its window at, and the floor a stored size
      # may never take it below (ticket #331).
      #
      # One name for "the size to open at" whether it came from a
      # previous session or from a first run that has none. That is what
      # lets `#remember_window_size!` (app.cr) treat "keep whatever is
      # stored" and "fall back to the default" as one sentence rather
      # than two branches.
      #
      # **1440x900 since #461**, decided by Paul: *"1440 or something,
      # unless the screen is too small"*. The second half of that
      # sentence is not a second feature -- it is #331's monitor clamp
      # in `ui.cr`, which already ran on every stored size and now earns
      # its keep on the default too: the window opens at this pair and
      # is shrunk to the display when the display is smaller. So this
      # constant does not have to be the smallest screen anybody might
      # own, which is the trade the old value was implicitly making.
      #
      # What it replaces is 800x450, the pair `ui.cr` hardcoded at
      # `InitWindow` before #331 moved it here. That number was never a
      # judgement about a comfortable window; it was a literal that
      # nothing had revisited. The one place it *was* load-bearing --
      # the 295 render goldens -- stopped inheriting it in #460 and
      # names its own `HARNESS_WINDOW=800x450`, which is what makes
      # moving this a one-line change rather than a re-photograph of
      # the whole corpus.
      #
      # Nothing about the minimum moves with it. `MIN_WINDOW_*` below is
      # still 500x300, every floating panel's height budget is still
      # written against that, and the render suite still photographs
      # scenarios there. This changes what burl *opens* at, not what it
      # must survive.
      #
      # The floor is `Raylib.set_window_min_size`'s, which `ui.cr` still
      # installs -- from these constants now, so there is one source
      # rather than two literals that agree by luck. It is restated here
      # because this is the only place a window size can arrive from a
      # *file*: `set_window_min_size` constrains a window manager, and
      # constrains nothing at all about a hand-edited
      # `"window_height": 40` on its way into `InitWindow`. #330's
      # settings panel is sized against this floor meaning something --
      # below it the panel goes back over the footer -- so a preferences
      # file must not be able to undercut it.
      DEFAULT_WINDOW_WIDTH  = 1440
      DEFAULT_WINDOW_HEIGHT =  900
      MIN_WINDOW_WIDTH      =  500
      MIN_WINDOW_HEIGHT     =  300

      # The CONTEXT column's width, and the bounds a stored one is
      # clamped to (#451). It lives here rather than in
      # `app_context_pane.cr`, where the fixed `CONTEXT_PANE_W` used to,
      # for the reason `MIN_WINDOW_WIDTH` does: this is now a value that
      # can arrive from a *file*, and the clamp on a hand-edited number
      # has to sit with the thing that reads the file.
      #
      # **The default is 170 in this commit and #451 is not finished
      # until it is 220.** Paul asked for a wider column; the widening
      # is a second commit, deliberately, and the reason is worth
      # keeping because the ticket and note 81 both got it wrong:
      # **220 is not a change to the column, it is a 50px change to the
      # body pane.** They share one row, so every scenario whose prose
      # wraps re-flows and every scripted click aimed at a literal pixel
      # in the editor may land somewhere else. Recording that found 65
      # of the 298 render scenarios refusing their goldens, 7 of them
      # because a gesture had genuinely stopped doing what it was
      # written to do. That is its own commit's worth of work and its
      # own diff to read; bundling it here would have hidden those 7
      # among 55 that merely re-flowed.
      #
      # So this commit ships the mechanism -- resizable, clamped,
      # remembered -- at the width the column has always had, and moves
      # no golden at all.
      #
      # **170 is also the floor, and that is not a second design.** It
      # is what every committed golden and #441's three-button lens row
      # were fitted to: 158px inside, once `CONTEXT_PAD` is taken off
      # either side (`app_code.cr`'s `EXTENSION_PER_ROW`). A window too
      # narrow to grant the stored width falls back to *this* -- a
      # geometry the whole corpus has already been drawn at -- rather
      # than to some narrower number nothing has ever been drawn at and
      # no rule covers. When the default becomes 220 the floor stays
      # here, which is what makes a squeezed window fall back to a
      # picture that already exists.
      #
      # The ceiling is the tree splitter's own 700, by symmetry rather
      # than from a measurement: the two are the same gesture on
      # opposite edges of one row. It is not the *binding* ceiling at
      # any given moment -- that one depends on the window and is
      # `Layout.context_pane_width`, which is what stops a wide column
      # from eating the editor.
      DEFAULT_CONTEXT_PANE_W = 220
      MIN_CONTEXT_PANE_W     = 170
      MAX_CONTEXT_PANE_W     = 700

      # --- #494: how many rows a bounded CONTEXT section shows ----------
      #
      # Note 81 §3 bounds every CONTEXT list and §14 Q5 decides the bound
      # is configurable **both** ways -- the section header's right-click
      # and a row in the settings panel, writing one value. 5 is the
      # default (Paul, 2026-09-10), and #493 shipped it as a constant in
      # `app_context_pane.cr`; this is that constant becoming a setting.
      #
      # **Keyed by region id, never by position**, which is #492's reason
      # exactly: `context.backlinks` survives a section being inserted
      # above it and `"section 2"` would silently start configuring
      # something else.
      #
      # Here rather than in the `.burl`, and #494's own ticket makes the
      # argument: a row count is something the app is *told*, not
      # something it *observes*, so ADR-0040 §1's ratified boundary
      # clause would put it inside the hash if it were ever a per-file
      # pin. It is not one -- it is a `Settings` value like
      # `context_pane_width`, and that is deliberate. Per-file row counts
      # would be a #49 slice and a decision for Paul.
      DEFAULT_CONTEXT_SECTION_ROWS =   5
      MAX_CONTEXT_SECTION_ROWS     = 200
      # `0` is **all**, stored rather than derived because "unbounded"
      # has to survive a round trip through JSON as a number.
      # `#context_section_rows_for` is the only reader that knows this
      # and it hands back an `Int32?`, so nothing above it has to.
      CONTEXT_SECTION_ROWS_ALL = 0
      # What the header menu offers, in the order it draws them
      # (note 81 §11 item 8: `Show 5 / 10 / 20 / all`).
      CONTEXT_SECTION_ROW_CHOICES = [5, 10, 20, CONTEXT_SECTION_ROWS_ALL]

      # What the panel's spinner may write (#330).
      #
      # The ceiling is `Pacer::ACTIVE_FPS`: an idle target above the
      # active one is not a faster window, it is a window whose "idle"
      # state is a different kind of nothing, and raylib would simply be
      # asked for a frame time it never delivers. The floor is 1 rather
      # than 0 because 0 is a division inside raylib's frame pacing --
      # the same bound `Pacer` clamps to and for the same reason, and
      # the two are deliberately not one bound: this one is what a
      # control may produce, that one is what a hand-edited file may
      # not.
      MIN_IDLE_FPS =  1
      MAX_IDLE_FPS = 60

      # How many recently-opened databases are remembered (ticket #11).
      #
      # Bounded on *both* sides of the file, deliberately.
      # `#record_recent!` trims on write, which is what keeps the list
      # from growing without limit across a long life of the config
      # file; `#existing_recent_paths` trims again on read, which is
      # what keeps a hand-edited (or future-version) `settings.json`
      # holding fifty entries from producing menu rows whose
      # `open-recent:n` action does not exist -- `app_file_menu.cr`'s
      # dispatch *raises* on an entry naming an unknown action, and a
      # preferences file must never be able to reach that.
      #
      # 8 rather than a rounder 10 or 20, and **the reason it is 8 has
      # changed underneath it** (#191). It used to be arithmetic: the
      # menu it feeds opens *upward* from the footer at
      # `FILE_MENU_ROW_H` (22px) a row, a 300px window leaves 280px of
      # content, so twelve rows is the hard ceiling and eight left the
      # panel comfortably inside it at the smallest size burl can be.
      # That ceiling is gone -- `App#open_menu_with` measures the menu
      # against the window now and pages what will not fit -- so this
      # number has stopped being a size and gone back to being a policy.
      #
      # Left at 8 as that policy, on the half of the original reasoning
      # that never depended on a window: it is about as many databases as
      # anyone actually cycles between, and past that the list stops
      # being "recent" and starts being a filesystem the file browser
      # already does better. Raising it is a question about what
      # "recent" means, not about pixels.
      MAX_RECENT_PATHS = 8

      # Longest recent-database label a `FILE_MENU_WIDTH` (160px) row
      # can hold at `MENU_FONT_SIZE` (16px) -- "Export Markdown..." is
      # 18 characters and is the widest label the system menu already
      # draws, so it is the measured budget rather than a guess.
      #
      # **The sentence that used to follow is no longer true, and was
      # the whole of #342.** It said `draw_popup_entries` (app_draw.cr)
      # does not clip, so a longer name would paint straight out of the
      # menu's own box -- which was correct, and made this constant the
      # only thing in the app that knew a menu row had a width at all.
      # It knew it for one of the fifteen rows. Every label the menu
      # itself builds went past it unmeasured, and ADR-0037's
      # "Export without attachments..." duly painted 36px of itself on
      # the tree pane. `#draw_popup_entries` truncates against
      # `PopupMenu#width` now, and the render suite fails any frame
      # where it had to.
      #
      # So this stays as a *policy* rather than as the clip it was
      # standing in for: 18 characters is where a remembered filename
      # stops being readable, and cutting it here keeps the head (see
      # `.truncate_recent` -- file names differ at the front), where the
      # drawing's own fallback would cut it in whatever place the pixels
      # ran out. Raylib-free and specced, which the drawing is not.
      RECENT_LABEL_MAX_CHARS = 18

      # Databases this burl has had open, most recent first, absolute,
      # deduplicated, and capped at `MAX_RECENT_PATHS`.
      #
      # ## Why it is a field here rather than a file of its own
      #
      # It is not a preference, and that was the argument for keeping it
      # separate. Everything else about it says otherwise: it is
      # per-person rather than per-document (which is the *whole* rule
      # deciding what lives beside the `.burl` and what lives in XDG
      # config -- see this class's own header), it wants exactly the
      # path resolution this class already does, exactly the
      # `BURL_UI_SETTINGS` override every test hook here already uses,
      # and exactly the "a corrupt file costs the setting, not the app"
      # tolerance `.load` already extends. A second file would have had
      # to reproduce all four, and the only thing it would have bought
      # is that the word "settings" stays literally true.
      #
      # Absolute paths, expanded on the way in: the same database
      # reached as `./notes.burl` and as `~/notes.burl` is one entry,
      # and a relative path recorded from one working directory is a
      # different (probably nonexistent) file from another.

      # Defaults live on the declarations, not only in `#initialize`, and
      # that is load-bearing for more than brevity: `JSON::Serializable`
      # falls back to an instance variable's default when the key is
      # missing, and raises when there is none. Without these, the first
      # run after this change would fail to parse every settings.json
      # ever written by the previous version (which holds `font_size`
      # alone) instead of picking these up. Covered by a spec that loads
      # exactly that older file.
      property font_size : Int32 = DEFAULT_FONT_SIZE
      property autosave_interval_seconds : Int32 = DEFAULT_AUTOSAVE_INTERVAL_SECONDS
      property save_on_close : Bool = DEFAULT_SAVE_ON_CLOSE
      property wrap_at : String = DEFAULT_WRAP_AT
      property theme : String = DEFAULT_THEME
      property fill_columns : Int32 = DEFAULT_FILL_COLUMNS
      property attachment_link_threshold_mb : Int32 = DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB
      property tab_size : Int32 = DEFAULT_TAB_SIZE
      property image_scale_percent : Int32 = DEFAULT_IMAGE_SCALE_PERCENT
      property spellcheck : Bool = DEFAULT_SPELLCHECK
      property keep_place : Bool = DEFAULT_KEEP_PLACE
      property composite_frames : Bool = DEFAULT_COMPOSITE_FRAMES
      property idle_fps : Int32 = DEFAULT_IDLE_FPS
      # Plan 186, REVIEW 1532 (Paul: Q1 "Approved as drawn", Q5 "settings.json,
      # per machine, like Idle fps"): how often an animated decoration may
      # redraw, and how long after the last input it keeps moving.
      # `AnimationGate` reads both (`App#apply_animation_settings!`).
      property animation_fps : Int32 = DEFAULT_ANIMATION_FPS
      property animation_stop_seconds : Int32 = DEFAULT_ANIMATION_STOP_SECONDS
      property show_note_ids : Bool = DEFAULT_SHOW_NOTE_IDS
      # Plan 1857 G4: the contrast floor's level (settings_ground_contrast.cr).
      # A file can pin it, so `#ground_contrast` below is the effective value.
      property ground_contrast : String = DEFAULT_GROUND_CONTRAST

      # #563, ADR-0044 §4: the collector's address is per machine and
      # never in the `.burl`. These three live here, beside `font_size`
      # and the rest of what follows the person rather than the
      # document, and defaults are on the declarations for the same
      # `JSON::Serializable` reason given above -- without them, the
      # first run after this change would fail to parse every
      # `settings.json` written before it.
      #
      # **Deliberately absent from `PINNABLE` below, and from
      # `Burl::FileSettings::PORTABLE_KEYS`/`NON_SETTINGS_KEYS`, and that
      # is a decision rather than a thing not yet done.** ADR-0040 §1's
      # boundary clause is what `PORTABLE_KEYS` enforces: a pin is *"a
      # statement a person makes about the file"*, and its own stated
      # refusals -- "a pane width the app observed... a frame rate that
      # belongs to this GPU" (`file_settings.cr`) -- are exactly the
      # category a collector's LAN address and a path to a private CA
      # fall into. Either would point at nothing on the next machine,
      # which is the same half-working key ADR-0040 §4 refuses
      # `theme = "custom"` for. `settings_spec.cr`'s
      # `PINNABLE + NON_SETTINGS_KEYS == PORTABLE_KEYS` assertion stays
      # green precisely because nothing here was added to any of the
      # three lists -- that is confirmation, not an oversight for a
      # later commit to fix.
      #
      # `tracing_endpoint` is the collector's OTLP/HTTP address (Paul's
      # own example is `http://lenovo-server:4318`). Resolving it
      # against the OpenTelemetry environment variables and burl's own
      # `BURL_TRACE*` overrides is `Burl::Trace::Resolution`
      # (`backend/src/burl/trace_resolution.cr`), not this class --
      # `Settings` holds only what a person typed into the
      # not-yet-built panel row, on the same terms `wrap_at` holds only
      # what a person picked from its dropdown.
      #
      # `tracing_ca_file`'s `~` is expanded by the getter below, the way
      # `#record_recent!` expands a database path on the way in --
      # `#expand_tilde`'s own comment says why.
      property tracing_enabled : Bool = false
      property tracing_endpoint : String = ""
      property tracing_ca_file : String = ""

      # Plan 247, WIRECOMPRESS: ask a host to gzip the snapshot this machine
      # pulls. Read by `Serve::WireSetting`; no panel row. Declared here so
      # that saving the file keeps it.
      property wire_gzip : Bool = false

      # `~` and `~/...` expand against the real home directory; anything
      # else -- absolute, relative, empty -- passes through untouched.
      #
      # `File.expand_path` does **not** do this (checked against
      # `crystal eval`, not assumed: it resolves `.`/`..` against the
      # current directory and leaves a leading `~` exactly as typed), so
      # a hand-typed `~/certs/ca.pem` would otherwise reach OpenSSL's
      # loader as a literal path that exists on no machine at all. This
      # overrides the plain getter `property` generated above, the same
      # way `#font_size` below overrides its own for a different reason
      # (a pin); the setter it generated is untouched, so `@tracing_ca_file`
      # still holds exactly what was typed and `#to_json` still writes
      # that, not the expansion.
      #
      # `backend/src/burl/trace_settings.cr` spells this same nine-line
      # method a second time, because it cannot see this class
      # (`backend/` depends on neither `ui/` nor raylib) and reads the
      # identical `settings.json` for `burl-mcp`. `ui/spec/trace_settings_spec.cr`
      # holds the two path rules together; nothing holds these two
      # method bodies together beyond both being nine lines copied from
      # the same ADR-0044 §4 sentence, on `THEME_OPTIONS`'s terms for
      # `Theme::ALL`.
      def tracing_ca_file : String
        self.class.expand_tilde(@tracing_ca_file)
      end

      # What was actually typed, before the expansion above (#563 S6b).
      #
      # The Tracing panel's field is the way *in* to this setting and the
      # getter above is the way out, so the panel seeds from the raw
      # value: a person who typed `~/.config/burl/observability-ca.crt`
      # and reopened the panel would otherwise find their home directory
      # spelled out in the box, and the panel's next save would persist
      # that -- the expansion leaking back into the very file it was
      # written to keep out of. `#to_json` writes `@tracing_ca_file` for
      # the same reason.
      #
      # There is no counterpart for `tracing_endpoint`, which is not
      # expanded at all, and none for `font_size`, whose override is a
      # *pin* -- a different effective value rather than a rendering of
      # the same one.
      def tracing_ca_file_typed : String
        @tracing_ca_file
      end

      def self.expand_tilde(path : String) : String
        return path if path.empty?
        return path unless path == "~" || path.starts_with?("~/")
        home = Path.home.to_s
        path == "~" ? home : File.join(home, path[2..])
      end

      # ## Pinned for this file (ADR-0040 §4, ticket #49)
      #
      # The top of the chain `file > settings.json > default`, kept as an
      # overlay on this object rather than as a second object: `@pins`
      # holds what the open `.burl` pins, and the four getters below
      # consult it before their own field. Every one of the ~70 readers
      # of `font_size`/`wrap_at`/`theme`/`tab_size` across the UI sees
      # the *effective* value without knowing a file can pin one, which
      # is the whole reason the chain lives here and not at the call
      # sites.
      #
      # **Never serialised.** `JSON::Field(ignore: true)` is what keeps
      # a pin out of `settings.json`: the per-user file goes on holding
      # what follows the person, the `.burl` holds what travels with the
      # file, and `#save` cannot blur the two because it never sees the
      # overlay. `App` fills it from `Burl::FileSettings` when a database
      # opens and replaces it when another does.
      #
      # A pinned value the overlay cannot read -- a hand-edited or
      # future-version `value` -- is skipped, so the key degrades one
      # step down the chain rather than failing: the stance
      # `#wrap_columns` already takes for a bad `wrap_at` in the per-user
      # file, applied to the file's layer.
      #
      # `PINNABLE` spells `Burl::FileSettings::PORTABLE_KEYS` for itself,
      # on the same terms `THEME_OPTIONS` spells `Theme::ALL`: this file
      # has no dependencies past `json` and keeps it that way, and
      # `settings_spec.cr` asserts the two lists agree.
      PINNABLE = %w[font_size wrap_at tab_size theme ground_contrast]

      # The one theme id a file cannot pin: its colours live in
      # `custom_theme` here and would not travel with the name.
      # `Burl::FileSettings#set!` refuses it at the write; this is the
      # read side declining to honour one that arrived anyway.
      CUSTOM_THEME_OPTION = "custom"

      @[JSON::Field(ignore: true)]
      @pins : Hash(String, String) = {} of String => String

      def pins : Hash(String, String)
        @pins
      end

      def pins=(rows : Hash(String, String)) : Nil
        @pins = rows.dup
      end

      def pin!(key : String, value : String) : Nil
        @pins[key] = value
      end

      def unpin!(key : String) : Nil
        @pins.delete(key)
      end

      def pinned?(key : String) : Bool
        @pins.has_key?(key)
      end

      # The effective values: the file's pin where it is readable, the
      # person's field otherwise. These replace the getters `property`
      # generated above; the setters and `#to_json` still see the field.
      def font_size : Int32
        if pinned = @pins["font_size"]?
          if size = pinned.to_i?
            return size.clamp(MIN_FONT_SIZE, MAX_FONT_SIZE)
          end
        end
        @font_size
      end

      def wrap_at : String
        if pinned = @pins["wrap_at"]?
          return pinned if WRAP_AT_OPTIONS.includes?(pinned)
        end
        @wrap_at
      end

      def theme : String
        if pinned = @pins["theme"]?
          return pinned if THEME_OPTIONS.includes?(pinned) && pinned != CUSTOM_THEME_OPTION
        end
        @theme
      end

      def tab_size : Int32
        if pinned = @pins["tab_size"]?
          if size = pinned.to_i?
            return size.clamp(MIN_TAB_SIZE, MAX_TAB_SIZE)
          end
        end
        @tab_size
      end

      def ground_contrast : String
        if pinned = @pins["ground_contrast"]?
          return pinned if GROUND_CONTRAST_OPTIONS.includes?(pinned)
        end
        @ground_contrast
      end

      # The effective value of a pinnable key as the text a pin stores
      # -- what "pin this" writes, and what `settings.json` would hold
      # for the same key.
      def effective(key : String) : String?
        case key
        when "font_size"       then font_size.to_s
        when "wrap_at"         then wrap_at
        when "theme"           then theme
        when "tab_size"        then tab_size.to_s
        when "ground_contrast" then ground_contrast
        end
      end

      # The `#rrggbb` values the `"custom"` scheme draws (seventeen
      # since #173, sixteen in a file written before it), and
      # the id of the scheme they were forked from (ticket #166).
      #
      # **Hex strings rather than packed integers or decimal triples,
      # and that is an interoperability decision rather than a
      # formatting one.** base16 schemes are published as hex, the
      # editor's own text field takes hex, and `Theme::RGB.hex` /
      # `#to_hex` already speak it. A `settings.json` written here can
      # be diffed by eye against the `.yaml` a scheme came from -- which
      # is the same argument `theme.cr` makes for transcribing its
      # shipped schemes as hex rather than as triples. It is also what
      # keeps this out of **#145**'s way: that ticket puts a theme in
      # the `.burl` at schema v8, and sixteen hex strings are something
      # it can carry across unchanged rather than a representation it
      # would have to reinterpret.
      #
      # Empty means "never edited", which is why it is an empty array
      # rather than `nil`: `JSON::Serializable` falls back to the
      # declaration default for a key that is not there, and every
      # `settings.json` on disk today is missing this one. A file whose
      # array is the wrong length, or holds something that is not a
      # colour, is ignored exactly as hard -- see `#custom_theme_hexes`,
      # and `#wrap_columns` for the same tolerance applied to the same
      # hazard (this is a file a person can hand-edit).
      #
      # `custom_theme_parent` is what carries **attribution** through a
      # fork. A scheme edited out of Solarized Light is still MIT and
      # still Ethan Schoonover's, `Theme.derive` is what says so, and a
      # scheme id is all this file has to store for it to.
      #
      # Deliberately not constructor parameters, like `recent_paths`
      # below: these are what an editor writes, not values anybody
      # builds a `Settings` with.
      property custom_theme : Array(String) = [] of String
      property custom_theme_parent : String = DEFAULT_THEME

      # Your own keys (plan 1501 slice 3-1), ADR-0057 §2's first layer:
      # `"<mode>:<chord>" => action`, with the chord in `Keys::ChordText`'s
      # normal form and an empty action unbinding the chord in that mode.
      # Nil, and absent from the file, until a key is changed, so every
      # settings.json today reads as "no keys of mine". A row the layer
      # cannot use is ignored and left in the file (`Keys::Layer.entries`).
      property key_overrides : Hash(String, String)? = nil

      # The custom scheme's `burl01` (the chrome's dark ink, #250), as
      # `#rrggbb`, or nil when it never chose one. Stored because it is
      # NOT among the seventeen hexes, and recovering it from the parent
      # alone is only right while the parent id still resolves -- a
      # hand-edited, renamed or foreign id used to hand a fork of One Light
      # BURL's #505050. Read through `#custom_theme_burl01_hex`.
      property custom_theme_burl01 : String? = nil
      # The custom scheme's `burl02` (the chrome's error ink), as `#rrggbb`,
      # or nil when it never chose one. Stored for `burl01`'s reason: it is
      # not among the seventeen hexes either. Read through
      # `#custom_theme_burl02_hex`.
      property custom_theme_burl02 : String? = nil
      # The custom scheme's `burl03` (the remark ink), as `#rrggbb`, or nil
      # when it never chose one. Stored since the theme editor's third row
      # edits it (plan 1857, theme item 5c, A); a file from before then has
      # none, and `Theme.restore` reads the parent's. Read through
      # `#custom_theme_burl03_hex`. A burl that predates the key ignores it
      # on load, and its save writes back only the keys it changed, so
      # the key survives it.
      property custom_theme_burl03 : String? = nil
      # The custom scheme's control fill, outline and text (`burl04`-`burl06`),
      # stored as `burl03` is, since the theme editor's fourth row edits them
      # (plan 1857, THEME-5B). Read through `#custom_theme_control_hexes`.
      property custom_theme_burl04 : String? = nil
      property custom_theme_burl05 : String? = nil
      property custom_theme_burl06 : String? = nil
      # The custom scheme's behaviour fields that differ from its parent's,
      # by name (`Theme::Behaviour`), or nil when none do. Laid over the
      # parent's field by field by `Theme.restore`.
      property custom_theme_behaviour : Hash(String, Bool)? = nil
      # See the long note above `MAX_RECENT_PATHS` for why this rides
      # here. Deliberately *not* a constructor parameter, unlike every
      # other property on this class: those are values a caller might
      # reasonably want to build a `Settings` with, and this is a log
      # the app appends to, never something anyone constructs. The
      # declaration default is what `JSON::Serializable` falls back to
      # for a `settings.json` written before this field existed, which
      # is every one on disk today.
      property recent_paths : Array(String) = [] of String
      # The size the window was last *closed* at, so the next run can
      # open at it (ticket #331) -- specifically the last size it was
      # seen at while it was not maximised, which is a distinction
      # `App#restored_window_size` owns and this field only stores.
      #
      # Here rather than in the `.burl` for this class's founding
      # reason, and more literally than most of its neighbours: a window
      # size describes a person and the screen in front of them, not a
      # document. Two people opening one shared `.burl` on a laptop and
      # a 4K monitor must not fight over it, and the same person's two
      # databases should not disagree about how big burl is.
      #
      # Deliberately not constructor parameters, on `recent_paths`'
      # standard directly above: the parameters are values a caller
      # might reasonably build a `Settings` with, and this is something
      # the app observes and writes down. It is not a settings-panel row
      # either, for the same reason -- nobody types their window size
      # into a form, they drag a corner. `#set_window_state!` is the only
      # writer that should ever run.
      #
      # **Nil until a window has actually been seen at a size** (Open
      # 359), on `context_section_rows`' reasoning below: a default
      # written into the file is a decision nobody made, and it outlives
      # the default. These were plain `Int32`s, so *every* save --
      # `App#record_recent_database!` runs one on every launch -- wrote
      # the default out as though somebody had chosen it. Paul's file
      # held 800x450, #331's default, because a first launch maximised
      # straight away saved it that way, and #461 moving the default to
      # 1440x900 could not reach a file that already named the old one.
      # `JSON::Serializable` leaves a nil out of the file, so an
      # unobserved size stays unwritten and `#window_size` answers
      # whatever the default is *now*.
      property window_width : Int32? = nil
      property window_height : Int32? = nil
      # Whether the window was maximised when burl last closed (Open
      # 359), beside the size rather than instead of it: the size above
      # is the *restored* one, what un-maximising returns to, and a
      # maximised window's own size is never written. Nil for the size's
      # reason, and read as false.
      property window_maximized : Bool? = nil

      # Set once this process has written the window state; never
      # serialised. See `#save` for what it guards.
      @[JSON::Field(ignore: true)]
      @window_state_set = false

      # #451's column width, beside the window size for the reason
      # given directly above: it is something the app observes the user
      # doing and writes down, not a row anybody types a number into.
      property context_pane_width : Int32 = DEFAULT_CONTEXT_PANE_W

      # Which side the CONTEXT column shows, its header's `CONTEXT |
      # HISTORY` switch (plan 285 HV2, REVIEW 2138 item 1), and whether
      # HISTORY's list holds the notes under the selected one (item 4,
      # on by default). Remembered for the column's width's reason. The
      # sides are in settings_history.cr.
      property context_side : String = CONTEXT_SIDE_CONTEXT
      property history_with_children : Bool = true

      # #494's per-section row bounds, keyed by region id.
      #
      # Sparse on purpose: a section the reader has never configured has
      # no key, and `#context_section_rows_for` answers
      # `DEFAULT_CONTEXT_SECTION_ROWS` for it. Writing every section's
      # default in would make the file claim decisions nobody made, and
      # would freeze today's default into every settings.json the moment
      # it was first opened -- so changing the default later would change
      # it for nobody.
      #
      # Deliberately not a constructor parameter, on `recent_paths`'
      # standard: the parameters are values a caller might reasonably
      # build a `Settings` with, and this is something the app is told
      # and writes down. The declaration default is what
      # `JSON::Serializable` falls back to for every settings.json on
      # disk today, none of which has this field.
      property context_section_rows : Hash(String, Int32) = {} of String => Int32

      # Where each SVG attached from this machine came from (plan 418
      # slice 1b): the folder it was attached from, keyed by
      # `.svg_origin_key` (notebook path, note id, filename). The
      # CONTEXT column's "+ copy its N pictures" row reads it to find the
      # pictures an offer was declined for. Kept here, not in the .burl
      # (coordinator's ruling (b)): the path only means something on this
      # machine, and a copy elsewhere must not carry a dangling local path.
      property svg_origins : Hash(String, String) = {} of String => String

      # The Updates view's window, per notebook (plan 369 slice 3): the
      # tab last chosen, keyed by the notebook's path. Kept here, not in
      # the .burl (ruled 2026-11-06, M1): it is what this person last
      # looked at, which ADR-0040 §1 keeps out of the file.
      property updates_windows : Hash(String, String) = {} of String => String

      # The todo note the Updates view last converted a question into, per
      # notebook (plan 369 slice 5, REVIEW 1587 C-1): its stable id, kept
      # here for `updates_windows`' reason.
      property updates_converts : Hash(String, String) = {} of String => String

      def self.svg_origin_key(notebook : String, note_id : Int64, filename : String) : String
        "#{notebook}\t#{note_id}\t#{filename}"
      end

      def initialize(@font_size : Int32 = DEFAULT_FONT_SIZE,
                     @autosave_interval_seconds : Int32 = DEFAULT_AUTOSAVE_INTERVAL_SECONDS,
                     @save_on_close : Bool = DEFAULT_SAVE_ON_CLOSE,
                     @wrap_at : String = DEFAULT_WRAP_AT,
                     @theme : String = DEFAULT_THEME,
                     @fill_columns : Int32 = DEFAULT_FILL_COLUMNS,
                     @attachment_link_threshold_mb : Int32 = DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB,
                     @tab_size : Int32 = DEFAULT_TAB_SIZE,
                     @image_scale_percent : Int32 = DEFAULT_IMAGE_SCALE_PERCENT,
                     @spellcheck : Bool = DEFAULT_SPELLCHECK,
                     @composite_frames : Bool = DEFAULT_COMPOSITE_FRAMES,
                     @idle_fps : Int32 = DEFAULT_IDLE_FPS,
                     @tracing_enabled : Bool = false,
                     @tracing_endpoint : String = "",
                     @tracing_ca_file : String = "")
      end

      # `BURL_UI_SETTINGS` overrides the real path the same way
      # `BURL_UI_SCREENSHOT`/`BURL_UI_MANIFEST`/`BURL_UI_SCRIPT` already
      # do (see `ui.cr`) -- what lets the render harness isolate every
      # scenario from whatever a real developer's own font size happens
      # to be, instead of a golden silently depending on it.
      def self.default_path : String
        ENV["BURL_UI_SETTINGS"]? || File.join(config_dir, "settings.json")
      end

      # `Platform`'s since #94, which forwards to `Burl::Paths` -- the
      # one place the `XDG_CONFIG_HOME`-or-platform-default rule is
      # spelled now, instead of the five that spelled it separately.
      # `BURL_UI_SETTINGS` above still overrides the whole path and is
      # untouched: it is the render harness's isolation, and a base
      # directory is not what it overrides.
      private def self.config_dir : String
        Platform.config_dir
      end

      # The keys `#set_window_state!` writes. See `#save`.
      WINDOW_KEYS = %w[window_width window_height window_maximized]

      # Every key as this process loaded it, after `#normalize!`; nil for
      # a `Settings` built rather than loaded. `#save` compares against
      # it to find the keys this process changed.
      @[JSON::Field(ignore: true)]
      @loaded : Hash(String, JSON::Any)? = nil

      # A missing file (first run) or one that is not a JSON object loads
      # as the defaults. A file with one value of the wrong type -- a
      # hand-edited `"show_note_ids": "yes"` -- loads every other key, and
      # the bad one takes its default: `JSON::Serializable` refuses the
      # whole object over one field, so on that refusal each key is tried
      # alone and the ones it refuses are left out. `#save` leaves the bad
      # key's text in the file until the person changes that setting
      # (Paul's ruling on plan 285's SETTINGWRONGTYPE, 2026-10-30).
      def self.load(path : String = default_path) : Settings
        settings = File.exists?(path) ? parse_usable(File.read(path)) : new
        settings.normalize!
        settings.remember_loaded!
        settings
      end

      private def self.parse_usable(text : String) : Settings
        from_json(text)
      rescue JSON::ParseException
        fields = parse_object(text)
        return new unless fields
        from_json(fields.select { |key, value| usable_field?(key, value) }.to_json)
      end

      def self.parse_object(text : String) : Hash(String, JSON::Any)?
        JSON.parse(text).as_h?
      rescue JSON::ParseException
        nil
      end

      private def self.usable_field?(key : String, value : JSON::Any) : Bool
        from_json({key => value}.to_json)
        true
      rescue JSON::ParseException
        false
      end

      # Clamps every ranged number the way its setter does, so a
      # hand-edited `"image_scale_percent": 150` is 100 in memory. The
      # settings panel's spinners clamp what they show to the same range,
      # and every panel setter returns early when the value is unchanged;
      # with the field already clamped, drawing a row is not a change and
      # saves nothing (plan 285's SETTINGCLAMPSAVE,
      # `settings_keep_text_spec.cr`). The file keeps the 150 until the
      # person moves that spinner.
      protected def normalize! : Nil
        set_font_size!(@font_size)
        set_autosave_interval!(@autosave_interval_seconds)
        set_fill_columns!(@fill_columns)
        set_attachment_link_threshold_mb!(@attachment_link_threshold_mb)
        set_tab_size!(@tab_size)
        set_idle_fps!(@idle_fps)
        set_animation_fps!(@animation_fps)
        set_animation_stop_seconds!(@animation_stop_seconds)
        set_ground_contrast!(@ground_contrast)
        set_image_scale_percent!(@image_scale_percent)
        set_context_pane_width!(@context_pane_width)
        set_context_side!(@context_side)
      end

      protected def remember_loaded! : Nil
        @loaded = JSON.parse(to_json).as_h
      end

      # A save rewrites only the keys this process changed since it
      # loaded the file, and leaves every other key's text as the file
      # holds it now: a key burl could not use, a key a newer burl wrote,
      # and a key another burl changed since this one launched. When no
      # key's value differs from the file, nothing is written, so the
      # file stays byte-identical. A changed file is written as compact
      # JSON in the file's own key order; its other keys keep their
      # values, not their whitespace.
      #
      # The window state is written whenever this process set it, even
      # to the size it launched at. Two burls open at once each loaded
      # the size at launch, and the last one closed is the size to
      # reopen at (Open 359, measured under marco: 1100x700 written,
      # then 800x450 again from a burl that had only dragged its column).
      #
      # A `Settings` built rather than loaded counts every key as changed
      # except the window state. When the file is missing or is not a
      # JSON object, the whole object is written.
      #
      # A file that is not a JSON object -- a hand edit with a stray comma
      # -- is moved aside by `.move_aside` before the whole object is
      # written, so the person's text is never written over.
      #
      # The read, the merge and the write happen under `.locked`, so a
      # second burl saving at the same moment reads this one's file
      # rather than the one before it, and both burls' keys land.
      #
      # A write that fails returns false, says why on stderr, and changes
      # nothing in memory: the person's choice stays in effect for this
      # session, and the next save tries the same keys again. The usual
      # cause is a settings.json that home-manager links into the
      # read-only nix store; another is a second burl holding the lock
      # for longer than `LOCK_WAIT`. Callers ignore the result; a failed
      # write is not worth stopping a click for.
      def save(path : String = self.class.default_path) : Bool
        dir = File.dirname(path)
        Dir.mkdir_p(dir) unless Dir.exists?(dir)
        fields = JSON.parse(to_json).as_h
        changed = changed_keys(fields)
        self.class.locked(path) do
          stored = stored_fields(path)
          if stored
            merged = stored.dup
            changed.each do |key|
              if value = fields[key]?
                merged[key] = value
              else
                merged.delete(key)
              end
            end
            # Compared as text: `JSON::Any` calls 16 and 16.0 equal, and a
            # person who chose 16 over a refused 16.0 must still get a write.
            text = merged.to_json
            self.class.replace(path, text) unless text == stored.to_json
          elsif File.exists?(path)
            target, mode = self.class.move_aside(path)
            self.class.replace(target, to_json, mode)
          else
            self.class.replace(path, to_json)
          end
        end
        @loaded = fields
        true
      rescue ex : File::Error | IO::Error
        STDERR.puts "burl: could not save settings to #{path} (#{ex.message}); " \
                    "the change holds for this session only"
        @on_refused.try(&.call(Settings.refusal_reason(ex, path)))
        false
      end

      # Told why when a save is refused (plan 285 SETTINGSATOMIC (4), ruled
      # 2026-11-22 on REVIEW 1604 Q17), so the footer can say the change
      # will not survive a restart. Not serialized, and not a setting:
      # `App` sets it once, after it loads this.
      @[JSON::Field(ignore: true)]
      property on_refused : Proc(String, Nil)? = nil

      # The short reason a refused save gives, in the words the footer
      # shows after "settings not saved - ". A file this user cannot write
      # and a lock another burl would not give up each get a sentence of
      # their own; any other failure gives the system's own reason (the
      # part after the last colon: "read-only file system", "no space left
      # on device"), lower-cased to sit in the line.
      def self.refusal_reason(ex : Exception, path : String) : String
        name = File.basename(path)
        case ex
        when File::AccessDeniedError then "#{name} is not writable"
        when IO::TimeoutError        then "another burl holds #{name}"
        else
          tail = (ex.message || "").split(": ").last.strip
          tail.empty? ? "the write failed" : tail[0].downcase + tail[1..]
        end
      end

      # Replaces the file at `path` with `text`, so that a crash at any
      # point leaves either the old file or the new one. A plain
      # `File.write` truncates first, and a burl killed before the write
      # finished left a short settings.json that loads as the defaults.
      #
      # The text goes to a temporary file, which is then renamed over the
      # file `path` resolves to. Renaming over the resolved file rather
      # than over `path` keeps a symlinked settings.json a symlink, as a
      # dotfiles repository or home-manager makes it. The temporary is
      # beside that resolved file, because a rename is atomic only within
      # one filesystem. It takes the old file's mode before the rename.
      #
      # A file this user cannot write is refused rather than replaced.
      # The rename needs only the directory to be writable, so without
      # this check a settings.json made read-only on purpose would be
      # replaced anyway.
      #
      # A writable file in a directory this user cannot write is written
      # in place, as `File.write` did, because there is nowhere to put
      # the temporary. That case is not crash-safe; refusing it instead
      # would mean its settings never saved at all.
      #
      # The rename gives the file a new inode, created by this user. Only
      # the mode is copied: the owner, group, ACLs, extended attributes
      # and any second hard link stay with the old inode. None of these
      # is expected on a per-user config file.
      #
      # A kill between writing the temporary and the rename leaves the
      # temporary behind; the `ensure` cleans up only a write that
      # raised, and the next save sweeps it once its writer is gone
      # (`AtomicReplace.sweep_temporaries`).
      #
      # `mode` is for a target `.move_aside` has just moved away, so the
      # fresh file keeps the mode the old one had.
      #
      # The mechanics are `AtomicReplace.replace`, shared with the
      # shader-trust store; `.write_text` stays here as this store's seam.
      protected def self.replace(path : String, text : String, mode : File::Permissions? = nil) : Nil
        AtomicReplace.replace(path, text, mode, ->(io : IO, written : String) { write_text(io, written) })
      end

      # Moves the file `path` resolves to, which is not a JSON object, to
      # `<name>.bad-<time>` beside it, and answers the resolved path and
      # its mode for `.replace` to write the fresh file with. For a
      # symlinked settings.json the target moves and the link stays, so
      # the link points at the fresh file. The time sorts as text, and a
      # name that is taken gets `-2`, `-3` and so on (Paul's ruling on
      # plan 285's SETTINGBADJSON, 2026-10-30).
      #
      # The file is read again here rather than trusting `#save`'s read.
      # `.locked` keeps another burl from writing in between, but not a
      # burl built before that lock, which may have moved the file aside
      # and written a fresh one since. A file that now parses is not
      # moved, and the answer is `{path, nil}`, the plain write. A file
      # that cannot be read raises, refusing the save, because moving it
      # aside would call it something it may not be.
      #
      # A file or directory that refuses the move refuses the whole save:
      # writing the fresh file in place, as `.replace` does in a read-only
      # directory, would destroy the text this exists to keep.
      protected def self.move_aside(path : String) : {String, File::Permissions?}
        target = File.realpath(path)
        return {path, nil} if parse_object(File.read(target))
        mode = File.info(target).permissions
        bad = "#{target}.bad-#{bad_name_time.to_s("%Y%m%d-%H%M%S")}"
        begin
          raise File::AccessDeniedError.new("not writable", file: target) unless File::Info.writable?(target)
          bad = link_aside(target, bad)
          File.delete(target)
        rescue ex : File::Error
          reason = ex.os_error.try(&.message) || ex.message
          raise File::Error.new("it is not a JSON object, and moving it aside to #{bad} failed: #{reason}", file: target)
        end
        STDERR.puts "burl: #{target} is not a JSON object, so it was moved to #{bad} " \
                    "and a fresh one is written in its place; copy your edits back from there"
        {target, mode}
      end

      # A hard link, then `.move_aside` deletes the old name: link(2)
      # refuses a name that exists, where rename(2) would replace it. Two
      # burls moving the same file in the same second would otherwise
      # let the second rename the first's fresh file over the .bad file,
      # the only copy of the person's text (burl-support's break pass on
      # SETTINGBADJSON). A dangling symlink at a name counts as taken.
      private def self.link_aside(target : String, base : String) : String
        name = base
        taken = 1
        loop do
          begin
            File.link(target, name)
            return name
          rescue File::AlreadyExistsError
            taken += 1
            name = "#{base}-#{taken}"
          end
        end
      end

      # One method, so `settings_bad_json_spec.cr` can fix the time.
      protected def self.bad_name_time : Time
        Time.local
      end

      # One method so `settings_atomic_spec.cr` can stop a write halfway,
      # in a child process it then kills.
      protected def self.write_text(io : IO, text : String) : Nil
        io.print(text)
      end

      private def changed_keys(fields : Hash(String, JSON::Any)) : Array(String)
        changed = if loaded = @loaded
                    (fields.keys | loaded.keys).reject { |key| fields[key]? == loaded[key]? }
                  else
                    fields.keys - WINDOW_KEYS
                  end
        @window_state_set ? changed | WINDOW_KEYS : changed
      end

      private def stored_fields(path : String) : Hash(String, JSON::Any)?
        self.class.parse_object(File.read(path))
      rescue File::Error
        nil
      end

      # Clamped in the setter because its callers step without looking at
      # the range: the font-increase and font-decrease actions, and the
      # specs' `#increase_font!` and `#decrease_font!` below, add or
      # subtract 1, and at either end this clamp keeps the value in range.
      # The settings panel's font row does not depend on it. raygui's
      # spinner clamps its own value to the range, and typing cannot reach
      # that value (`IMAGE_SCALE_STEP_PERCENT`).
      def set_font_size!(size : Int32) : Nil
        @font_size = size.clamp(MIN_FONT_SIZE, MAX_FONT_SIZE)
      end

      def increase_font! : Nil
        set_font_size!(font_size + 1)
      end

      def decrease_font! : Nil
        set_font_size!(font_size - 1)
      end

      def set_autosave_interval!(seconds : Int32) : Nil
        @autosave_interval_seconds = seconds.clamp(MIN_AUTOSAVE_INTERVAL_SECONDS, MAX_AUTOSAVE_INTERVAL_SECONDS)
      end

      # Clamped in the setter rather than at the call sites, for the
      # reason `#set_font_size!` is: the attachment-threshold-increase
      # and -decrease actions add or subtract 1 without looking at the
      # range. The panel's spinner does not depend on it, because raygui
      # clamps the spinner's value and typing cannot reach it
      # (`IMAGE_SCALE_STEP_PERCENT`).
      def set_attachment_link_threshold_mb!(mb : Int32) : Nil
        @attachment_link_threshold_mb = mb.clamp(MIN_ATTACHMENT_LINK_THRESHOLD_MB, MAX_ATTACHMENT_LINK_THRESHOLD_MB)
      end

      # The fixed column count the body pane should wrap at, or `nil` for
      # "as wide as the pane is" -- the behaviour burl has always had and
      # still the default.
      #
      # Anything unrecognised reads as `nil` rather than raising: this
      # value comes off a JSON file a person can edit, and a typo there
      # should cost the setting, not the app. Same tolerance
      # `Settings.load` already extends to a corrupt file as a whole.
      def wrap_columns : Int32?
        return nil if wrap_at == DEFAULT_WRAP_AT
        columns = wrap_at.to_i?
        return nil unless columns && columns > 0
        columns
      end

      # Which entry of `WRAP_AT_OPTIONS` the current value is -- what
      # `Raygui.dropdown_box` takes and returns. An unknown value shows as
      # "window", matching what `#wrap_columns` does with it.
      def wrap_at_index : Int32
        WRAP_AT_OPTIONS.index(wrap_at) || 0
      end

      # Which entry of `THEME_OPTIONS` the current value is. An unknown
      # id shows as `"burl"` -- the same tolerance `#wrap_at_index` and
      # `#wrap_columns` extend to an unusable `wrap_at`, and for the
      # same reason: this value comes off a JSON file a person can edit,
      # and a scheme somebody removed (or that a newer burl added)
      # should cost the setting, not the app. `Theme.find?` answers nil
      # for that same id, so `App` falls back to `Theme.default` and the
      # dropdown agrees with what is on screen rather than pointing at a
      # scheme that is not being drawn.
      def theme_index : Int32
        THEME_OPTIONS.index(theme) || 0
      end

      # The stored custom scheme's slots, or `nil` if there is not a
      # usable one on disk (ticket #166).
      #
      # All-or-nothing rather than per-slot repair, and that is the
      # point: a scheme with fifteen good colours and one `"blue"` in it
      # is a file somebody edited by hand and got wrong, and quietly
      # substituting a colour for the bad slot would hand them a scheme
      # that is *nearly* what they wrote -- the hardest kind to notice.
      # `nil` puts them back on the parent scheme, which is visibly a
      # different thing and has a cause they can go and look at.
      #
      # **A sixteen-long array is a length, not a hand-edit** (#173).
      # It is what this app itself wrote until the seventeenth slot
      # existed, so rejecting it would throw away every custom scheme on
      # disk to enforce a rule about a slot the user never saw. See
      # `CUSTOM_THEME_SLOTS` for the pair, and `Theme.derive` for what
      # fills the missing one. Fifteen is still nothing.
      #
      # The same tolerance `#wrap_columns` and `#theme_index` extend to
      # a value they cannot use, for the same reason: this file is
      # hand-editable, and a typo should cost the setting rather than
      # the app.
      def custom_theme_hexes : Array(String)?
        size = @custom_theme.size
        return nil unless size == CUSTOM_THEME_SLOTS || size == CUSTOM_THEME_SLOTS_BASE16
        return nil unless @custom_theme.all? { |h| HEX_COLOUR.matches?(h) }
        @custom_theme
      end

      # Store `hexes` as the custom scheme, forked from `parent`.
      #
      # Both halves in one call because they are one fact: a scheme's
      # colours whose attribution nobody recorded is exactly the failure
      # `Theme#author` exists to prevent, and two setters would be two
      # chances to write half of it.
      def set_custom_theme!(hexes : Array(String), parent : String, burl01 : String? = nil,
                            burl02 : String? = nil, behaviour : Hash(String, Bool)? = nil,
                            burl03 : String? = nil,
                            controls : Array(String?) = [nil, nil, nil] of String?) : Nil
        @custom_theme = hexes
        @custom_theme_parent = parent
        @custom_theme_burl01 = burl01
        @custom_theme_burl02 = burl02
        @custom_theme_burl03 = burl03
        @custom_theme_burl04, @custom_theme_burl05, @custom_theme_burl06 = controls[0]?, controls[1]?, controls[2]?
        @custom_theme_behaviour = behaviour
      end

      # Remembers `path` as the most recently opened database (ticket
      # #11). Idempotent: opening the same file twice leaves one entry,
      # moved back to the front.
      #
      # Deletes before it unshifts rather than checking first, which is
      # what makes "already in the list" and "not in it yet" one code
      # path instead of two that have to agree about ordering.
      def record_recent!(path : String) : Nil
        absolute = File.expand_path(path)
        @recent_paths.delete(absolute)
        @recent_paths.unshift(absolute)
        @recent_paths = @recent_paths.first(MAX_RECENT_PATHS) if @recent_paths.size > MAX_RECENT_PATHS
      end

      # Drops `path` from the list.
      #
      # Called on a *confirmed* failure to open, never merely because a
      # file is missing right now -- see `#existing_recent_paths` for
      # why those are different questions.
      def forget_recent!(path : String) : Nil
        @recent_paths.delete(File.expand_path(path))
      end

      # The remembered databases that are actually there, most recent
      # first -- what the menu is built from and what `open-recent:n`
      # indexes.
      #
      # ## Filtered on read, not pruned on write
      #
      # A recent list that offers a deleted file and then raises is
      # worse than no list at all, so something has to happen about
      # paths that have stopped existing. The three candidates were
      # pruning them at save time, marking them in the menu, and this.
      #
      # Pruning on write throws away a fact the app cannot recover: a
      # `.burl` on a USB stick, an unmounted NFS share or an encrypted
      # volume that is simply not open yet is *missing* and *not gone*,
      # and one launch while it happened to be unmounted would forget it
      # permanently. Marking them (a greyed row) is the same policy this
      # menu already rejected for "Import myBase .nyf..." -- a row that
      # cannot do what it says is a claim the build cannot keep -- and
      # it costs a `PopupMenu::Entry` that is not clickable, which is a
      # change to a widget with three consumers.
      #
      # Filtering here keeps the memory across a temporary absence and
      # still never draws a row that cannot be opened. The list stays
      # bounded regardless, because `#record_recent!` bounds it on the
      # way in, so dead entries can never accumulate past
      # `MAX_RECENT_PATHS`.
      #
      # `File.exists?` is deliberately the whole test: "is this openable"
      # is a question only `Database.open` can really answer, and asking
      # it here would mean opening every remembered database to draw a
      # menu. `App#open_recent!` rescues the difference, and *that* is
      # where a path earns `#forget_recent!`.
      def existing_recent_paths : Array(String)
        @recent_paths.select { |path| File.exists?(path) }.first(MAX_RECENT_PATHS)
      end

      # How a recent database is named in the menu: its file name,
      # truncated to fit the row.
      #
      # The basename and not the path, matching the footer's own file
      # zone (`app_footer.cr` draws `File.basename(@db.path)`) -- one
      # answer to "what is this database called", given in both places.
      # A full path does not fit a 160px row at any length worth having,
      # and it is the *tail* of a path that identifies it, which is
      # exactly the half that would be cut.
      #
      # Truncation keeps the head for the opposite reason: file names
      # differ at the front (`notes-2025.burl` / `notes-2026.burl` are
      # the pathological case, and are also why this is documented as a
      # known limit rather than claimed to be unambiguous). ASCII "..."
      # rather than a real ellipsis, for `footer.cr`'s reason (the atlas
      # carries `…` now; the label stays ASCII).
      # Since ticket #22 this is the *uncontested* answer, and
      # `.recent_labels` is what the menu actually calls -- a path whose
      # file name nothing else in the list shares still gets exactly
      # this, which is why the paragraphs above still describe the
      # common case truthfully.
      def self.recent_label(path : String) : String
        truncate_recent(File.basename(path))
      end

      # One label per path, disambiguated only where they collide
      # (ticket #22).
      #
      # `~/work/notes.burl` and `~/personal/notes.burl` drew two rows
      # both reading `notes.burl`, and the only way to tell them apart
      # was to open one. They now read `work/notes.burl` and
      # `personal/notes.burl`.
      #
      # **Only where they collide**, which is the constraint the ticket
      # put on any fix rather than a nicety. The render harness runs in
      # a fresh `mktemp` directory on every run, so a label carrying a
      # parent directory unconditionally would be a different string in
      # every recording and no golden of this menu could exist. Here the
      # common case -- every remembered database named differently --
      # produces the identical basename it always did, and only a
      # genuine collision produces a path-dependent label. The harness
      # never creates one.
      #
      # Deepened a component at a time until the group is distinct
      # rather than jumping to the full path: `a/notes.burl` beside
      # `b/notes.burl` needs one component, and three databases called
      # `notes.burl` under `2024/q1`, `2024/q2` and `2025/q1` need two
      # for some of them and one for others. Each row gets the shortest
      # tail that tells it apart from the rows it is actually confusable
      # with, so nobody reads more path than the ambiguity earned.
      #
      # Terminates on identical paths rather than looping: depth cannot
      # pass the number of components a path has, and two entries that
      # are the same file get the same label, which is the honest answer.
      def self.recent_labels(paths : Array(String)) : Array(String)
        segments = paths.map { |path| path.split('/').reject(&.empty?) }
        depth = Array.new(paths.size, 1)
        loop do
          deepened = false
          (0...paths.size).group_by { |i| recent_tail(segments[i], depth[i]) }
            .each_value do |group|
              next if group.size < 2
              # A group of paths that are *identical* is not ambiguous,
              # it is one file remembered twice, and no amount of extra
              # path will ever separate them -- without this the loop
              # deepens them to their full length and labels one file
              # with its entire path for no benefit. Checked here rather
              # than by deduplicating on the way in because this method
              # is handed whatever the list holds and answers for it.
              next if group.map { |i| segments[i] }.uniq!.size < 2
              group.each do |i|
                next if depth[i] >= segments[i].size
                depth[i] += 1
                deepened = true
              end
            end
          break unless deepened
        end
        (0...paths.size).map { |i| truncate_recent(recent_tail(segments[i], depth[i])) }
      end

      # The last `depth` components of a split path, as one string.
      private def self.recent_tail(segments : Array(String), depth : Int32) : String
        segments.last(depth).join('/')
      end

      # Truncation keeps the *head*, and that is load-bearing in both
      # directions. File names differ at the front
      # (`notes-2025.burl`/`notes-2026.burl` is the pathological case,
      # and is why this is a documented limit rather than a claim of
      # being unambiguous), and since #22 a disambiguating directory sits
      # at the front too -- so the half worth keeping is the same half in
      # either case.
      #
      # ASCII "..." rather than a real ellipsis, for `footer.cr`'s reason
      # (the atlas carries `…` now; the label stays ASCII).
      private def self.truncate_recent(label : String) : String
        return label if label.size <= RECENT_LABEL_MAX_CHARS
        "#{label[0, RECENT_LABEL_MAX_CHARS - 3]}..."
      end

      # Cycles rather than clamps: this is what the panel's keyboard/
      # scripted path steps through, and a two-ended list of four with no
      # way back round would need two verbs to do one thing.
      def set_wrap_at_index!(index : Int32) : Nil
        @wrap_at = WRAP_AT_OPTIONS[index % WRAP_AT_OPTIONS.size]
      end

      # Cycles for the same reason `#set_wrap_at_index!` does, and it is
      # what `"theme-next"` steps through.
      def set_theme_index!(index : Int32) : Nil
        @theme = THEME_OPTIONS[index % THEME_OPTIONS.size]
      end

      # Clamps rather than cycles, which is the opposite of the call
      # above and for a reason: `wrap_at` is a short list of named
      # choices where wrapping round is how you get back, and this is a
      # number on a line where wrapping round from 200 to 20 would be a
      # 180-column jump nobody asked for. A value from a hand-edited
      # file is clamped by the same call, so the setting cannot arrive
      # out of range either.
      def set_fill_columns!(columns : Int32) : Nil
        @fill_columns = columns.clamp(MIN_FILL_COLUMNS, MAX_FILL_COLUMNS)
      end

      # The column a fill actually uses, clamped on read as well as on
      # write and at `.load`. On read too, because the plain
      # `fill_columns=` setter takes any number, and a `0` would reach
      # `Reflow.fill` as a zero-width budget.
      def fill_columns_clamped : Int32
        @fill_columns.clamp(MIN_FILL_COLUMNS, MAX_FILL_COLUMNS)
      end

      # Clamped in the setter for the reason `#set_font_size!` and
      # `#set_attachment_link_threshold_mb!` are: the tab-size-increase
      # and -decrease actions add or subtract 1 without looking at the
      # range. raygui clamps the panel's spinner itself, and typing
      # cannot reach it (`IMAGE_SCALE_STEP_PERCENT`).
      def set_tab_size!(size : Int32) : Nil
        @tab_size = size.clamp(MIN_TAB_SIZE, MAX_TAB_SIZE)
      end

      # The width one Tab actually inserts, clamped on read as well as
      # on write, for `#fill_columns_clamped`'s reason: the plain
      # `tab_size=` setter takes any number, and a `0` would reach the
      # editor as an empty indent string and make Tab silently dead.
      def tab_size_clamped : Int32
        tab_size.clamp(MIN_TAB_SIZE, MAX_TAB_SIZE)
      end

      # That width as the string the editor inserts. One place, because
      # "the indent is spaces" is the soft-tab decision itself and a
      # second `" " * n` somewhere else is where a `\t` would eventually
      # get written by mistake.
      def indent_string : String
        " " * tab_size_clamped
      end

      # #324's idle frame rate, clamped in the setter for the reason
      # `#set_font_size!` is: the idle-fps-increase and -decrease actions
      # add or subtract 1 without looking at the range. raygui clamps the
      # panel's spinner itself, and typing cannot reach it
      # (`IMAGE_SCALE_STEP_PERCENT`).
      #
      # No `#idle_fps_clamped` beside it, deliberately, and the absence
      # is the interesting half. `Pacer#initialize` already clamps what
      # it reads at 1 and has since #326 -- it is the thing standing
      # between a hand-edited file and a division by zero, it says so,
      # and a second read-side clamp here would be a second answer to
      # the same question that could drift from it. `#tab_size_clamped`
      # and `#image_scale_percent_clamped` exist because *nothing* on
      # their read side does this.
      def set_idle_fps!(fps : Int32) : Nil
        @idle_fps = fps.clamp(MIN_IDLE_FPS, MAX_IDLE_FPS)
      end

      # #261's thumbnail scale, clamped here because `.load` runs this
      # on the file's value (`#normalize!`). The panel does not need it:
      # raygui's spinner clamps its own value to the range, typing cannot
      # reach it (`IMAGE_SCALE_STEP_PERCENT`), and `.image_scale_step`
      # clamps too. `#image_scale_percent_clamped` guards the plain
      # `image_scale_percent=` setter, which takes any number.
      def set_image_scale_percent!(percent : Int32) : Nil
        @image_scale_percent = percent.clamp(MIN_IMAGE_SCALE_PERCENT, MAX_IMAGE_SCALE_PERCENT)
      end

      # The percentage the layout actually multiplies by, clamped on
      # read as well as on write -- both, for `#tab_size_clamped`'s
      # reason and with a sharper edge here: `.load` reads JSON straight
      # onto the property, and this value is the *only* thing standing
      # between a hand-edited `settings.json` and the height cap. An
      # `"image_scale_percent": 400` clamped only on write would put a
      # 704-pixel photograph in a body pane, which is precisely the
      # bound #87 refused to make negotiable.
      def image_scale_percent_clamped : Int32
        @image_scale_percent.clamp(MIN_IMAGE_SCALE_PERCENT, MAX_IMAGE_SCALE_PERCENT)
      end

      # The only writer of the remembered window size (#331), clamped up
      # to the floor for the reason every setter above is clamped: the
      # value arrives from outside this class -- a
      # `Raylib.get_screen_width` taken under whatever the window
      # manager decided -- so "the value is in range" has to be a
      # property of the setter rather than of the one caller that
      # happens to exist today.
      #
      # **There is deliberately no upper clamp here.** The ceiling on a
      # window size is the *display*, and the display a size is saved on
      # is not necessarily the display it is restored on -- a size
      # written on a 4K monitor is not wrong, it is simply too big for
      # the laptop it is next opened on. Baking a ceiling into the file
      # would make that a permanent loss (dock the laptop again and the
      # size is still small); applying it at open time, in `ui.cr` where
      # the monitor is knowable, costs nothing and is reversible. So the
      # file keeps the size the person actually chose and the ceiling
      # lives entirely at the point of use.
      #
      # A nil size keeps the size unwritten: a session maximised from its
      # first frame to its last saw no restored size, and must neither
      # invent one nor pin the default as though it were chosen.
      def set_window_state!(width : Int32?, height : Int32?, maximized : Bool) : Nil
        @window_width = width.try { |w| Math.max(w, MIN_WINDOW_WIDTH) }
        @window_height = height.try { |h| Math.max(h, MIN_WINDOW_HEIGHT) }
        @window_maximized = maximized
        @window_state_set = true
      end

      def window_maximized? : Bool
        @window_maximized || false
      end

      # The only writer of the remembered CONTEXT column width (#451),
      # clamped at both ends unlike `#set_window_state!` above -- and the
      # difference is the point rather than an inconsistency. A window
      # wider than any monitor is a size somebody genuinely chose on a
      # display they will plug back in, so the file keeps it and `ui.cr`
      # applies the ceiling at the point of use. A column wider than
      # `MAX_CONTEXT_PANE_W` is not reachable by dragging at any window
      # size on any display, so there is no such value to preserve.
      def set_context_pane_width!(width : Int32) : Nil
        @context_pane_width = width.clamp(MIN_CONTEXT_PANE_W, MAX_CONTEXT_PANE_W)
      end

      # The column width the layout should start from, clamped on read
      # as well as on write and at `.load`: the plain `context_pane_width=`
      # setter takes any number, and a `12` would reach `Layout.pane_row`
      # untouched and draw a column narrower than its own padding.
      #
      # This is the *stored* width and not necessarily the drawn one.
      # What the frame actually gets is this put through
      # `Layout.context_pane_width` against the live window, which can
      # take it back down to `MIN_CONTEXT_PANE_W` on a narrow window
      # without touching what is on disk -- so squeezing burl and
      # widening it again returns the column the person chose.
      def context_pane_width_clamped : Int32
        @context_pane_width.clamp(MIN_CONTEXT_PANE_W, MAX_CONTEXT_PANE_W)
      end

      # How many rows the CONTEXT section with this region id shows, or
      # `nil` for all of them (#494).
      #
      # **`Int32?` rather than a sentinel**, so that `0 means all` is
      # known here and nowhere else. `ContextSection` takes exactly this
      # type for its `bound` and reads nil as "not a bounded list", which
      # is the same shape arriving from a different direction and is why
      # the two fit without a translation step.
      #
      # Clamped on read as well as on write: `.load` does not clamp this
      # hash (`#normalize!`), so a hand-edited `"context.backlinks": -4`
      # would otherwise reach the layout untouched. A negative is read as
      # `all` rather than as 1, because it cannot have been typed as an
      # attempt to say "one row".
      def context_section_rows_for(id : String) : Int32?
        stored = @context_section_rows[id]?
        return DEFAULT_CONTEXT_SECTION_ROWS if stored.nil?
        return nil if stored <= CONTEXT_SECTION_ROWS_ALL
        stored.clamp(1, MAX_CONTEXT_SECTION_ROWS)
      end

      # The only writer. `nil` is `all`.
      #
      # Writes the default explicitly rather than deleting the key when
      # somebody picks 5, and that is deliberate: "I chose 5" and "I have
      # never touched this" are different states, and only the second one
      # should follow the default if the default ever changes.
      def set_context_section_rows!(id : String, rows : Int32?) : Nil
        @context_section_rows[id] =
          rows.nil? ? CONTEXT_SECTION_ROWS_ALL : rows.clamp(1, MAX_CONTEXT_SECTION_ROWS)
      end

      # The size to open at, clamped on read as well as on write, for
      # `#tab_size_clamped`'s reason exactly: `.load` writes JSON
      # straight onto the property and never passes through the setter,
      # so a hand-edited (or future-version) `"window_height": 40` would
      # otherwise reach `InitWindow` untouched. `set_window_min_size`
      # would not save it either -- that constrains a *window manager*,
      # not the size the window is created at.
      #
      # A tuple rather than two methods because it has exactly one
      # caller and it is `window_w, window_h = app.settings.window_size`
      # -- one read of a pair that must not be allowed to come from two
      # different reads.
      def window_size : {Int32, Int32}
        {Math.max(@window_width || DEFAULT_WINDOW_WIDTH, MIN_WINDOW_WIDTH),
         Math.max(@window_height || DEFAULT_WINDOW_HEIGHT, MIN_WINDOW_HEIGHT)}
      end
    end
  end
end

require "./settings_lock"
require "./settings_animation"
require "./settings_ground_contrast"
require "./settings_history"
require "./settings_theme_inks"
