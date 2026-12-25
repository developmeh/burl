require "raylib-cr"
require "./theme"

module Burl
  module UI
    # Every colour burl draws *text* in, named for the role it plays
    # rather than for the pigment it happens to be (ticket #163), and
    # taken from the slots of a `Theme` (ticket #164, extended in #173).
    #
    # Before #163 the eleven roles below were eleven stock `Raylib::`
    # names picked one at a time -- `MD_MARKER = Raylib::DARKBLUE` in
    # `app_markdown.cr`, `:keyword => Raylib::DARKBLUE` in
    # `app_body.cr`'s `TOKEN_COLORS` -- and the interesting thing about
    # that pair is that *nothing recorded whether it was on purpose*.
    # Two reaches into the same small box of names look exactly like a
    # deliberate relationship, so nobody could change a list bullet
    # without first working out whether they were also changing every
    # keyword in every fenced block. That question is what this file
    # answers, and answering it is most of the value here; the rename
    # was the easy half and the format is the second half.
    #
    # **The rule the roles below encode:** one name where two views draw
    # the same *role*, two names where two roles merely landed on the
    # same *value*. So `strong` is a single name used by markdown's
    # `**bold**`, the editing view's `:strong` token and the richtext
    # toolbar's B button, because those three are one idea; while
    # `strong` and `code_string` are two names, because emphasis in
    # prose and a quoted literal in code have nothing to do with each
    # other and the day one of them moves the other must not follow.
    # Same for `marker` and `code_keyword`.
    #
    # Under #164 that stopped being a promise and became a mechanism:
    # the two pairs take **different base16 slots**, so a scheme moves
    # one without the other by construction. `Theme::BURL` holds one
    # `MAROON` in `base09` and another in `base0A`; Solarized Light
    # holds `#cb4b16` and `#b58900`. The coincidence survived contact
    # with a theme, which is exactly what #163 named them apart for.
    #
    # That is not a hypothetical worry. `TOKEN_COLORS` used to hold
    # *copies* of these values rather than references, and the two
    # palettes drifted until pressing Enter on a markdown note
    # recoloured nearly every run on screen (#155). A copied colour is
    # how these things come apart.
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
    # That line is also why v1 ships light schemes only: the furniture
    # is drawn in fixed light-scheme colours, so a dark `base00` would
    # put grey-on-grey chrome around perfectly themed text. Themeing it
    # -- along with raygui's own global style, which the settings panel
    # only reaches into for `TEXT_SIZE` today -- is #171, and a dark
    # scheme waits behind it rather than beside it.
    #
    # **Three cases used to sit close enough to the line to say so
    # where they lived**, because the omission would have read as an
    # oversight. One still does: `md_table_rule_color`/`md_table_column_color` in
    # `app_markdown.cr`, which rules a table rather than writing in it.
    #
    # The other two have crossed. `LINK_DANGLING` came in with #172 as
    # `#link_dangling` -- the only derived role here. #163 kept it out
    # on the grounds that a module of roles is the wrong place for a
    # *value* defined as a relationship to another value; that was
    # right, and it is a function now. See the method.
    #
    # `app_todotxt.cr`'s six came in with #173, and took the longest
    # road of anything in this file. #163 recorded them as six more
    # reaches into raylib's box of names and refused to rename them;
    # #164 read them as roles and found base16 had no room for two;
    # #173 made the room. That view now draws in `text`, `strong`,
    # `marker`, `muted`, `link` and `#qualifier`, and names no colour
    # of its own.
    #
    # `MISSPELLED` stayed behind in `app_body.cr` and is not an
    # oversight either: it draws a squiggle *under* glyphs rather than
    # the glyphs, so it is not on the ink side of the line this section
    # draws at all.
    #
    # ## Roles, not constants, and why the change was forced
    #
    # #163 left these as `CONSTANT`s. They are methods now, and not for
    # tidiness: a constant is fixed at compile time, so a theme picked
    # from the settings panel could not reach it. Everything that reads
    # a colour reads it through here, every frame, from `@@current` --
    # which has exactly one writer (`.current=`, called from
    # `App#set_theme_index!`). One writer is the whole safety argument;
    # see `#token_colors` for the one derived value and why it is
    # rebuilt there rather than invalidated by its readers.
    #
    # **Anything that *caches* a colour has to name the theme in its
    # key.** `BodyMemo`'s header states the general rule ("anything a
    # memoised value reads and this key does not name is a bug"), and
    # `App#structured_body_lines` names `Palette.current.id` in
    # `StructuredKey` for exactly this reason: a themed `StyledLine`
    # array computed under one scheme is wrong under the next one, and
    # the buffer's characters did not change to say so.
    #
    # ## The mapping
    #
    # base16's sixteen slots are a ramp (`base00`-`base07`) plus eight
    # accents (`base08`-`base0F`), and burl's first eleven roles are the
    # page, the body text, the receding grey, and **eight** others. So
    # the ramp takes three roles by name and the accents take the other
    # eight as a bijection -- no accent unused, none doing two jobs.
    # That the counts match exactly is luck, and it is what makes this a
    # mapping rather than a set of compromises.
    #
    # **It is also a full box, which #173 is the bill for.** The luck
    # ran out the moment a twelfth ink turned up that base16 has no word
    # for: a todo.txt `@context`, which is a *qualifier* -- a condition
    # on a thing rather than a name for one. There was no ninth accent
    # to give it and no honest base16 slot to share, so the format grew
    # one slot rather than the mapping bending. `#qualifier` is the only
    # role here that reads a slot base16 does not define, and
    # `theme.cr`'s header is where that decision is argued (base24 was
    # the alternative and lost).
    #
    # Each role below says which slot it took and why, quoting base16's
    # own words for that slot (`theme.cr` carries all sixteen verbatim);
    # `#qualifier` quotes burl instead, and says so. Two slots are
    # genuinely contested and the tie-break is recorded where it was
    # made -- `marker`/`link` over `base08`, and `code`/`code_string`
    # over `base0B`. One role has since been renamed rather than moved:
    # `code_comment` became `#muted` when a done task turned out to be
    # the same role, which is that method's own note.
    module Palette
      @@current : Theme = Theme.default

      # The scheme every role below reads. Set once at startup from
      # `Settings#theme` and thereafter only by `App#set_theme_index!`.
      def self.current : Theme
        @@current
      end

      def self.current=(theme : Theme) : Theme
        @@current = theme
        @@generation += 1
        # Rebuilt here, not invalidated by its readers -- see
        # `#token_colors` for why one mutation site is the whole
        # safety argument. `#link_dangling` is derived state on the
        # same terms and for the same reason.
        @@token_colors = build_token_colors
        @@link_dangling = build_link_dangling
        @@embed_band = build_embed_band
        @@embed_band_dangling = build_embed_band_dangling
        @@code_chip = build_code_chip
        @@embed_band_mark = build_embed_band_mark
        @@seen_added_band = build_seen_added_band
        @@seen_removed_band = build_seen_removed_band
        @@remark_band = build_remark_band
        theme
      end

      # How many times the palette has changed. What anything caching a
      # colour names in its key.
      #
      # **This replaced `Palette.current.id` in `StructuredKey`, and
      # #166 is why it had to.** While a scheme could only be *chosen*,
      # the id was a complete answer: three shipped schemes, three ids,
      # a different id every time the colours moved. A scheme that can
      # be *edited* keeps its id across every one of its sixteen slots
      # changing -- so the key would have said "same theme" while
      # `@body_structured_memo` handed back `StyledLine`s computed in
      # the old colours, and the buffer's characters did not change to
      # say otherwise. That is precisely the failure `BodyMemo`'s
      # header names ("anything a memoised value reads and this key does
      # not name is a bug"), arriving through the one door #164 thought
      # it had shut.
      #
      # A counter rather than a hash of the sixteen values, which is a
      # deliberate trade in the safe direction: two different schemes
      # cannot collide on a counter, and the cost of it not being a
      # fingerprint is that setting the palette to the colours it
      # already has invalidates a memo that did not need it. That
      # happens once, on the frame somebody picks the scheme already
      # selected, and it costs one re-layout.
      #
      # Incremented in `.current=` and nowhere else, which is the same
      # one-writer-by-construction argument `#token_colors` makes: a
      # reader of this counter has nothing to remember.
      def self.generation : UInt64
        @@generation
      end

      # The one place a `Theme::RGB` becomes a `Raylib::Color`, which is
      # the whole of what this module adds to the struct next door.
      # Always opaque: burl draws no transparent text, and a scheme
      # carrying an alpha channel would be offering a value no renderer
      # here knows what to do with (see `Theme::RGB`).
      #
      # Converted per call rather than precomputed into a dozen class
      # variables. A `Raylib::Color` is four bytes with no allocation, a
      # frame asks for a few thousand of them, and `draw_text` is four
      # orders of magnitude more expensive than any of it -- so a second
      # cache would buy nothing and would be a second thing
      # `.current=` has to remember to refresh. `#token_colors` below is
      # cached because a `Hash` genuinely allocates; this does not.
      private def self.color(c : Theme::RGB) : Raylib::Color
        Raylib::Color.new(r: c.r, g: c.g, b: c.b, a: 255_u8)
      end

      # --- the ramp ----------------------------------------------------

      # The page. `base00`, "Default Background", which is the one slot
      # in base16 that needs no argument.
      #
      # Reached through here by `ui.cr`'s `clear_background`, every
      # popup panel that fills itself so the text underneath cannot show
      # through, and `app_manifest.cr`, which publishes it so
      # `ui/spec/render/rules.cr` can fail any frame with a pixel
      # outside a declared region that is not exactly it. That last one
      # is why the manifest emits the *live* value rather than a
      # hardcoded `RAYWHITE`: a theme must not quietly turn every colour
      # assertion in the render suite into a lie.
      def self.background : Raylib::Color
        color(@@current.base00)
      end

      # Body prose. `base05`, "Default Foreground, Caret, Delimiters,
      # Operators" -- the other slot that argues for itself.
      #
      # Also what the *plain* (unformatted) path draws in, deliberately:
      # a markdown note that is one paragraph of prose should render
      # identically whether it went through the markdown producer or
      # not, so the only visible difference is real structure.
      def self.text : Raylib::Color
        color(@@current.base05)
      end

      # **Ink that is meant to recede while staying present.** A comment
      # inside a fence, and a completed todo.txt task. `base03`,
      # "Comments, **Invisibles**, Line Highlighting" -- named, and the
      # third and last role the ramp takes.
      #
      # ## Why it is not called `code_comment` any more (#173)
      #
      # It was, from #163 until #173, and the rename is the whole of what
      # a `[x]` line cost. `app_todotxt.cr`'s `TODO_DONE` was already
      # `GRAY` -- the same *value* base03 holds under `Theme::BURL` --
      # and #164 found that it was the same *thing* as well: base03's
      # second word is "Invisibles", and a done task is the one line in
      # a task list meant to stop competing for attention. Two views,
      # one role, so by this file's own rule they get one name.
      #
      # But `code_comment` was not a name a done task could honestly
      # take. It says "this is a comment, in code", and a completed
      # errand is neither; borrowing it would have been the fabricated
      # relationship #163 spent a ticket removing, re-introduced by a
      # view that happened to want the same grey. So the *role* was
      # renamed to what both readers actually are, rather than the new
      # reader being renamed to what the old one is. `muted` is the
      # sentence base03 has always been drawing: still legible, no
      # longer asking to be read first.
      #
      # The slot did not move and neither did any pixel of a fenced
      # comment. Only the name changed, and the name is the part that
      # was wrong.
      #
      # ## The slot
      #
      # `base03` is where recession lives in every scheme. Worth knowing
      # that light-variant schemes vary wildly in how far they take it:
      # One Light's `base03` is 2.5:1 against its page, and
      # base16-gruvbox-light's is 1.9:1, which is a large part of why
      # gruvbox is not one of the three (`theme.cr`). Mapping to
      # `base04` ("Dark Foreground") instead would read better in the
      # worst schemes and would be wrong -- `base03` is the receding
      # slot, and a scheme whose comments are too faint is a scheme to
      # fix in #166, not a mapping to bend.
      def self.muted : Raylib::Color
        color(@@current.base03)
      end

      # --- prose roles --------------------------------------------------
      #
      # Shared by all three text views on purpose: the structural
      # markdown renderer (`app_markdown.cr`), the editing view's
      # tokenizer (`#token_colors` below) and the richtext toolbar
      # (`app_rich_text.cr`). A reader who has learnt one of burl's
      # formats has learnt the others, and a caret appearing is not
      # supposed to look like the document being swapped out.

      # Headings, at every level. h1 and h2 are also drawn in the bold
      # atlas, h3 and below are not (`App::BOLD_HEADING_MAX_LEVEL`), so
      # below h2 this colour is the whole signal. Colour
      # rather than size does most of the work at `MAX_FONT_SIZE`, where
      # `HEADING_BUMP` has run out of atlas to magnify (see
      # `app_markdown.cr`), and *all* of it in the editing view, which
      # draws on a fixed row grid and cannot make a line taller.
      #
      # **`base0D`**, "Functions, Methods, Attribute IDs, **Headings**".
      # base16 names headings in exactly one slot and this is it; no
      # other role wants it. Uncontested.
      def self.heading : Raylib::Color
        color(@@current.base0D)
      end

      # `**strong**`, the editing view's `:strong`, the richtext B
      # button. Drawn in the bold atlas too since #64 -- the colour
      # stayed alongside the weight because at `MIN_FONT_SIZE` on a
      # 2x-reduced atlas the weight is a stem one pixel wider and the
      # colour is what a reader actually sees.
      #
      # **`base0A`**, "Classes, **Markup Bold**, Search Text
      # Background". Named, and uncontested. It is also the slot most
      # light schemes make yellow, which is the weakest accent a light
      # page has -- see `Theme::SOLARIZED_LIGHT`. Following the slot
      # name anyway is deliberate: the whole reason base16 is worth
      # adopting is that hundreds of schemes agree about what a slot
      # means, and a mapping that chases hue instead of role would work
      # for the three schemes somebody eyeballed and fail for the rest.
      def self.strong : Raylib::Color
        color(@@current.base0A)
      end

      # `*emphasis*`, the editing view's `:emphasis`, the richtext I
      # button. **A colour that now sits alongside a face** -- this said
      # "a colour and nothing else, because there is no oblique atlas to
      # switch to" until #96 loaded one.
      #
      # The colour is kept rather than retired, on exactly the argument
      # `.strong` has carried since #64: at `MIN_FONT_SIZE` on a
      # 2x-reduced atlas the slant is a couple of pixels of shear, which
      # is real but not much, and the colour was never the complaint.
      #
      # **`base0C`**, "Support, Regular Expressions, Escape Characters,
      # **Markup Quotes**" -- and this is the one role whose slot is a
      # second choice rather than a first.
      #
      # base16's named italic slot is `base0E`, "Keywords, Storage,
      # Selector, **Markup Italic**, Diff Changed". Burl cannot have
      # both: `code_keyword` needs `base0E` too, and under
      # `Theme::BURL` emphasis is `DARKPURPLE` while a keyword is
      # `DARKBLUE`, so collapsing them onto one slot would change what
      # burl looks like today. Keywords keep `base0E` because it is
      # `base0E`'s first-listed job and because every scheme tunes that
      # slot for code; emphasis moves. `base0C`'s "Markup Quotes" is the
      # only markup role left, and it is the right family -- a span set
      # apart from the prose around it, which is exactly what emphasis
      # is once it cannot be a slant.
      #
      # The lost slant is not silent here even though it is silent on
      # screen: `theme.cr` says so, and this is the role it costs.
      def self.emphasis : Raylib::Color
        color(@@current.base0C)
      end

      # Markdown's own punctuation: list bullets, the `- - - - -` a
      # horizontal rule is drawn as, the fence lines around a code
      # block. The ink that says "this is markup" rather than "this is
      # what you wrote".
      #
      # **`base0F`**, "Deprecated, **Opening/Closing Embedded Language
      # Tags**" -- and this is the contested half of a two-way tie, so
      # the argument is worth having in full.
      #
      # `base08` names "**Markup Lists**" and a bullet is literally a
      # markup list. `base08` also names "**Markup Link Text**", and
      # `link` below is literally markup link text. Both roles have a
      # spec sentence in the same slot, so the spec does not break the
      # tie; only two whole assignments are consistent, and the choice
      # is between them:
      #
      #   (A) marker=base08, link=base09, code_string=base0B, code=base0F
      #   (B) link=base08, code_string=base09, code=base0B, marker=base0F
      #
      # (B), this one, on two grounds. First, **`base0F` is base16's
      # least agreed-upon slot** -- "Deprecated" is a job many schemes
      # express as something near-strikethrough or near-background, and
      # schemes differ about it more than about any other accent. Of the
      # four roles above, `marker` is the one that draws the least ink:
      # bullets, rules and fence lines are sparse punctuation, while
      # `code` is now the entire body of a `format = 'code'` note
      # (#160). Putting the least predictable slot behind the least ink
      # is the safer half of the trade. Second, `base0F`'s own words are
      # a better fit for `marker` than they look: a fence line *is* the
      # opening and closing tag of an embedded language, and burl draws
      # it with this role.
      #
      # **Equal to `code_keyword` under `Theme::BURL` by coincidence,
      # and the two are now free to move apart because they are two
      # slots.** A list bullet and the word `def` are not the same idea,
      # share no view (one is only ever outside a fence, the other only
      # ever inside one) and were never chosen with reference to each
      # other. Solarized Light separates them; burl's own scheme does
      # not, because that is what burl looks like.
      # **THERE IS NO UNCLAIMED ACCENT. All eight carry a role**, and
      # anybody arriving to add a ninth should know that before
      # designing around one: `base08` link, `base09` code_string,
      # `base0A` strong, `base0B` code, `base0C` emphasis, `base0D`
      # heading, `base0E` code_keyword, `base0F` marker.
      #
      # So a new named colour is a **second role over an existing
      # accent**, not a free slot — and that is a decision about which
      # two ideas may share a hue, which the paragraphs below argue at
      # length. Building one outside the scheme instead is what #164
      # and #172 are about: a constant drained by eye works for the
      # three schemes somebody looked at and fails for the rest.
      #
      # Found the long way in #525, which wanted a salient "you have
      # not agreed to this yet" and had to be told there was nowhere to
      # put it. It shares `base0F` with `#marker`, on this file's own
      # test that the two share no view.
      def self.marker : Raylib::Color
        color(@@current.base0F)
      end

      # Links, both real markdown links and `[[wiki links]]` -- **and,
      # since #173, a todo.txt `+project`.**
      # `#link_dangling` below is this colour dimmed, for a link that
      # points at nothing yet.
      #
      # **`base08`**, "Variables, XML Tags, **Markup Link Text**, Markup
      # Lists, Diff Deleted" -- the other half of the tie decided above.
      # Burl colours the link *text* rather than a URL, which is not a
      # detail: a `[[wiki link]]` has no separate URL to colour at all,
      # so "Markup Link Url" (`base09`) would be naming a thing burl
      # never draws.
      #
      # A `+project` belongs here for the reason #164 gave and then
      # could not act on: it *names a thing*. `+kitchen-remodel` is an
      # outcome you could open a note about and hang ten tasks off, and
      # a tag you would click to see every task carrying it is what a
      # `[[wiki link]]` is. It stops being a link-shaped guess and
      # becomes the same role. The visible cost under `Theme::BURL` is
      # `DARKGREEN` becoming `BLUE`, which is `format-todotxt` moving on
      # purpose -- see `app_todotxt.cr`.
      #
      # Under `Theme::BURL` this is still `BLUE`, because a century of
      # ink and thirty years of browsers say so. Under a base16 scheme
      # it usually is not -- `base08` is red in most schemes and the
      # blue slot is `base0D`, which headings have by name. That is the
      # trade base16 asks for and it is worth stating plainly: the
      # scheme decides the hue, the mapping decides the role, and a
      # mapping that reassigned roles to keep links blue would be
      # picking colours by eye again with extra steps.
      def self.link : Raylib::Color
        color(@@current.base08)
      end

      # A recipe step's words that belong to a verb note -- "Archive both"
      # and "and" in `Archive both box and [[Old]]` -- and that verb's row
      # in the context pane's CALLS (plan 430, VERBLINKS review item 1,
      # VL-A, Paul 2026-11-28). They have to read apart from `link`, which
      # the step's note values already wear, and from the body text.
      #
      # **`base0C`**, the slot `emphasis` reads. A recipe note has no
      # markdown, so the two never meet on one line; a recipe fence in a
      # markdown note keeps its own `code` ink everywhere but the verb's
      # words, and emphasis is not drawn inside a fence. Under
      # `Theme::BURL` this is DARKPURPLE (112, 31, 126).
      def self.verb : Raylib::Color
        color(@@current.base0C)
      end

      # A name a recipe binds, wherever it stands: `late`, `{late}` and
      # `{today}` (plan 430, slice NAMES; burl-coordinator's choice for
      # Paul to try, 2026-12-21, frame names-10). `base0B` is the slot
      # furthest from the text, link, verb and mark inks in every shipped
      # theme. A recipe fence in another note is drawn as a recipe note is, so
      # its names have this ink too (note 2905, Paul's choice C).
      def self.recipe_name : Raylib::Color
        color(@@current.base0B)
      end

      # A todo.txt `@context`: `@phone`, `@errands`, `@desk`. The ink
      # for a token that says *when, where or with what* -- a condition
      # on doing a thing rather than a name for one.
      #
      # **`burl00`**, and it is the only role in this file that reads a
      # slot base16 does not define. `theme.cr`'s header carries the
      # format argument (base24 lost; the slot derives from `base09` for
      # a scheme that carries none) and the getter carries the
      # derivation's; here is why the *role* is not one burl already had.
      #
      # ## Why this is not `link`, when `+project` is
      #
      # #164 read both tags as cross-references and stopped there,
      # because both would then be `base08` and `+home` and `@home`
      # would stop being distinguishable by hue. That is a real
      # distinction and the wall was real -- but the pair is not
      # symmetric, and todo.txt inherited the asymmetry from GTD, where
      # the two notations come from. A **project** is an outcome that
      # needs more than one action: a thing, with its own list, that a
      # burl note could *be*. A **context** is the tool, place or person
      # an action requires. Nobody writes a note called `@phone`;
      # `@phone` is a fact about when `+kitchen-remodel` can be
      # advanced.
      #
      # So one of the pair is a name you can follow and the other is a
      # condition you can filter by, and base16 has a slot for the first
      # and no word at all for the second. That is what makes this an
      # extension rather than a preference: the missing thing is a
      # *role*, not a colour.
      #
      # **Not derived from `link`**, which was the tempting shape given
      # `#link_dangling` below is exactly that. Two reasons, and the
      # second is the one that decides it. `base08` dimmed is already
      # taken -- a dangling link -- so a third ink inside one hue would
      # put two of them on the same value. And a derived role is right
      # only for a role *defined as* a relationship to another one,
      # which is the line this file's `#link_dangling` note draws; a
      # `@context` is not defined in terms of a link, it is its own ink
      # that base16 had no slot for.
      #
      # Under `Theme::BURL` this is `DARKBLUE` -- unchanged, because
      # burl's own scheme carries `burl00` rather than deriving it, and
      # `DARKBLUE` is what a `@context` has been since this view
      # existed. Under a base16 scheme it is `base09`, which is that
      # scheme's literals-and-attributes accent.
      def self.qualifier : Raylib::Color
        color(@@current.burl00)
      end

      # A `[[wiki link]]` that points at nothing yet (ticket #42):
      # `link` above, dimmed. **A derived role, and the only one here
      # that takes no slot of its own.**
      #
      # ## Why it is here now, having deliberately not been in #163
      #
      # This was `App::LINK_DANGLING` in `app_body.cr`, and #163 left it
      # there on an argument worth restating because it was right: "the
      # module of roles is the wrong place for a value whose whole
      # definition is a relationship to another one". That argument is
      # about a **value**. It stopped applying the moment #164 made a
      # role a method, because a value is exactly what this can no
      # longer be -- the thing it names is not a colour but the sentence
      # "the link colour, dimmed", and a `Raylib::Color` constant can
      # only ever hold the answer for one scheme. It held `(120, 140,
      # 170)`, `BLUE` drained by eye, and went on holding it under
      # Solarized Light where a link is `#dc322f` red, so the half of
      # the sentence that says *this is a link* was false for two
      # releases (#172).
      #
      # As a **function** it belongs beside `link`, because that is what
      # it is a function of. Everything else here reads `@@current`
      # every frame through one writer; a rule about a role that lived
      # in another file would be the one colour in burl that could go
      # stale, which is precisely how it did.
      #
      # ## What it says, and what the formula guarantees
      #
      # Two things at once -- *this is a link* (so it keeps the link's
      # hue) and *it goes nowhere yet* (so it is not the colour of one
      # that does). Both of the obvious named answers were taken when
      # #42 picked a colour, and both would have said only one of them:
      # `Raylib::SKYBLUE` is burl's `Chrome.selection`, the band under a
      # selected tree row, so blue text in the colour this app already
      # spells "selected" would be one word saying two things; and
      # `Raylib::GRAY` is what the CONTEXT column dims its `(new)` rows
      # to, which is right *there* because a row in a list is already
      # known to be a link and greying it says the only thing left to
      # say. A run of prose has both things to say.
      #
      # `Theme::RGB#dimmed` says them by taking half the colourfulness
      # out at **constant relative luminance** -- see there for why 0.5
      # and why linear light. The consequence that matters here is that
      # a dangling link is *exactly* as legible against `background` as
      # a live one, on every scheme, including the sixteen slots
      # somebody edits in #166 after we have stopped looking. That is
      # the failure mode #42's comment was already worried about
      # ("paling `BLUE` towards the background is how a dimmed colour
      # ends up unreadable"), answered by construction instead of by
      # eye. `theme_spec.cr` asserts it across all three shipped
      # schemes.
      #
      # **The one input it cannot help**: a scheme whose `base08` is
      # already grey has no colourfulness to remove, so a dangling link
      # and a live one come out identical. Nothing can be done about
      # that without giving up the luminance guarantee -- moving the
      # colour toward the page is the trade, and it is the wrong one,
      # because it buys a distinction in a scheme nobody sensible ships
      # by making every scheme's dangling link harder to read. A
      # grey-linked scheme has bigger problems and the editor's contrast
      # warning (#166) is where they surface.
      #
      # Cached like `#token_colors` and for the same reason: unlike
      # `#color`, this one does real arithmetic (six `pow`s), and a
      # frame asks for it once per drawn link. One writer, `.current=`.
      def self.link_dangling : Raylib::Color
        @@link_dangling ||= build_link_dangling
      end

      private def self.build_link_dangling : Raylib::Color
        color(@@current.base08.dimmed)
      end

      # --- the embed card (plan note 188, slice 1) ----------------------
      #
      # The tinted band an embed, `![[Title::<line id>]]`, is drawn on:
      # another note's line, in place, as a card. Not ink -- a fill behind
      # ink, like the table rules `app_markdown.cr` keeps -- but a role
      # here because it is *made of* two roles and has to follow them:
      # the page, moved a little toward `#link`, so the card reads as
      # "this is somewhere else" in the link's own hue, and on a dark page
      # it lightens rather than vanishing.
      #
      # `Theme::RGB#toward`, the byte-space mix Paul ruled on for the
      # chrome (#250), so a band is exact bytes rather than a float.
      # **7%** is read off frame `T2-embed-nav.svg`, whose band sits
      # 6.5-6.9% of the way from its page to its link colour per channel.
      # Under `Theme::BURL` it is (228, 236, 245).
      #
      # The plan asked for a role "derived from `Palette.panel`", and
      # there is no such role: `def self.panel` appears nowhere in
      # ui/src or raylib-widgets/src (measured 2026-09-26). The
      # coordinator ruled this derivation instead.
      EMBED_BAND_MIX = 7

      # The dangling card's band: the page moved **3%** toward `#text`,
      # which is neutral -- a card that points at nothing drops the
      # link's hue from its fill as `#link_dangling` does from its ink.
      # 3% is `T4-embed-dangling.svg`'s band against its page, and under
      # `Theme::BURL` it gives (240, 240, 240), the frame's exact bytes.
      EMBED_BAND_DANGLING_MIX = 3

      # Cached with one writer, `.current=`, like `#link_dangling`.
      def self.embed_band : Raylib::Color
        @@embed_band ||= build_embed_band
      end

      def self.embed_band_dangling : Raylib::Color
        @@embed_band_dangling ||= build_embed_band_dangling
      end

      private def self.build_embed_band : Raylib::Color
        color(@@current.base00.toward(@@current.base08, EMBED_BAND_MIX))
      end

      private def self.build_embed_band_dangling : Raylib::Color
        color(@@current.base00.toward(@@current.base05, EMBED_BAND_DANGLING_MIX))
      end

      # The row of a fence card that the reference names: the page moved
      # **14%** toward `#link`, twice the band's 7%, so the line cited
      # reads as "this one" inside the whole block the card shows (plan
      # note 188, frame Q6b-3, "B, marked"). (211, 228, 244) under
      # `Theme::BURL`, the frame's bytes. A tint and nothing else -- no
      # weight, no glyph -- so the block still reads as code.
      EMBED_BAND_MARK_MIX = 14

      # Cached with one writer, `.current=`, like `#link_dangling`.
      def self.embed_band_mark : Raylib::Color
        @@embed_band_mark ||= build_embed_band_mark
      end

      private def self.build_embed_band_mark : Raylib::Color
        color(@@current.base00.toward(@@current.base08, EMBED_BAND_MARK_MIX))
      end

      # --- the remark mark (plan 185 S2a) --------------------------------
      #
      # The amber bar an annotated line carries in the body gutter, and
      # the faint "+" an unremarked line shows on hover. `Theme#remark_ink`
      # decides it (`burl03`, or base09), so this is a plain read rather
      # than a cached derivation: there is no arithmetic to save.
      def self.remark : Raylib::Color
        color(@@current.remark_ink)
      end

      # The box of a notice that waits for an answer: the page moved **12%**
      # toward `#remark`, a pale yellow under `Theme::BURL` (REVIEW 3026,
      # drawing 7). A blue one would read as a selected row.
      REMARK_BAND_MIX = 12

      # Cached with one writer, `.current=`, like `#link_dangling`.
      def self.remark_band : Raylib::Color
        @@remark_band ||= build_remark_band
      end

      private def self.build_remark_band : Raylib::Color
        color(@@current.base00.toward(@@current.remark_ink, REMARK_BAND_MIX))
      end

      # --- the code block's language chip (Open line 348) ----------------
      #
      # The fill behind the language a code block's header row names:
      # the page moved **6%** toward `#text`, neutral for
      # `#embed_band_dangling`'s reason -- the chip says what the block
      # is, not where it points, so it takes no hue. The coordinator's
      # mechanics on note 254, and the fill frames L6 and L7 draw: (235,
      # 235, 235) under `Theme::BURL`. Its ink is `#muted`.
      #
      # Its own role rather than `#embed_band_dangling`, whose bytes are
      # close and whose name is wrong: a chip retuned for contrast would
      # otherwise move every dangling card with it.
      CODE_CHIP_MIX = 6

      # Cached with one writer, `.current=`, like `#link_dangling`.
      def self.code_chip : Raylib::Color
        @@code_chip ||= build_code_chip
      end

      private def self.build_code_chip : Raylib::Color
        color(@@current.base00.toward(@@current.base05, CODE_CHIP_MIX))
      end

      # --- what changed since you looked (plan 409 slice 4, ADR-0053) ----
      #
      # One green for an added or a changed line and one red for a
      # removed one -- the frames' rule, approved with F2 and F2g: "added
      # and changed lines share one green; only removal is red". The inks
      # are base16's own diff slots where burl has not taken them for
      # something else: **`base0B`**, "... Diff Inserted", and
      # **`base09`**, the literals slot, which is maroon under
      # `Theme::BURL` (`base08`, "Diff Deleted", is a link blue here).
      # The bands are the page moved **12%** toward each, the gutter tint
      # of F2g (c) and the changes view's row tint (F4b): (216, 230, 221)
      # and (238, 220, 222) under `Theme::BURL`, against the frames'
      # multiplied (211, 231, 211) and (236, 211, 211). A tint over the
      # page, so on a dark page it lightens rather than vanishing.
      SEEN_BAND_MIX = 12

      def self.seen_added : Raylib::Color
        color(@@current.base0B)
      end

      def self.seen_removed : Raylib::Color
        color(@@current.base09)
      end

      # Cached with one writer, `.current=`, like `#link_dangling`.
      def self.seen_added_band : Raylib::Color
        @@seen_added_band ||= build_seen_added_band
      end

      def self.seen_removed_band : Raylib::Color
        @@seen_removed_band ||= build_seen_removed_band
      end

      private def self.build_seen_added_band : Raylib::Color
        color(@@current.base00.toward(@@current.base0B, SEEN_BAND_MIX))
      end

      private def self.build_seen_removed_band : Raylib::Color
        color(@@current.base00.toward(@@current.base09, SEEN_BAND_MIX))
      end

      # --- code roles ---------------------------------------------------
      #
      # The four kinds `body_tokens.cr` emits inside a fenced block, and
      # the base the rest of the fence is drawn in. These are picked to
      # be legible *against each other* inside a block of `code`, which
      # is the background they actually have -- not against `text`.

      # Inline `code`, and the base colour of a fenced block: everything
      # the tokenizer did not claim as one of the three kinds below.
      # Both views use it as the fallback for a token kind they have
      # never heard of, so an unrecognised kind degrades to "this is
      # still code" rather than to "this is prose".
      #
      # **`base0B`**, "Strings, Inherited Class, **Markup Code**, Diff
      # Inserted" -- the second contested slot, and the same shape as
      # the first: `base0B` names both "Markup Code" (this role,
      # exactly: inline `` `code` `` is a markdown code span) and
      # "Strings" (`code_string` below).
      #
      # This role wins `base0B` for the reason `marker` did not win
      # `base08`: traffic. Since #160 a whole note can be one fenced
      # block, so `code` is the highest-volume accent burl has, and
      # `base0B` is the slot schemes tune to be comfortable in long runs
      # -- strings are the longest runs in most code, which is why it is
      # tuned that way at all. `code_string` takes `base09` instead,
      # which is base16's literals slot and a real home rather than a
      # leftover; see there.
      def self.code : Raylib::Color
        color(@@current.base0B)
      end

      # A language keyword inside a fence.
      #
      # **`base0E`**, "**Keywords**, Storage, Selector, Markup Italic,
      # Diff Changed". First-listed, uncontested for that half, and the
      # reason `emphasis` had to move -- see there.
      #
      # **Equal to `marker` under `Theme::BURL` by coincidence**; see
      # `marker` for why that is a statement and not an oversight, and
      # why they are two slots.
      def self.code_keyword : Raylib::Color
        color(@@current.base0E)
      end

      # A string literal inside a fence.
      #
      # **`base09`**, "Integers, Boolean, Constants, XML Attributes,
      # Markup Link Url". base16 gives strings their own slot (`base0B`)
      # and burl spent it on `code` above, so this is the displaced
      # half of that tie -- but `base09` is not a leftover. It is
      # base16's **literals** slot: integers, booleans and constants are
      # the other three literal kinds a tokenizer emits, and a string is
      # the fourth. `body_tokens.cr` emits exactly one literal kind, so
      # in burl this slot holds the whole family rather than part of it.
      #
      # **Equal to `strong` under `Theme::BURL` by coincidence.** Bold
      # prose and a quoted literal are unrelated roles that both landed
      # on raylib's only maroon. They share a value under one scheme,
      # never a name and never a slot, and either may move without the
      # other -- Solarized Light moves both.
      def self.code_string : Raylib::Color
        color(@@current.base09)
      end

      # --- the editing view's vocabulary ---------------------------------

      # The token kinds `body_tokens.cr` emits, each pointing at the
      # role above that draws it.
      #
      # ## Why this table lives here rather than in `app_body.cr`
      #
      # It was `App::TOKEN_COLORS` until #164, and moving it is not
      # tidying. A `Hash` built from constants was fine while the
      # palette *was* constants; once a role is a method the table has
      # to be rebuilt whenever the theme changes, and rebuilding it per
      # call would allocate a `Hash` for every coloured run of every
      # visible row of every frame.
      #
      # So it is derived state with exactly one invalidation point:
      # `.current=` above rebuilds it, and `.current=` is the only way
      # the theme can change. That is deliberately not the shape
      # `BodyMemo`'s header warns about -- "an invariant spread across
      # every mutation site fails silently the first time one call site
      # forgets it" -- because there is one mutation site by
      # construction, not one by discipline. A reader of this table
      # cannot forget anything; there is nothing for a reader to do.
      #
      # The kinds themselves are still the editing view's vocabulary,
      # and `app_body.cr` keeps the note about *why* it draws each kind
      # the way it does. What moved is only the lookup.
      def self.token_colors : Hash(Symbol, Raylib::Color)
        @@token_colors ||= build_token_colors
      end

      # Mapping the editing view's fourteen kinds onto the roles above: twelve
      # prose, code and recipe roles plus `text` for `:plain` -- there is no
      # `:background` kind, because a kind is ink.
      #
      # Written against the **role methods** rather than against
      # `theme.base0D` and friends, on purpose. The role-to-slot
      # decisions above are the deliverable of #164 and there must be
      # exactly one copy of them; a second table spelling out the same
      # dozen slot names is precisely the drift `palette.cr` exists to
      # prevent, one level up.
      private def self.build_token_colors : Hash(Symbol, Raylib::Color)
        {
          :heading => heading,
          # A heading below `App::BOLD_HEADING_MAX_LEVEL`: the same role,
          # drawn at regular weight (see `App#run_kind`).
          :minor_heading => heading,
          :strong        => strong,
          :emphasis      => emphasis,
          :marker        => marker,
          :code          => code,
          :link          => link,
          :verb          => verb,
          :name          => recipe_name,
          :step          => text,
          :plain         => text,
          :keyword       => code_keyword,
          :string        => code_string,
          :comment       => muted,
        }
      end

      # Nil until first asked for, so this file carries no dependency on
      # the order Crystal happens to initialise two class variables in.
      @@token_colors : Hash(Symbol, Raylib::Color)? = nil
      @@link_dangling : Raylib::Color? = nil
      @@embed_band : Raylib::Color? = nil
      @@embed_band_dangling : Raylib::Color? = nil
      @@code_chip : Raylib::Color? = nil
      @@embed_band_mark : Raylib::Color? = nil
      @@seen_added_band : Raylib::Color? = nil
      @@seen_removed_band : Raylib::Color? = nil
      @@remark_band : Raylib::Color? = nil

      # Starts at zero rather than at one, so "nothing has set the
      # palette yet" and "the palette is the default" are the same
      # number -- which is what they are: `@@current` is `Theme.default`
      # before anything assigns it.
      @@generation : UInt64 = 0_u64
    end
  end
end
