require "raylib-cr"
require "raylib-widgets/body_memo"
require "raylib-widgets/body_selection"
require "./app"
require "./app_path_row"
require "./body_display"
require "./body_rows"
require "./body_tokens"
require "./app_recipe_lint"
require "./app_verb_links"
require "./app_recipe_names"
require "./app_recipe_fence_reading"
require "./app_recipe_complete"
require "./app_recipe_vouch"
require "./app_table_pins"
require "./app_recipe_run"
require "./app_body_repeat_press"

module Burl
  module UI
    # The body editor: `#update_edit_body` (every keystroke, click, drag
    # and shortcut while the body has the caret), the pixel <-> character
    # arithmetic that positions carets and resolves clicks, and
    # `#draw_body_pane` -- the editing view's caret/token rendering and
    # the dispatch into the read-only structural views. Split out of
    # `app.cr`/`app_draw.cr` on the pattern `app_rich_text.cr` set:
    # update and draw here are two halves of one pane, and keeping them
    # apart by *kind* meant reading two thousand lines of unrelated code
    # to touch either.
    #
    # What deliberately stays behind, and where:
    #   - `app.cr` keeps the ivars (`@body_editor`, `@body_note_id`,
    #     `@body_format`, `@body_scroll`, ...) in `initialize` --
    #     Crystal rejects indirect initialization -- plus
    #     `#sync_body_to_selection!` and `#flush_body!`: those are the
    #     selection/persistence lifecycle (called from `#update`,
    #     `#run_script`, `#open_database!` and `#shutdown!`), not the
    #     editor's own input handling.
    #   - `app.cr` keeps `#handle_click`, the one router deciding whether
    #     a click is a body click or a tree click, and the `"edit-body"`
    #     action in `build_actions` (the table stays whole -- the "no
    #     back door" dispatch point).
    #   - `app_markdown.cr` and `app_todotxt.cr` hold the layout passes
    #     `#draw_body_pane` dispatches to; `app_rich_text.cr` holds
    #     richtext's (`#richtext_lines`, `#rich_segment_runs`, the
    #     toolbar); `app_structured_view.cr` is the engine all three of
    #     them produce `StyledLine`s for. This file only decides *which*
    #     of those runs.
    #
    # ## Why this file was *not* split again in ticket #167
    #
    # #167 moved `#build_actions` and `#run_script` out of `app.cr` and
    # named this file a candidate for the same treatment -- "its drawing
    # and its input handling are separable" -- conditional on the split
    # falling out cleanly. It does not, and the reason is worth leaving
    # here so the next reader does not have to rediscover it.
    #
    # There is a third cluster sitting between the two halves: the pixel
    # <-> character arithmetic. `#prefix_width`, `#segment_face_ranges`,
    # `#token_runs`, `#body_line_tokens`, `#visual_column_for_pixel` and
    # `#body_misspellings` are each called from *both* sides -- from
    # `#draw_body_pane` to place a glyph, and from `#body_position_at`
    # (plus `app_spell_menu.cr` and `app_link_picker.cr`) to resolve a
    # click back to a column. That sharing is the point of them: it is
    # what keeps a caret landing on the pixel it was clicked on. A
    # draw/input cut would have to assign every one of those methods to
    # a side by judgement, which is not a move-only change and is
    # exactly what #167's acceptance test -- zero pixels differ --
    # cannot check.
    #
    # The declaration order is interleaved too:
    # `#select_word_on_double_click!` is input handling and sits between
    # two drawing helpers near the end, so even the mechanical part is
    # not a contiguous slice. If this is split later it wants its own
    # ticket and its own argument about where the geometry lives, not a
    # rider on a file move.
    class App
      # What each `RaylibWidgets::SyntaxHighlighter` token kind is drawn
      # in. The mapping lives *here*, on the raylib side, and not in the
      # highlighter: that module is part of a shard whose whole premise
      # is zero dependencies (raylib-cr included), so it deals in
      # `Symbol` kinds and column ranges and has never heard of
      # `Raylib::Color`. `:plain` keeps the body pane's original
      # `DARKGRAY` exactly -- spelled `Palette.text` since #155, which
      # *is* that `DARKGRAY` and is now the name it is said in -- so a
      # note with no markdown in it renders pixel-identically to before
      # this existed, which is what lets every pre-existing golden stand
      # unchanged.
      # A `Hash`, not a `NamedTuple`: the kind arrives as a runtime
      # `Symbol` off a token, and a named tuple can only be indexed by a
      # literal known at compile time.
      #
      # **One map for both views** (ticket #85), and since ticket #157
      # both views actually produce every kind in it. The bottom three
      # come out of `SyntaxHighlighter.tokenize_code`, which the
      # structural view has called on each line of a fenced block since
      # #85 and which `BodyTokens.for_lines` now calls too, for the
      # lines its own `in_code_block` state already says are inside a
      # fence. The structural view reads this constant rather than
      # declaring a second table next to `Palette.code`, and the
      # alternative is two lists nobody would remember to change
      # together.
      # `app_markdown.cr`'s `#code_spans` says the same thing from the
      # other end.
      #
      # **This comment used to claim that a fenced block "one colour
      # while you edit it and another set of colours while you read it"
      # was "exactly the drift a shared map makes impossible", and that
      # was false for as long as it stood** -- which is why it is worth
      # a paragraph rather than a quiet deletion. The map was shared and
      # the block still changed colour on Escape, because sharing a
      # palette does not make two views run the same *tokenizer*: the
      # reading view highlighted the inside of the fence and the editing
      # view painted it one flat `Palette.code`. #157 closed that from the
      # tokenizer end, where it actually lived. The lesson the map keeps
      # is the general one: a shared table rules out two views spelling
      # the same *kind* in two colours, and rules out nothing at all
      # about which kinds each view emits.
      #
      # **That claim was true of three kinds out of eight until ticket
      # #155**, which is a comment describing an intention rather than
      # the code under it. The top of the map named its own colours --
      # `:heading` DARKBLUE against `Palette.heading` BLACK, `:code`
      # MAROON against `Palette.code` DARKGREEN, and one `:emphasis`
      # standing in for both `Palette.strong` and `Palette.emphasis`
      # -- so pressing Enter on a markdown note recoloured nearly every
      # styled run on screen. Two palettes for one document read as the
      # document being replaced, which is not what a caret appearing
      # should look like. Every kind is now the reading view's own role,
      # by reference and not by value: a copied colour is how these two
      # drifted apart the first time.
      #
      # `:keyword`, `:string` and `:comment` are picked against
      # `Palette.code` (`DARKGREEN`), the colour the *rest* of a fenced
      # line is drawn in, not against `Palette.text`'s `DARKGRAY` --
      # that is the background they actually have to be legible against.
      #
      # **Those three used to be raw `Raylib::` literals here, and two
      # of them collided with a prose colour** -- `:keyword` was
      # `DARKBLUE` like `MD_MARKER`, `:string` was `MAROON` like
      # `MD_STRONG` -- with nothing anywhere saying whether that was
      # meant. Ticket #163 gave them names of their own
      # (`Palette.code_keyword`, `CODE_STRING`, `CODE_COMMENT`) and
      # recorded the answer where the roles are: the collisions are
      # coincidence, two roles that both reached for raylib's only dark
      # blue and only maroon, and either is free to move without the
      # other. The values did not change, which is why no golden did.
      # #164 made "free to move" real rather than promised, by giving
      # each of the four its own base16 slot.
      #
      # **The table itself moved to `Palette.token_colors` in #164, and
      # this is where to come looking for it.** It was `TOKEN_COLORS`
      # here for as long as a role was a compile-time constant; once a
      # theme can be chosen from the settings panel a role is a method,
      # so the table is derived state that has to be rebuilt when the
      # theme changes -- and it is rebuilt in the one place the theme
      # can change (`Palette.current=`), rather than invalidated by the
      # two files that read it. Everything above is still true of it;
      # what is *not* here any more is only the lookup. Which kinds this
      # view emits, and why each is drawn the way it is, stays here,
      # because that is the editing view's business and not the
      # palette's.

      # The kinds drawn in `Fonts.load_bold`'s atlas rather than the
      # regular one -- the weight half of #155, and the same two runs
      # `app_markdown.cr` already passes `face: Fonts::Face::Bold` for
      # (`#append_block`'s heading, and `#inline_spans`' `**strong**`).
      #
      # A weight and not merely a colour because the reading view made
      # that choice first, for a reason that survives the trip over
      # here: at `MIN_FONT_SIZE` on a 2x-reduced atlas the colour is
      # most of what a reader sees, and at `MAX_FONT_SIZE` the weight
      # is. Matching one and not the other would leave the two views
      # agreeing at one end of the settings range and not at the other.
      #
      # **Heading *size* is deliberately not here, and cannot be.**
      # `HEADING_BUMP` works in the structural view because that view
      # lays out its own `StyledLine`s and can give a taller line a
      # taller row. This one draws on the fixed `ROW_HEIGHT` grid and
      # wraps on `@body_wrap`, whose measurement assumes one size for
      # the whole segment: `#body_position_at` divides a
      # click's y by `ROW_HEIGHT`, `#draw_body_pane` multiplies a row
      # index by it, and the caret is placed by the same arithmetic. A
      # heading drawn two pixels taller would put the caret somewhere
      # other than its glyphs -- the precise bug this pane's comments
      # record being found by hand once already. Colour and weight are
      # what close the gap without touching any of that, and the gap
      # they leave (a heading is not *bigger* while you edit it) is the
      # cost, stated rather than rediscovered.
      #
      # **The two views still agree, and since 2026-09-24 they agree BY
      # LEVEL**: h1 and h2 bold, h3 and below regular weight in the
      # heading colour (`BOLD_HEADING_MAX_LEVEL`, Paul's ruling on note
      # 83 entry 7b). `:heading` here is therefore h1-h2 only. A deeper
      # heading reaches the draw loop as `:minor_heading`, which is not
      # in this set (`#run_kind`), and the tokenizer reports the level so
      # that this pane can tell the two apart at all.
      TOKEN_BOLD = Set{:heading, :strong}

      # And which are drawn in an oblique atlas (ticket #96), on exactly
      # the reasoning above: the slant is a face, the row grid does not
      # move, and a run's width is measured on the atlas it is drawn in.
      #
      # `:emphasis` alone. A heading is `TOKEN_BOLD` and not this, so
      # `# A *slanted* word` is bold-oblique in the structural view --
      # where the faces nest -- and, here in the source view, a run that
      # the tokenizer already reports as exactly one kind. The two views
      # differ on nesting because the tokenizer does, which is a fact
      # about `#token_runs` rather than a decision taken here.
      TOKEN_OBLIQUE = Set{:emphasis}

      # A `[[link]]` that points at nothing (ticket #42).
      #
      # **Two colours, not three.** While the migration to `[[Text::id]]`
      # runs there are genuinely three states -- carrying an id; carrying
      # no id but resolving by title; and resolving to nothing at all --
      # and the middle one is folded in with the first here, deliberately
      # (ADR-0016 part 8). It behaves exactly as linked: the click
      # follows, the pointer is a hand, `Notes#links_out` lists it. A
      # third colour would light up a condition the user cannot act on
      # and would go out again on its own the next time anything touches
      # that title. The distinction is still available -- `Ref#bound?`
      # answers it -- for a diagnostic view, which this is not.
      #
      # So the predicate is `Notes#resolve_ref`, whole: id when bound,
      # title otherwise. That is a change of predicate on the machinery
      # `@dangling_links`/`#dangling_link?` already had, which is why
      # colouring costs no per-frame query (see
      # `#refresh_dangling_links!`).
      #
      # **The colour itself lives in `Palette.link_dangling` now, and
      # #172 is why it had to move.** It was `LINK_DANGLING` here, a
      # constructed `Raylib::Color.new(120, 140, 170)` -- `BLUE`
      # drained by eye until it was still readable on `RAYWHITE` --
      # and its own comment already stated the rule it was meant to
      # obey: whatever `Palette.link` becomes under a theme, this has
      # to become the same thing dimmed. #164 shipped themes and a
      # constant cannot obey a rule, so under Solarized Light a link
      # went `#dc322f` red while a dangling one stayed blue-grey and
      # the half of the sentence that says *this is a link* was false.
      #
      # #163 kept it in this file deliberately, on the grounds that a
      # module of roles is the wrong home for a *value* whose whole
      # definition is a relationship to another value. That was right
      # about a value and is the reason it is not one any more: it is a
      # function of `Palette.link`, and it sits next to what it is a
      # function of. The argument about which of the two obvious named
      # colours it could not be -- `SKYBLUE` is the selection, `GRAY` is
      # the CONTEXT column's `(new)` -- went with it, because that is
      # the argument for its shape.
      #
      # What stays here is the *predicate* above it. Which links are
      # dangling is this file's business; what colour that makes them
      # is the palette's.

      # The spellcheck squiggle (ADR-0022, #114). Red, because every
      # editor a person is arriving from draws this in red and there is
      # nothing to gain by being interesting about it -- and a darker
      # red than raylib's own `RED`, which vibrates against white.
      #
      # **It did not follow `LINK_DANGLING` into `Palette` and is not
      # an oversight.** The line that file draws is "ink that forms a
      # glyph in a note's own content", and this draws a squiggle
      # *under* glyphs rather than the glyphs -- `#draw_squiggle` puts
      # one-pixel rectangles below the baseline and never touches the
      # text colour. It is chrome that happens to sit inside a body, it
      # is derived from no palette role, and it is red because of where
      # the reader is arriving from rather than because of what this
      # scheme says. A dark scheme is the ticket that has to look at it.
      MISSPELLED = Raylib::Color.new(r: 200_u8, g: 40_u8, b: 40_u8, a: 255_u8)

      # One period of the wave, as vertical offsets in pixels. A
      # triangle rather than a sine: this is rasterised a pixel column at
      # a time, so the "curve" is four numbers either way, and four
      # numbers that are obviously periodic are four numbers nobody has
      # to trust a comment about.
      SQUIGGLE_WAVE = {0, 1, 2, 1}

      # --- ticket #17: clicking a `[[link]]` ---------------------------
      #
      # **The rule: a click follows a link in the read-only body, and
      # places the caret in the editable one.** In `Mode::EditBody` a
      # left click means exactly what it has always meant (put the
      # caret here; Ctrl+click adds a second one), and Ctrl+Enter is
      # how the caret follows a link. In every mode where the body pane
      # has no caret, a click that lands on a link follows it, and a
      # click anywhere else in the pane still enters the editor as
      # before.
      #
      # It is the same condition `#draw_body_pane` already branches on
      # -- `@mode != Mode::EditBody` -- and that is the argument for it
      # over inventing a third modifier. There is one condition, not
      # two: the frame that draws a body you cannot type into is
      # exactly the frame where blue text is a button, and the frame
      # that draws a caret is exactly the frame where it is text you
      # are editing. A user never has to know which rule applies,
      # because it is the same fact the caret already tells them. A
      # modifier (Ctrl+click, Alt+click) would have been a second thing
      # to know *and* would have collided with multi-cursor's Ctrl.
      #
      # Both renderers obey it, which is the other half of the ticket:
      # the structural view hit-tests the spans it laid out
      # (`#structured_link_at`, app_structured_view.cr) and the source
      # view hit-tests through the caret arithmetic it already had
      # (`#source_link_at`) -- and `#body_link_at` picks between them
      # on the very same dispatch `#draw_body_pane` uses to pick a
      # renderer, so the view you are looking at is always the view
      # being hit-tested.
      #
      # A **dangling** link is deliberately *not* consumed: it falls
      # through to the ordinary click, which enters the editor with the
      # caret in the typo. Navigating is impossible (there is nothing
      # to navigate to) and swallowing the click would leave a piece of
      # blue text that answers a click with nothing at all -- where
      # what the user almost certainly wants, having clicked a link
      # that goes nowhere, is to fix it. The pointer says so before the
      # click: `#update_body_link_cursor` shows the hand over a link
      # that resolves and leaves the arrow over one that does not.

      # One `[[link]]` as it was actually drawn: what it points at, and
      # the rectangle its glyphs went into.
      #
      # The same record-what-you-drew contract `DrawnAttachment`
      # (app_attachments.cr) and `DrawnRow` (app_draw.cr) keep, for the
      # same purpose -- `app_manifest.cr` reports it, so a render
      # scenario can assert that the pixel it clicked is a pixel burl
      # says it drew a link on. Like both of those, it is *not* what
      # the hit test reads: a script replays its steps before the first
      # frame, so a hit test against a previous draw's record would
      # have nothing to read (see `#place_structured`).
      # `dangling` is #97: the manifest is the only instrument that can
      # say a link was drawn as pointing nowhere. A golden sees a broken
      # rule and cannot name the link it belongs to, and in the editing
      # view it cannot see a colour change at all. Recorded for EVERY
      # link in every format, not only richtext, so the same rule can
      # assert that markdown is late in exactly the same way.
      #
      # An added field cannot disturb the seventy scenarios already
      # asserting `body_links`: that rule maps `&.target` and reads
      # nothing else.
      record DrawnLink, target : String, x : Int32, y : Int32, w : Int32, h : Int32,
        dangling : Bool = false

      # `body-link-hover:N` -- put the pointer on the Nth drawn body
      # link, without a pointer (#514).
      #
      # It exists because `BURL_UI_SCRIPT` dispatches into
      # `#build_actions` and never touches raylib's mouse pipeline, so a
      # render scenario is structurally unable to hover anything.
      #
      # This one photographs the **hand**, which is the single thing burl
      # does that leaves no mark on a frame: its whole effect is
      # `Raylib.set_mouse_cursor`, so no golden and no screen capture can
      # see it. It is not a test that hovering produces a hand -- that
      # needs a real pointer.
      def self.body_link_hover_action(index : Int32) : String
        "body-link-hover:#{index}"
      end

      # What a `DrawnLink` reports as its target: the note title for a
      # `[[wikilink]]`, the address for an external URL (#156).
      #
      # One helper rather than the ternary written out at the two places
      # that record a link (the structural view's `#draw_structured` and
      # the source view's token loop), because the manifest is the render
      # harness's ground truth and two spellings of "where does this link
      # go" is precisely the drift a scenario cannot see.
      private def link_manifest_target(target : LinkTarget) : String
        case target
        in Burl::WikiLinks::Ref then target.target
        in ExternalLinks::Ref   then target.url
          # The destination as written, which is what the other two
          # report and what a `.rules` author can read off the note.
          # Attachment chips do not appear in `body_links` -- see
          # `#write_manifest` -- so this arm is here for exhaustiveness
          # and for whichever manifest field does report them.
        in AttachmentRefs::Ref then target.destination
        end
      end

      # Would following this link do anything?
      #
      # The pointer's question (`#update_body_link_cursor`) and,
      # separately, the follow path's own precondition. Two answers
      # because the two kinds of link fail differently:
      #
      #   - a `[[wikilink]]` is followable when it resolves, which is a
      #     fact about this database and can change while the app is
      #     open (`#dangling_link?` reads the list that tracks it);
      #   - a URL is followable when its scheme is one burl will hand to
      #     the OS, which is a fact about the string and never changes.
      #
      # Both come out as "does the hand come up over this", which is the
      # only discoverability either feature has that costs no pixels.
      private def followable_link?(target : LinkTarget) : Bool
        case target
        in Burl::WikiLinks::Ref then !dangling_link?(target)
        in ExternalLinks::Ref   then Platform.openable_url?(target.url)
          # A third way to fail, and it is the wikilink's kind rather
          # than the URL's: whether an attachment reference goes
          # anywhere is a fact about *this database* and changes while
          # the app is open, so it is asked every time rather than
          # decided from the string. Two ways to come back false -- the
          # destination names no attachment of this note, or it names
          # one whose bytes are gone (`Attachment#absent?`, which the
          # CONTEXT column already draws differently).
        in AttachmentRefs::Ref
          if attachment = AttachmentRefs.resolve(@attachments, target.destination)
            !attachment.absent?
          else
            false
          end
        end
      end

      # Every link the body pane drew this frame, in draw order, from
      # whichever of the two renderers ran. Declared here with a default
      # rather than in `app.cr`'s `initialize` -- Crystal accepts that
      # from any file reopening the class (`@armed_attachment` in
      # `app_attachments.cr` is the standing precedent) and this belongs
      # beside the pane that fills it.
      @drawn_body_links = [] of DrawnLink

      # Whether the pointer is currently showing the "this is a link"
      # hand, so that `Raylib.set_mouse_cursor` is called on the frames
      # the answer *changes* rather than sixty times a second.
      @body_link_cursor = false

      # A pointer position held down by a script, as the index of a drawn
      # body link (#514). `body-link-hover:N` sets it.
      #
      # **It stands in for the pointer and for nothing else**, which is
      # the whole of why it is an honest fixture. `#update_body_link_cursor`
      # still asks `blocked`, still consults `#modal_overlay_bounds`,
      # still runs `#body_interaction_at` and still asks
      # `#followable_link?`; the pin only answers "where is the pointer".
      # Everything the scenario is about happens downstream of it.
      #
      # It exists because a render scenario cannot hover: `BURL_UI_SCRIPT`
      # dispatches into `#build_actions` and never touches raylib's mouse
      # pipeline. A pin is needed, not a plain field, because a script
      # runs entirely before the first frame, so anything a per-frame
      # update recomputes is unset again before a pixel is drawn.
      #
      # An *index* rather than a position, resolved against
      # `@drawn_body_links` at update time, for that same reason: at the
      # moment the script runs nothing has been drawn and the list is
      # empty. `#marked_block` makes the identical point one file over
      # and solves it the other way, off the model rather than off the
      # drawn list, because a conflict exists before it is painted and a
      # link's rectangle does not.
      #
      # What it cannot do, said as plainly as its sibling says it: this
      # photographs the hand, it does not test that hovering produces
      # one. That needs a real pointer.
      @body_link_hover_pinned : Int32? = nil
      # Where `#update_body_link_cursor` last found the pointer, for
      # `#hovered_row?`; nil while the pointer belongs to something else.
      @row_hover_point : {Int32, Int32}? = nil

      # `pointer:x:y`'s pin (plan 188, slice 3): a position rather than
      # an index, for what is not a link -- an embed card's header title
      # is an action, and `@drawn_body_links` never lists it. Read where
      # the index pin is, and buys no more than it: the hit test still
      # decides, and `blocked` still applies.
      @body_pointer_pinned : {Int32, Int32}? = nil

      def pin_body_pointer!(x : Int32, y : Int32) : Nil
        @body_pointer_pinned = {x, y}
      end

      # --- ticket #82: the selection band ------------------------------
      #
      # One filled rectangle of a selection, as it was actually drawn.
      # The same record-what-you-drew contract `DrawnLink` above and
      # `DrawnRow` (app_draw.cr) keep, and needed for the same reason
      # they are: a band is geometry the draw loop derives, and the
      # render harness has no other way to ask whether the rectangle it
      # can see is the rectangle burl meant.
      #
      # It is deliberately *several* records per selection rather than
      # one. A selection that crosses a soft wrap is not one rectangle,
      # and the count is the assertion worth making about it -- a
      # scenario that says "two bands" is saying the wrap was handled,
      # which no golden can state and which a single bounding box would
      # actively hide.
      record DrawnBand, x : Int32, y : Int32, w : Int32, h : Int32

      # Every selection band the body pane drew this frame, in draw
      # order. Declared here with a default on the same standing
      # precedent `@drawn_body_links` above sets.
      @drawn_body_selection = [] of DrawnBand

      # --- the frame budget (tickets #33, #34) ------------------------
      #
      # Three memos over the body buffer, all keyed on its *content*
      # (see `BodyMemo` for why not a revision counter). Declared here
      # with defaults rather than in `app.cr`'s `initialize`, on the
      # same standing precedent `@drawn_body_links` above sets.
      #
      # Nothing anywhere invalidates these. That is deliberate and it is
      # the property to preserve: every one of them re-derives its own
      # validity from the buffer and from the key beside its
      # computation, so a new way to change a note body -- a block-level
      # edit, a sync merge, a second writer's reload -- is correct here
      # without knowing this file exists.
      #
      # `@body_text_memo` is the one that looks least like a cache and
      # pays for itself first: `TextEditor#text` is `@lines.join('\n')`,
      # and `#update_edit_body` alone asked for it twice per frame to
      # decide whether an edit happened. On a 60 KB note that is two
      # whole-buffer allocations per frame at idle, which is a large
      # part of the 30.4% of cycles ticket #33 measured inside `libgc`.

      # The joined body buffer. `K` is `Nil`: it depends on nothing but
      # the characters.
      @body_text_memo = RaylibWidgets::BodyMemo(String, Nil).new

      # `#body_line_tokens`' whole-buffer tokenise (ticket #34). Also
      # keyless -- `SyntaxHighlighter` and `Burl::WikiLinks` are pure
      # functions of the line text, with no font, colour or pane width
      # anywhere in them.
      # Keyed on the format and the extension since ticket #160, where
      # it was keyed on nothing: a code note's tokens depend on which
      # profile `#code_language` resolved, so switching a note from
      # `.py` to `.cr` -- or out of `code` entirely -- changes every
      # line's colouring without changing one character of the buffer.
      # With a `Nil` key the memo would hand back the old note's
      # colouring forever, on text it still considered unchanged.
      @body_tokens_memo = RaylibWidgets::BodyMemo(Array(Array(RaylibWidgets::SyntaxHighlighter::Token)), {String?, String?}).new
      # Plan 1509: on a memo miss the walk re-tokenises only the lines that
      # changed (`BodyTokens::LineCache`). Two caches, because a note with
      # hidden link ids is walked twice a frame, the buffer and the drawn
      # copy, and one cache would hold only the last walk's lines.
      @body_token_cache = BodyTokens::LineCache.new
      @display_token_cache = BodyTokens::LineCache.new

      # The misspelled spans of every logical line (ADR-0022, #114), one
      # entry per line so `misspellings[wl.logical_row]` sits beside
      # `line_tokens[wl.logical_row]` and is read the same way.
      #
      # Memoised for the reason ticket #34 established next door and one
      # step more so: this walks every *word* of every line and asks a C
      # library about each, where the tokeniser only walks characters.
      #
      # The key is `{rich, generation}`, and both fields are there
      # because dropping either renders a stale frame:
      #
      #   - `rich` because a richtext body is checked with no tokens at
      #     all (its colours come from `rich_spans`, and a stray `*` in
      #     it is a literal asterisk), so the same characters have
      #     different prose spans depending on the format.
      #   - `generation` is `Checker`'s learned-word counter. It is what
      #     makes "Add to dictionary" (#115/#116) recompute *without*
      #     anyone remembering to invalidate anything -- the rule this
      #     memo's own class comment states: if you find yourself calling
      #     `forget!` from a mutation site, the key is missing a field.
      #
      # Whether spellcheck is *on* is deliberately not in the key.
      # `#body_misspellings` returns early with no lines when there is no
      # checker, so an off session never reads the cache -- and a value
      # cached before it was switched off is still the right answer when
      # it is switched back on, because the buffer and the dictionary are
      # what it was computed from.
      @misspellings_memo = RaylibWidgets::BodyMemo(Array(Array(Spell::Word)), {Bool, Int32}).new
      # One per buffer, as the token caches are (plan 1509).
      @body_spell_cache = Spell::LineCache.new
      @display_spell_cache = Spell::LineCache.new

      # `#structured_body_lines`' laid-out read-only view (ticket #33).
      #
      # The key is everything that pass reads *other than* the buffer,
      # and each field is there because dropping it renders a stale
      # frame rather than a slow one:
      #
      #   - `@body_format` picks the renderer outright.
      #   - `@body_note_id` because two notes can hold byte-identical
      #     bodies (two empty ones, most obviously) and only the spans
      #     below would otherwise tell them apart.
      #   - `@settings.font_size` sizes headings and every measurement.
      #   - `@body_pane_width` is the word wrap's `max_width`, so a
      #     splitter drag or a window resize relays every line.
      #   - `@rich_spans` is the whole of a richtext note's colouring,
      #     and it is remapped by `RichText.shift` on edits that leave
      #     the buffer's *lines* alone (a toolbar press changes no
      #     characters at all).
      #   - `@dangling_links` decides a link span's colour (ticket #42),
      #     and it is the one field here that can change while the
      #     buffer does not: creating a note elsewhere makes a
      #     `[[link]]` in *this* note resolve, and the next flush
      #     notices. Naming it here is the whole of that -- nothing
      #     invalidates anything by hand, exactly as the note above
      #     promises.
      #
      # Compared with `==` rather than by identity: `RichText.apply`/
      # `.shift` hand back fresh arrays, so identity would miss on every
      # keystroke in a richtext note for no reason, and the arrays are
      # a handful of runs.
      #   - **the palette's generation** (#164, changed in #166). A
      #     `StyledLine` carries a `Raylib::Color` per span, so these
      #     are *themed* values, and picking a scheme in the settings
      #     panel changes every one of them without touching a single
      #     character of the buffer. Without this field the body pane
      #     would keep the previous scheme's colours until the next edit
      #     -- a memo returning a correct answer to a question nobody is
      #     asking any more, which is exactly the failure
      #     `body_memo.cr`'s "anything a memoised value reads and this
      #     key does not name is a bug" is about.
      #
      #     This was `Palette.current.id` under #164 and had to stop
      #     being it under #166: an id is a complete answer only while
      #     the colours behind it cannot move, and a scheme edited in
      #     the theme editor keeps its id across all sixteen of them
      #     changing. `Palette.generation` is a counter incremented at
      #     the one place the palette can change; see it for why a
      #     counter rather than a fingerprint of the sixteen. Not the
      #     `Theme` itself, for the reason the id was not: it is a
      #     struct of sixteen colours and this key is compared with `==`
      #     every frame.
      #   - **the focused table cell**, its text and its caret column
      #     (#213). `#append_table` reads all three -- the ordinal
      #     decides which cell shows its source and wears the focus
      #     band, the text is what is drawn there, and the column is
      #     where the caret goes -- and *none* of them is a change to
      #     the buffer's lines, which is what the identity check next
      #     door is looking at. Without them a cell would take focus
      #     and the pane would keep serving the frame from before it
      #     did, which is this class's headline failure mode wearing
      #     a new feature's clothes.
      #   - **the inline-image scale** (#261). It multiplies both of the
      #     bounds `#append_image` fits a thumbnail into, so it changes
      #     the drawn size of every picture in the note and the number
      #     of rows each one reserves under itself -- and it does that
      #     without touching a character of the buffer, exactly as
      #     `font_size` above does. Without this field the pane would
      #     keep serving the old thumbnail until the note changed, which
      #     is what `body_memo.cr`'s "anything a memoised value reads
      #     and this key does not name is a bug" is written about.
      #   - **the show/hide-completed filter** (#296), for that same
      #     sentence a third time. `#todotxt_lines` and `#append_list`
      #     both read `#hide_completed_tasks?` and drop rows by it, and
      #     it moves when a button in the CONTEXT column is clicked --
      #     with the buffer, the note id and every other field here
      #     unchanged. Without it the filter would appear to do nothing
      #     until the next keystroke, which is the failure this key is
      #     a list of.
      #   - **the note's view** (#325), which is the sentence's loudest
      #     case yet. `notes.view` does not filter rows or resize a
      #     thumbnail; it picks a *different producer* for the same
      #     buffer -- `#matrix_lines` instead of `#todotxt_lines` --
      #     with the format, the id and the text all unchanged. Without
      #     it here the Matrix/List button would appear to be broken
      #     rather than slow: the memo would keep serving the previous
      #     layout until something else in this tuple moved.
      #   - **how many body rows are on screen, and the matrix's four
      #     scroll offsets** (#332) -- the same sentence one more time,
      #     in its sharpest reading yet. Every other producer here lays
      #     out a whole document and lets `#place_structured` virtualise
      #     it, so how tall the pane is and where it is scrolled to are
      #     questions this pass does not ask. `#matrix_layout` lays out
      #     the *viewport*: one line per visible grid row, each row
      #     taken from a quadrant at that quadrant's own offset. So a
      #     wheel notch changes the answer with the buffer, the note,
      #     the format, the width and the view all unchanged, and
      #     without this field the memo would serve the pre-scroll grid
      #     until something else in this tuple moved -- a wheel that
      #     appears to be broken rather than slow.
      #
      #     `body_visible_rows` covers the half a wheel does not: a
      #     window resized *vertically* changes how many rows each cell
      #     has without changing `@body_pane_width`, and nothing else in
      #     this key can see that.
      #   - **the calendar's month and agenda offset** (#374), which is
      #     #332's entry above said about the fifth producer. The month
      #     is not derived from the buffer at all -- it is where the
      #     reader has paged to -- so a wheel over the grid changes
      #     which six weeks `#calendar_layout` draws with the text, the
      #     note, the format, the width and the view all unchanged.
      #     `calendar_agenda_offset` is the same fact about the list
      #     underneath it, and `#calendar_layout` hands back the
      #     viewport exactly as `#matrix_layout` does, so both have to
      #     be named here or the memo serves the previous page.
      #   - **the note's attachments** (#344), which is the same sentence
      #     said about a list rather than a scalar, and the first entry
      #     here that another *process* can move. `#append_image`
      #     (app_images.cr) reads `@attachments` twice for every inline
      #     image -- `AttachmentRefs.resolve` picks the row a
      #     `![](x.png)` names, and `Attachment#absent?` decides between
      #     a thumbnail and the `[image absent: x.png]` run (#335,
      #     ADR-0037 SS4) -- while `#refresh_attachments` re-runs that
      #     query every frame. So the list moves with the buffer, the
      #     note id, the format and every other field here standing
      #     still.
      #
      #     `burl-backend rehydrate` (#337, ADR-0038) is what made this
      #     worth a ticket rather than a footnote: turning `absent` into
      #     `present` on a file somebody has open is the entire point of
      #     that verb, and the CONTEXT column dropped the word within a
      #     frame while the thumbnail beside it went on apologising. An
      #     out-of-process `burl_attachment_add` or `_delete` had the
      #     identical shape long before it.
      #
      #     The whole list rather than a narrower fact about it. Only
      #     `presence` moves under re-hydration -- a stripped tier-2 row
      #     keeps its `size_raw`, its `name_hint` and its
      #     `note_files.created_at` -- but a key naming only that would
      #     have to argue the other fields cannot move, and
      #     `#append_image` reads most of them: `kind` and
      #     `external_path` through `#attachment_image_bytes`,
      #     `filename`/`size`/`created_at` through `InlineImages::Key`,
      #     `filename` and `kind` again through
      #     `#attachment_action_for`. A digest of the fields it happens
      #     to read today is a thing the next reader has to keep in step
      #     by hand, which is the obligation this class exists to
      #     remove.
      #
      #     Compared with `==` per frame like everything else here, and
      #     **measured rather than assumed**, because #344 asked for
      #     exactly that. `ui/bench/body_frame_bench.cr`'s #344 arm
      #     times this one tuple field against two equal lists built
      #     independently -- which is what the app has, since
      #     `#refresh_attachments` builds a fresh list off the database
      #     every frame and the memo holds the one from its last miss,
      #     so no `same?` short-circuit can flatter the number. On the
      #     machine this landed on (x86_64, --release, and busy):
      #
      #         0 attachments   0.001 us
      #         3 attachments   0.047 us
      #        16 attachments   0.276 us
      #       128 attachments   2.267 us   (0.014% of a 60 fps frame)
      #
      #     `Attachment` is a struct of four strings and six small
      #     values, `Array#==` over an unchanged list is one pass with
      #     no allocation, and 128 is `MAX_ATTACHMENT_OPENS` -- the most
      #     rows this list is designed to hold. So the worst case burl
      #     admits is a seventieth of a percent of a frame, against a
      #     whole-buffer `cmark` re-parse on the other side of the
      #     trade, and the ordinary case is under a twentieth of a
      #     microsecond.
      #   - **`@embed_generation`** (plan note 188, slice 1): an embed,
      #     `![[Title::<line id>]]`, draws *another* note's line, read with
      #     `Blocks#find` on a miss. Nothing else in this key can see that
      #     line move, since it lives outside the buffer, the note and
      #     everything above. A counter rather than the embedded texts: the
      #     texts would cost a query per embed per frame to compare, and the
      #     plan names the two events that can move one -- this session
      #     flushing a note (`#write_body!`) and another writer landing
      #     (`#adopt_external_change_work!`). Both bumped it. The second no
      #     longer does: another writer's line moves its note's row, which
      #     `#embed_writes_key` below sees, and bumping on every commit
      #     re-laid out every open note (BUG REPARSE, note 815). A bump the
      #     host did not need costs one re-layout.
      #
      #     **Those two events were not all of them** (found by the
      #     coordinator's seat on ba186c62). This session writes notes by
      #     other paths than the body editor -- a rename, a tick from the
      #     TASKS overlay, a delete or an archive -- and `data_version`
      #     does not move for a connection's own commits. So the last
      #     entry, `#embed_writes_key`, is the rows of the notes the cards
      #     quote. Every write to a note, local or outside, ends in
      #     `TreeView#replace_items`, and every write to a view in a new
      #     `@view_notes`, and a write to a quoted line changes its note's
      #     row. A write to any other note leaves those rows equal, so it
      #     costs no re-layout (plan 285's backlog). It is nil for a note
      #     with no card.
      #   - **`@embed_dangling`** (plan 188's backlog), beside
      #     `@dangling_links`: each quoted note's dangling set, which a
      #     card's links are coloured against. It moves on the host
      #     list's clock (`#refresh_dangling_links!`), and can move while
      #     the host's list does not -- a card's link starts resolving
      #     though the host never names it.
      #   - **The changes view and `@seen_generation`** (plan 409 slice 4,
      #     F4b): the view picks a different TEXT for the same buffer --
      #     the note with what changed put back -- and the generation
      #     moves whenever what changed does, with the buffer standing
      #     still (a flush elsewhere, a leave, the switch).
      alias StructuredKey = {String?, Int64?, Int32, Int32, Array(RichText::Span), Array(DanglingLink), Hash(Int64, Array(DanglingLink)), UInt64, Int32?, String?, Int32?, Int32?, String?, Int32?, Int32, Bool, String?, Int32, Array(Int32), String, Int32, Array(Attachment), UInt64, Array(Note?)?, {Bool, Int32?, Int32?}, Bool, Int32, Int32, TableViewsKey, BoardDragKey, String, UInt64, Bool, String, Int64?, String?}
      @body_structured_memo = RaylibWidgets::BodyMemo(Array(StyledLine)?, StructuredKey).new

      # Which columns of each logical line are the hidden half of a
      # `[[Text::id]]` (ticket #42) -- one entry per logical line, in the
      # same order, so `hidden[wl.logical_row]` sits beside
      # `line_tokens[wl.logical_row]` and is read the same way.
      #
      # Memoised on the same terms as the tokens next door and for the
      # same reason: it is another `WikiLinks.extract` per line, and
      # ticket #34's whole finding was that re-running that scanner over
      # an unchanged buffer sixty times a second is real work.
      #
      # The key is `Nil`, exactly as the tokeniser's is, and it says
      # what it looks like: **which columns are hidden depends on the
      # characters and on nothing else**, format included.
      #
      # It was `@body_format` until ticket #62, because a richtext note
      # was exempted from hiding anything -- `rich_spans` are character
      # offsets into this very buffer and `#richtext_lines` lays out
      # *from* them, so hiding a run there needed the spans remapped for
      # display too. That remapping now exists (`RichText.hide`, and
      # `App#rich_display_spans` next door), so the exemption is gone and
      # with it the one place in burl where a 32-character identifier was
      # still on screen in prose.
      @body_hidden_memo = RaylibWidgets::BodyMemo(Array(Array(BodyDisplay::Run)), Nil).new

      # The buffer as it is *drawn*: the same lines with every id gone,
      # held in a second `TextEditor` -- or nil, which is the answer for
      # every note that has no bound link in it and therefore nothing to
      # hide.
      #
      # ## Why a whole editor and not a array of strings
      #
      # Because the wrap is the hard part. Hiding 34 characters and
      # leaving `TextEditor#wrapped_lines` to break the line as though
      # they were still there makes a paragraph carrying one link wrap
      # up to 34 columns early -- which in the default window's 27-column
      # body pane does not read as "ragged", it reads as broken (it was
      # tried; the frame is in this ticket's history). So the wrap has
      # to see the text the reader sees.
      #
      # Everything that then has to agree with that wrap is a method on
      # the same class: `#wrapped_lines`, `#visual_index_of`,
      # `#position_at`, and the four motions `TextEditor` computes
      # against a wrap width (`#move_up`/`#move_down`/`#move_home`/
      # `#move_end`, the last two carrying ticket #9's `visual_end_col`
      # subtlety). Handing all of them one editor whose lines *are* the
      # drawn lines gets that agreement by construction, and reuses
      # every one of those implementations rather than growing a second
      # copy of them here -- which is the mistake this file's neighbours
      # keep recording (two copies of one piece of caret arithmetic is
      # the bug it has already had to find by hand).
      #
      # **The buffer is still the coordinate system.** Nothing outside
      # the layout ever sees a display position: `#display_pos` and
      # `#buffer_pos` convert at the boundary, and `body_offset_of`,
      # `rich_spans`, `WikiLinks` offsets and every caret stored anywhere
      # go on counting the real text. See `body_display.cr`.
      #
      # Nil rather than a copy when nothing is hidden, so a note with no
      # bound links runs exactly the code it ran before this existed --
      # same object, same wrap, same everything, and no golden can move.
      @body_display_memo = RaylibWidgets::BodyMemo(RaylibWidgets::TextEditor?, Nil).new

      # Is (`px`, `py`) over the body pane *and* is there a body there to
      # click into? Both halves matter: with nothing selected there is no
      # body pane at all, and a click in that empty space must not put
      # the caret into an editor bound to no note.
      # Is the body editor the thing on screen?
      #
      # **Not `@mode == Mode::EditBody`**, and the difference is the
      # whole reason this predicate exists. `Mode::SpellMenu` (#115) is
      # an overlay opened *from inside* the editor: the caret has not
      # moved, the buffer is still the editable source, and the frame
      # behind the menu must be the identical frame that was there
      # before the right-click.
      #
      # That did not happen when the mode was added, and the symptom is
      # worth recording because it is what a missed site here looks
      # like: the body pane swapped to its read-only structural
      # rendering, the rich-text toolbar's reserved strip vanished, and
      # so the text re-wrapped and *slid around* under the open menu --
      # reported as "the text slides around, maybe the wordwrap
      # changes", which is exactly what it was. Every site that means
      # "the editor is up" asks this instead, so the next mode with the
      # same property is one line rather than eight.
      #
      # Sites that genuinely mean `Mode::EditBody` and not this keep
      # asking for it directly -- notably the link picker's sync (a
      # sub-state of the editor proper) and the paste dispatch.
      # `SpellMenu` is here because #115's menu is an overlay opened
      # *from inside* the buffer and over it: the caret has not gone
      # anywhere, so neither has the editor's rendering.
      #
      # `LineConflict` is here for the same reason, when its card was
      # unfolded from the editor (#338): leaving it out flipped the pane to
      # the reading view under the card. A card unfolded from the reading
      # view is that view's own (plan 2052 S2b), so the note stays read.
      # The remark editor's mode switches (plan 185 S2d), kept in this file,
      # which owns `Mode::EditBody`: `EditRemark` is editing with the
      # keyboard lent to a remark, and `burl-seams` holds that `@mode` gains
      # no new writing file for a sub-mode of one that already writes it.
      def enter_remark_mode! : Nil
        @mode = Mode::EditRemark
      end

      # Back to where the remark editor was opened from: the source editor,
      # or the reading view (SLICE NAVREMARKS, frame NR4).
      def leave_remark_mode! : Nil
        return unless @mode == Mode::EditRemark
        @mode = remark_reading? ? Mode::Tree : Mode::EditBody
      end

      # "This press has been answered": set by an arm that handles a press
      # in the body pane without placing the caret (plan 185's remark
      # mark, card and editor), and read by `#update_editor_pointer` as
      # `@body_toolbar_press` is, so the frames the button stays down for
      # are swallowed instead of extending a selection. Cleared on the next
      # press and on release. Every write is in this file (`burl-seams`).
      @body_press_consumed = false

      def consume_body_press! : Nil
        @body_press_consumed = true
      end

      # A remark editor opened from the reading view does not count: the
      # note stays in the reading view while the remark is typed (frame
      # NR4), and nothing that asks this may reach the body's buffer then.
      private def editing_body? : Bool
        @mode == Mode::EditBody || @mode == Mode::SpellMenu ||
          (@mode == Mode::LineConflict && @line_conflict_return == Mode::EditBody) ||
          (@mode == Mode::EditRemark && !remark_reading?)
      end

      # The caret goes back to the tree, and the note is saved now
      # (#289).
      #
      # One method rather than the two lines it replaces, because a
      # third one had to go between them and the *order* of all three is
      # what makes it correct:
      #
      #   1. **The mode leaves first.** Everything the stamp is allowed
      #      to do rests on the user no longer being in the buffer --
      #      `#stamp_new_todos!` parks the carets to rewrite a row, and
      #      that is safe only once nobody is typing. Its
      #      `return if editing_body?` is a real gate rather than a
      #      comment about one, and it is only real if the mode has
      #      already moved.
      #   2. **The stamp**, which edits the buffer.
      #   3. **The flush**, which must see the edited buffer. Leaving
      #      the editor is what makes the note durable at all -- the
      #      1.5s debounce is a backstop while you type, not the thing
      #      that makes leaving safe -- so a stamp after the flush would
      #      be a write with nothing to carry it to disk.
      #
      # Moving `@mode` above `#flush_body!` changes nothing else at any
      # of these call sites. The only thing `#flush_body!` asks the mode
      # is whether a spell menu is open over the buffer it may have to
      # rebuild, and every caller here is in `Mode::EditBody` -- the
      # global `escape` action, which is the one that can arrive from
      # `SpellMenu`, closes the menu on its own path.
      #
      # #292 adds a fourth step between 2 and 3, on those same terms:
      # the markdown grammar's flush is another buffer edit, it must be
      # made with nobody typing, and it must be carried to disk by the
      # same save. The two passes are one per grammar and each refuses
      # the other's format, so exactly one of them ever does anything.
      private def leave_body_editor! : Bool
        # An open remark editor goes first, keeping a non-empty draft for
        # the session (plan 185 S2d): leaving the editor is leaving the
        # card it sits in.
        park_remark!
        @mode = Mode::Tree
        # The completer's list is the editor's, and goes with it (plan 430,
        # BUG UPCRASH; burl-coordinator's shape).
        close_stale_recipe_complete!
        close_stale_link_picker! # rule:linkpickerleave-editor
        stamp_new_todos!
        flush_markdown_tasks!
        # Plan 285's backlog (Paul, 2026-10-06: "i just feel its
        # unnecessary"): a leave with nothing changed writes nothing. An
        # unconditional flush moved `updated_at`, rewrote a richtext
        # note's spans in their normalised form and armed the tail save.
        # Gated AFTER the two passes above, which each mark the saver
        # whenever they edit the buffer, so a stamp made on the way out
        # still reaches disk when the debounce had already saved the
        # typing. What the flush also did on a clean leave -- merge a
        # second writer's lines into the buffer -- is the frame's external
        # change poll's job once the editor is gone (clean_leave_spec.cr).
        #
        # **Asked of the content as well as the flag** (plan 285's backlog,
        # 2026-10-07): an edit that reached the buffer without marking the
        # saver was neither flushed here nor autosaved, and the next reload
        # discarded it. Unreachable by lane-cleanleave's trace today; the
        # commit's gate met the same shape (lane-busyfreeze). An unchanged
        # buffer still writes nothing.
        #
        # **Refused at once under a held lock, and the editor stays open**
        # (plan 285, note 400; coordinator, 2026-10-07). The flush asks
        # once, as the autosave does, and a refusal is the autosave's: the
        # backoff retries it, and the footer says `waiting N s`. False tells
        # the caller the leave did not happen, so nothing after it may
        # discard the buffer. Master had neither: its 5 s wait raised out
        # of here, and it survived a real hold only because its own frozen
        # window took the key after the release.
        if (@body_autosaver.dirty? || body_differs_from_base?) && !flush_body_or_defer!
          @mode = Mode::EditBody
          return false
        end
        # #476: the reading caret lands where the editor's was -- last, so
        # it reads the position after the stamp and the flush moved it.
        read_take_from_editor!
        true
      end

      # A click routed only once the editor is really left (note 400): a
      # leave refused under a held lock keeps the editor, and the click
      # with it. A block rather than an `if` at each call site because
      # `#update_edit_body` sits at the complexity limit.
      private def leave_body_editor_then(&) : Nil
        yield if leave_body_editor!
      end

      # Does the buffer say anything the store does not? Asked of
      # `@body_base` -- the blocks `#flush_body!` itself merges against,
      # advanced by every flush -- in memory: no read, no lock, one pass.
      # Equivalent to "would a flush write anything of mine": a line with
      # no id is new, and a known id whose text moved is an edit. A second
      # writer's change is not in it, which is the external-change
      # reload's business, not this flush's.
      private def body_differs_from_base? : Bool
        return true unless @body_editor.line_count == @body_base.size
        @body_base.each_with_index do |block, row|
          return true unless @body_editor.line_id(row) == block.stable_id && @body_editor.line(row) == block.text
        end
        false
      end

      # Did **this** editing session write buffer row *row*?
      #
      # The question ADR-0031 rule 3 declared unanswerable (#289), asked
      # where it has an answer. Its objection was exact about what it
      # objected to: "was this row edited" as a comparison against
      # `@body_base`, which moves forward on every autosave flush, so
      # the answer would depend on whether the 1.5s debounce happened to
      # fire while the user was typing. This compares against
      # `@body_entry_text` instead -- the block texts the buffer was
      # *built* from, captured in `#reload_body_from_tree!` and never
      # advanced by a save -- and the debounce cannot reach it.
      #
      # Three cases, and the middle one is what a `line_id` test alone
      # gets wrong:
      #
      #   * **No id.** A line burl has never stored: typed or pasted
      #     since the buffer was loaded. `TextEditor#line_id`'s own
      #     answer for one, and ADR-0031 rule 2's signal.
      #   * **An id the snapshot does not know.** A line typed *and then
      #     autosaved*: `BodyBlocks.flush!` writes the new blocks' ids
      #     back into the buffer, so the row stops being new by the
      #     first test while being every bit as new in fact. Missing
      #     this is what made rule 2 itself depend on the timer.
      #   * **A known id whose text has moved.** The edit rule 3 wanted
      #     and could not have.
      #
      # A line edited and then edited *back* answers false, which is
      # right: the row is the text it was, and nothing about it was
      # written.
      #
      # It says nothing about *what* a row is -- a task, a checkbox
      # line, prose. The two callers ask different questions of the one
      # fact, and this is only the fact.
      private def body_row_written?(row : Int32) : Bool
        id = @body_editor.line_id(row)
        return true unless id
        entry = @body_entry_text[id]?
        return true unless entry
        entry != @body_editor.line(row)
      end

      # Is buffer row *row* a line this editing session **added**?
      #
      # `#body_row_written?`'s first two cases without its third, and
      # the missing case is a whole ADR clause rather than an
      # optimisation: ADR-0031 rule 2 stamps a line that never existed
      # before, rule 3 leaves an *edited* legacy line to
      # `#toggle_todo!`, and `#stamp_new_todos!` must not quietly become
      # the second of those. A todotxt file somebody else maintains,
      # edited in one place, must not come away with forty lines each
      # claiming to have been created today -- which is the boundary
      # ADR-0031's rule 4 draws and the reason this predicate is
      # narrower than the one above rather than the same one reused.
      private def body_row_added?(row : Int32) : Bool
        id = @body_editor.line_id(row)
        return true unless id
        !@body_entry_text.has_key?(id)
      end

      private def in_body_pane?(px : Int32, py : Int32) : Bool
        # `py < content_h` for the same reason the other two halves are
        # here: the footer runs the full width of the window, so without
        # it a click on the save-state text would put the caret in the
        # body's last line. It was spelled `footer_y` until the
        # shader-trust offer (ticket #124) gave the window a second strip
        # of chrome the panes stop above -- the two numbers were equal
        # then, and `#content_h` was always the thing this meant: "the
        # bottom of where content is". The right-hand bound is the same fact
        # rotated: the CONTEXT column now owns the pixels past
        # `@body_pane_width`, and without it a click on a backlink would
        # put the caret at the end of whichever body line it was level
        # with -- the pane used to run to the window's edge, so an upper
        # bound cost nothing to leave out and now costs a wrong caret.
        !@body_note_id.nil? && px >= @body_pane_x && px < @body_pane_x + @body_pane_width &&
          py >= TEXT_TOP + path_row_h && py < content_h
      end

      # The `[[target]]` text under the pixel (`px`, `py`), or nil --
      # the whole of ticket #17's hit test, both renderers (see the
      # rule at the top of this file).
      #
      # `#structured_body_lines` is the same dispatch `#draw_body_pane`
      # makes, called from the one method that owns it, so "which
      # renderer is on screen" and "which renderer is being hit-tested"
      # cannot become two answers. Its nil is the plain path's yes: a
      # `plain` note, or a structural result with nothing drawable in
      # it, falls through to raw source in both places.
      # The `WikiLinks::Ref`, not its target text (ticket #42): a bound
      # link resolves by *id* and deliberately has no title fall-back
      # (`Notes#resolve_ref`), so a caller handed only the text would
      # have thrown away the half that answers where the link goes --
      # and would silently follow a rename's stale text instead, which
      # is the exact failure `[[Text::id]]` exists to remove.
      private def body_link_at(px : Int32, py : Int32) : LinkTarget?
        body_interaction_at(px, py)[0]
      end

      # The named action under the pixel, or nil (#176) -- a todo.txt
      # checkbox is the only thing that has one so far.
      #
      # Structural view only, and by construction rather than by a
      # guard: `#structured_body_lines` is nil in the editing view (its
      # first line is `return nil if editing_body?`), so the only branch
      # that can produce an action is the branch that draws the box. A
      # click at the same pixel with the caret in the body puts the
      # caret there, exactly as it did before this ticket -- see
      # `#toggle_todo!` for why the *named* action refuses that state
      # too rather than leaving a back door open behind the hit test.
      private def body_action_at(px : Int32, py : Int32) : String?
        body_interaction_at(px, py)[1]
      end

      # Both of the above in one pass: whatever the pixel is over, as a
      # {link, action} pair.
      #
      # One method because `#update_body_link_cursor` runs on every
      # frame the pointer is in this pane and asks both questions of the
      # same pixel. Asked separately that would be two whole
      # `#place_structured` passes per frame over the same lines, which
      # doubles the cost that method's own comment already weighs and
      # accepts one of. The two fields are disjoint on any given span
      # (`StyledSpan#action`), so nothing is lost by finding it once.
      private def body_interaction_at(px : Int32, py : Int32) : {LinkTarget?, String?}
        return {nil, nil} unless in_body_pane?(px, py)
        if lines = structured_body_lines
          span = structured_hit_at(lines, px, py)
          {span.try(&.link), span.try(&.action)}
        else
          # The source view has no checkboxes to find -- it is the raw
          # todo.txt text, where a `[ ]` is not drawn at all and the `x `
          # marker is characters the caret can sit in.
          {source_link_at(px, py), nil}
        end
      end

      # The source view's half: pixel -> character offset -> link,
      # reusing the caret arithmetic a click into the editor already
      # goes through (`#body_position_at`) and the offset conversion
      # `follow_link_at_caret!` already goes through
      # (`#body_offset_of`). Nothing here is new geometry, which is the
      # point -- the blue run was drawn from `Burl::WikiLinks` and is
      # now hit-tested against `Burl::WikiLinks`, so the coloured text
      # and the clickable text are the same characters by construction.
      #
      # `.on`, not `.at`: see `WikiLinks::Ref#covers?` for why a click
      # is asked a half-open question and a caret an inclusive one.
      #
      # Two scanners now (#156), asked in that order: `Burl::WikiLinks`
      # first, then `ExternalLinks` for an `http`/`https` run. The order
      # is not arbitrary and is not a tie-break -- it is which answer is
      # right when both match, and both *can*: `[[see https://x.test]]`
      # is one wikilink to a title that happens to contain a URL, and
      # `BodyTokens#with_link_tokens` colours it as the wikilink for the
      # same reason. The innermost markup wins in the structural view;
      # the outermost wins here, and in both cases the rule is "whatever
      # the drawn colour says", because the hit test and the colour must
      # never disagree about the same characters.
      private def source_link_at(px : Int32, py : Int32) : LinkTarget?
        return nil unless pos = body_position_at(px, py)
        text = body_text
        offset = body_offset_of(pos)
        Burl::WikiLinks.on(text, offset) || ExternalLinks.on(text, offset)
      end

      # The body buffer as one string, joined at most once per change
      # rather than once per caller per frame.
      #
      # `TextEditor#text` is `@lines.join('\n')` and this file used to
      # call it four times a frame between `#update_edit_body`'s
      # before/after compare, the structural dispatch and this hit test
      # -- four whole-buffer allocations per frame, at idle, on a note
      # that had not changed. Everything in here that wants the buffer
      # goes through this now; `@body_editor.text` is still the truth
      # and this is still it, one `String` later.
      private def body_text : String
        @body_text_memo.get(@body_editor, nil) { |lines| lines.join('\n') }
      end

      # Follows the link under (`px`, `py`), and says whether it did.
      #
      # `false` for "nothing here to follow" *and* for a dangling link,
      # which is what makes the caller fall through to the ordinary
      # click in both cases -- see the rule at the top of this file for
      # why a dangling link is not swallowed.
      #
      # `#navigate_to!` and nothing else: it is what reveals the
      # target's ancestors, flushes the body being left, and pushes the
      # Alt+Left history. A second navigation path here would be a
      # second set of those to forget.
      private def follow_body_link_at?(px : Int32, py : Int32) : Bool
        # The editor owns the caret, so it owns the click -- the whole
        # of the gesture rule, in one line, in the one place both
        # renderers and both callers pass through.
        #
        # **Ctrl/Cmd+click is not mentioned here, and that is the answer
        # for this half** (#156). A Ctrl+click in the read-only body
        # arrives at `#handle_click` as an ordinary left press -- see
        # `#update_tree`'s body arm, which tests the button and consults
        # no modifier -- so it follows, for free, with no code and no
        # collision. Writing a modifier check here would have added a
        # second rule to say what one rule already says.
        #
        # The *editing* view's Ctrl+click is a real exception and lives
        # where it collides, in `#add_body_cursor`: a Ctrl+click on a
        # URL opens it rather than adding a caret. See there for the
        # trade that buys, and for why a `[[wikilink]]` does not take
        # the same gesture.
        # The step card's "open" line, in either view (RL8 unit 7, frame
        # u7-03): the card is drawn over the text, so it is asked first.
        return true if recipe_hover_open_at?(px, py)
        return false if editing_body?
        # A verb's words follow to its note, as a link does (plan 430,
        # VERBLINKS item 2, app_verb_links.cr).
        return follow_verb_at_point?(px, py) unless target = body_link_at(px, py)
        case target
        in Burl::WikiLinks::Ref
          # `#resolve_ref`, not `#resolve_title` (ticket #42): the id is
          # authoritative and the text is presentation, so after a rename
          # the text half is stale and resolving by it is how a *bound*
          # link stops following. The two answers only agree for an
          # unbound link, which is precisely the case that never needed
          # this.
          return false unless id = @notes.resolve_ref(target)
          navigate_to!(id)
          true
        in AttachmentRefs::Ref
          # #93's chip. A destination that resolves to nothing falls
          # through to the ordinary click below, which is exactly what a
          # dangling `[[wikilink]]` does one arm up and for the same
          # reason: a note is edited before it is complete, and a
          # reference to an attachment somebody has not added yet is
          # ordinary text until they do.
          #
          # An attachment that resolves but is *absent* is not that
          # case: it is handled, loudly, by `#open_attachment!` saying
          # so in the footer -- so this returns true, because something
          # visible happened.
          return false unless attachment = AttachmentRefs.resolve(@attachments, target.destination)
          open_attachment!(attachment)
          true
        in ExternalLinks::Ref
          # The one place a note body reaches the operating system, and
          # it reaches it through #94's seam rather than through a second
          # `xdg-open` (#156). `Platform.open_url` is what enforces the
          # `http`/`https` allowlist, and its `false` is what makes a
          # refused link fall through to the ordinary click below -- the
          # same treatment a dangling `[[wikilink]]` gets, for the same
          # reason: what a person can actually do about a link that goes
          # nowhere is edit it.
          #
          # **Ours first (#520)**, exactly as `#follow_external_link_at?`
          # does it for the editing view. Without this a `burl://` link
          # was drawn blue here and went to `#open_url`, whose allowlist
          # refuses the scheme -- a link that looked live and did nothing.
          # A `burl://` address naming a note this file does not hold is
          # `false` from both, and falls through like a dangling link.
          return true if follow_burl_link!(target.url)
          Platform.open_url(target.url)
        end
      end

      # Runs the named action under (`px`, `py`), and says whether it
      # did (#176) -- a todo.txt checkbox, and nothing else yet.
      #
      # `@actions[name]?` rather than `@actions[name]`, and the nil is
      # not defensive padding: `#todotxt_lines` only puts a name on a
      # box it can name (see `MAX_TODO_TOGGLES`), so a box past that
      # bound simply has no action and never reaches here -- but a
      # *future* producer that put an unregistered name on a span would
      # otherwise take down the app on a click. Falling through to the
      # ordinary click is the same treatment a dangling link gets, for
      # the same reason: what the user can do about a control that does
      # nothing is edit the text behind it.
      #
      # `false` when nothing was there, so the caller falls through to
      # the caret exactly as it does for a link -- see `#handle_click`,
      # where the two sit in one `unless` because they are two answers
      # to one question ("did the click land on something in this pane
      # that is not text?").
      private def trigger_body_action_at?(px : Int32, py : Int32) : Bool
        return false unless name = body_action_at(px, py)
        return false unless action = @actions[name]?
        action.call
        true
      end

      # The pointer's own answer to "is this blue text a button?".
      #
      # Called once per frame from `#update`. A hand over a link that
      # resolves, the ordinary arrow over everything else *including a
      # dangling one* -- which is what makes the two kinds of blue text
      # tell themselves apart before the click rather than after it,
      # and is the only discoverability this feature has that costs no
      # pixels (a golden cannot photograph a cursor; the X server draws
      # it).
      #
      # `@dangling_links`, not a `#resolve_title` query: that list is
      # already exactly "targets in this body that resolve to nothing",
      # recomputed on selection change and body flush precisely so that
      # nothing has to hit the database per frame (see
      # `#refresh_dangling_links!`). Case-insensitively, because
      # resolution is.
      #
      # It costs a second layout pass, and runs it only when the point,
      # the block or the frame on screen changed (plan 1509 IDLEUPDATE).
      # That needs no invalidation list: it keys on the last drawn frame,
      # and every edit, undo, format switch, resize and font-size change
      # draws one. A cache keyed on those changes themselves would be the
      # "one call site nobody remembered" trade this file's neighbours
      # refuse.
      private def update_body_link_cursor : Nil
        # Asked before the hit test, not after, so the frames that
        # cannot want a hand do not pay for the layout pass either: the
        # editor owns the click while it has the caret, and an overlay
        # owns the input while it is up, so in neither case may the
        # pointer promise a follow that will not happen. Stated as the
        # two surfaces that float over this pane rather than as a list
        # of modes that don't, so a mode added later defaults to the
        # honest answer -- it only has to declare its bounds to be
        # excluded.
        blocked = @mode == Mode::EditBody || @mode == Mode::ContextMenu || !modal_overlay_bounds.nil?
        # The pointer, or the position a script pinned in its place
        # (#514) -- see `@body_link_hover_pinned`. Resolved here rather
        # than where the pin is set, because the drawn list is empty
        # while a script is running.
        #
        # Deliberately *below* `blocked` and feeding the same call: a pin
        # supplies a coordinate and buys no exemption, so a scenario that
        # pins a link and then opens a panel over it gets the same `false`
        # a real pointer would.
        px, py = if (i = @body_link_hover_pinned) && (link = @drawn_body_links[i]?)
                   {link.x + link.w // 2, link.y + link.h // 2}
                 elsif pinned = @body_pointer_pinned
                   pinned
                 else
                   {Raylib.get_mouse_x, Raylib.get_mouse_y}
                 end
        # Kept for `#hovered_row?` (app_question.cr): a question's hover link
        # is placed only while the pointer is on its row, and the next
        # placement reads where the pointer was here.
        @row_hover_point = blocked ? nil : {px, py}
        # Everything below answers "what is under this point on the frame
        # last drawn", and sets only what that answer decides. So a pass
        # with the same point, the same block and no new frame drawn since
        # asks nothing (plan 1509 IDLEUPDATE): an idle window held still
        # re-ran this layout pass every pass, about a sixth of an idle
        # pass with a 730-line note open. `#drawn_frame` moves on every
        # draw, which every edit, undo, resize, font change and reload
        # makes, so no change has to remember to clear this.
        hover_key = {px, py, blocked, drawn_frame}
        return if hover_key == @body_hover_key
        @body_hover_key = hover_key
        ref, action = blocked ? {nil, nil} : body_interaction_at(px, py)
        note_citation_hover(blocked ? nil : citation_marker_at(px, py))
        note_embed_follow_hover(action)
        note_table_row_hover(action)
        note_table_total_hover(action)
        # `#followable_link?` rather than `#dangling_link?` since #156:
        # the two kinds of link have two ways of pointing at nothing (a
        # target that does not resolve, a scheme burl will not hand to
        # the OS) and one visible consequence, which is that the hand
        # does not come up. See there.
        #
        # A checkbox takes the hand on the same terms and for the same
        # reason (#176): it is a control drawn in the same ink as the
        # punctuation around it, so the pointer is the only thing that
        # says it can be clicked before it is. There is no `followable?`
        # question to ask of one -- an action either resolves in
        # `@actions` or was never put on the span -- so its half is just
        # "is there one here".
        wanted = ((hovered = ref) ? followable_link?(hovered) : false) || !action.nil?
        # A verb's words take the hand too: a click follows them (plan 430,
        # VERBLINKS item 2).
        wanted ||= !blocked && !editing_body? && !verb_note_at_point(px, py).nil?
        # A table column's name, or a column being dragged, takes the grab
        # cursor instead of the hand (app_table_column_drag.cr).
        grab = !blocked && table_column_grab_cursor?(action)
        return if wanted == @body_link_cursor && !table_grab_cursor_changed?(grab)
        @body_link_cursor = wanted
        Raylib.set_mouse_cursor(table_cursor_for(grab, wanted).value)
      end

      # `#update_body_link_cursor`'s last {point, blocked, drawn frame}.
      @body_hover_key : {Int32, Int32, Bool, Int32}? = nil

      # Does this link point at nothing, as of the last time the
      # dangling list was recomputed?
      #
      # The pointer shape and the two renderers' colouring ask; the
      # follow path resolves for real (`Notes#resolve_ref`), because a
      # list refreshed on selection change and flush can be a moment
      # behind a note created since, and being a moment behind is fine
      # for a colour and not for a navigation.
      #
      # Keyed on `{id, target}` rather than on the target text alone
      # (ticket #42) -- the same pair `Notes#sync_links!` dedupes on,
      # for the same reason it started to: after `[[Text::id]]` two
      # links reading identically can point at different notes, so
      # `[[Ideas]]` beside a `[[Ideas::<dead id>]]` is one working link
      # and one dangling one, and a list of strings could only have
      # called both dangling.
      #
      # **And a plain link is dangling only if its own target is gone**
      # (#586, folded into plan 188). Under `![[` the id names a line,
      # under `[[` a note, so a dangling `![[X::<note id>]]` and a live
      # `[[X::<note id>]]` carry one pair, and matching the pair alone drew
      # the live link dangling. So a plain ref is matched only against
      # plain entries.
      #
      # **Not symmetric, on purpose.** A ref this view calls an embed may
      # not be one: the reading view scans cmark's text
      # (`ExternalLinks.reading_view_refs`), and cmark has already eaten
      # the backslash of an escaped `\![[...]]`, so that ref reads as an
      # embed while `#refresh_dangling_links!`, scanning the source, files
      # it as the plain link it is (`transclusion-embed-kinds-b` holds
      # that case). A `transclude` ref is therefore matched against any
      # entry with its pair -- unless the caller passes `exact`.
      #
      # **`exact`: the caller's refs are the source's** (burl-ff's P1,
      # plan 188). The source view resolves each link run with
      # `WikiLinks.on` over the editor's raw line, the scanner
      # `#refresh_dangling_links!` files entries by, which reads an escaped
      # `\![[...]]` as the plain link it is (wiki_links.cr's escape rule).
      # Its `transclude` is true exactly when the entry's is (a ref is only
      # ever `transclude` when bound, wiki_links.cr's `.transclusion`, and
      # a bound embed is exactly what `#dangling_of` files as one), so an
      # embed is matched only against embeds and a live embed beside a
      # dangling plain link of its pair -- a hand-written
      # `[[X::<line id>]]`, or since P3 any spelling of one -- draws live
      # (`bound-dead-id-spelling-shared-by-embed`,
      # `p1-escaped-beside-live-embed-edit`).
      #
      # The reading view passes `exact` too, for a ref it could pair with
      # its raw source partner (`#reading_dangling?`, app_citations.cr):
      # its own refs come from cmark's text, where an escaped `\![[...]]`
      # has lost its backslash and reads as an embed, so it asks of the
      # partner instead. Matching the LITERAL ref exactly is not the fix --
      # it draws a dead escaped link live, which `citation-escaped` and
      # `p1-escaped-beside-live-embed-read` pin.
      #
      # Every other caller keeps the asymmetry: a fence or richtext card's
      # links (a markdown card's are paired, against its own text), a code
      # block, a richtext note, the structured view, and the hover hand --
      # which, in the reading view, is asked of the span's link, and that
      # is the raw partner wherever there is one.
      #
      # "Same target" is `LinkIdentity.same_target?`, the ASCII-only fold
      # resolution uses (#395), not a Unicode one: `[[École]]` and
      # `[[école]]` are two targets, and only one of them may be missing.
      #
      # Inside a card the list is the quoted note's, not the host's
      # (`@card_dangling`, plan 188's backlog): a card's links are
      # coloured as its source colours them. The predicate is the same.
      private def dangling_link?(ref : Burl::WikiLinks::Ref, exact : Bool = false) : Bool
        (@card_dangling || @dangling_links).any? do |(id, target, embed)|
          (exact ? ref.transclude == embed : ref.transclude || !embed) && id == ref.id &&
            Burl::LinkIdentity.same_target?(target, ref.target)
        end
      end

      # The guard and the question together, because they travelled as a
      # pair to five call sites and a pair copied five times is not one
      # rule asked five times (#97).
      #
      # `#dangling_link?` above is the rule; `ref.is_a?(...)` is the
      # part that decides WHO MAY BE ASKED, and it is just as much a
      # decision -- "resolves to no note in this database" is not a
      # question a URL or an attachment reference has an answer to. Two
      # of the five copies were a draw and its own recorder computing it
      # independently, which is the shape that produced this branch's one
      # real defect: a recorder deriving a property from a channel only
      # one format populates. Held together by construction now rather
      # than by five people copying correctly.
      private def dangling_ref?(ref, exact : Bool = false) : Bool
        ref.is_a?(Burl::WikiLinks::Ref) && dangling_link?(ref, exact)
      end

      # Ctrl+click's half of multi-cursor: drop an additional caret
      # wherever the pointer is, leaving every existing one where it is.
      #
      # A `def`, not a `private def`, for the same reason `handle_click`
      # is: `#update_edit_body`'s real Ctrl+click and `#run_script`'s
      # `"add-cursor:x:y"` both go through this one method, so a
      # scripted multi-cursor scenario exercises the gesture a user
      # actually makes rather than poking `TextEditor` directly.
      #
      # ## The one place a second caret cannot go (#156)
      #
      # **A Ctrl/Cmd+click that lands on an `http`/`https` URL opens the
      # URL instead of adding a caret.** That is the reporter's call, and
      # it overrules the obvious reading of this file's own gesture rule
      # -- which said a modifier was rejected for links precisely because
      # Ctrl+click was spoken for here. It is spoken for; the URL takes
      # it anyway, in the one place the two overlap.
      #
      # The trade, stated rather than discovered later: **the one place
      # you cannot put a second cursor is inside a URL.** Everywhere else
      # on the line -- including one character either side of the address
      # -- Ctrl+click adds a caret exactly as it always has, and that
      # narrowness is the whole reason the exception is acceptable. It is
      # also what the two `url-ctrl-click-*` render scenarios pin down,
      # as a pair straddling the boundary, because the boundary is where
      # this will break.
      #
      # A `[[wikilink]]` deliberately does **not** take the gesture:
      # Ctrl+click inside one still adds a caret. Following a wikilink is
      # navigation, so doing it from the editor would abandon the multi-
      # caret state the user is in the middle of building, and Ctrl+Enter
      # already reaches it from the caret. A URL opens *another
      # application* and leaves burl exactly where it was, which is why
      # it can afford to interrupt an editing gesture and a jump cannot.
      #
      # Decided here, in the method both the real Ctrl+click and
      # `"add-cursor:x:y"` pass through, rather than in
      # `#update_edit_body` -- the same "no back door" rule that put
      # `#follow_body_link_at?` inside `#handle_click`'s callee rather
      # than beside it. A scripted step reaches this exception; nothing
      # can script its way past it.
      def add_body_cursor(px : Int32, py : Int32) : Nil
        return unless in_body_pane?(px, py)
        return if follow_external_link_at?(px, py)
        return unless pos = body_position_at(px, py)
        @body_editor.add_cursor_at(atomic_pos(pos, nil))
      end

      # Opens the `http`/`https` URL under (`px`, `py`), and says whether
      # it did (#156).
      #
      # The editing view's half of the follow, and deliberately *not*
      # `#follow_body_link_at?` with the mode guard relaxed: that method
      # is the read-only body's rule and its first line is "the editor
      # owns the caret, so it owns the click", which is still true of an
      # ordinary click and must stay one line rather than becoming a
      # condition. This is the narrow exception beside it, and it answers
      # only about external links -- a `[[wikilink]]` under a Ctrl+click
      # falls through to the caret, see `#add_body_cursor`.
      #
      # `Platform.open_url` again, so the allowlist is enforced by the
      # same call the other two gestures make. A `javascript:` link
      # cannot reach here from the editing view anyway -- the source
      # view's scanner only ever finds the two allowed schemes -- but
      # this must not be the one path that assumes that.
      #
      # **Two destinations now, and the split is a security boundary
      # rather than a convenience (#458).** `ExternalLinks` scans for
      # `Platform::LINK_SCHEMES`, which is the opener's allowlist plus
      # `burl` -- so what it hands back is no longer guaranteed to be
      # something the OS may be asked to launch. A `burl://` address is
      # resolved *here*, against the database already open, and never
      # reaches `Platform.open_url`; if it did, a note body could ask
      # the desktop to launch whatever has registered that scheme, which
      # is exactly what `URL_SCHEMES`' comment refuses to allow.
      #
      # Ours first, because the test is exact -- `NoteRef.parse` returns
      # nil for everything that is not one of ours -- and because a
      # `burl://` run that fell through to `#open_url` would be refused
      # by the allowlist and silently do nothing: a link drawn live,
      # coloured live, and inert.
      private def follow_external_link_at?(px : Int32, py : Int32) : Bool
        return false unless target = body_link_at(px, py)
        return false unless target.is_a?(ExternalLinks::Ref)
        return true if follow_burl_link!(target.url)
        Platform.open_url(target.url)
      end

      # --- ticket #42: a bound link is one token to the caret ----------
      #
      # **The caret never goes inside a `[[Text::id]]`.** It rests at the
      # first or the last character and nowhere between; arrows step
      # over the whole thing, a click on any part of it lands on the
      # nearer edge, and Backspace behind it (or Delete in front of it)
      # removes the link entire.
      #
      # That is containment, not decoration. Hiding the id means the
      # text on screen is no longer the text in the buffer, and every
      # display/buffer mapping goes wrong in the same place: a position
      # *inside* the hidden run, which has no column on screen to name.
      # Making the token atomic means no call site ever has one -- so
      # the mapping in `BodyDisplay` only ever has to skip whole runs,
      # and `#body_offset_of`, `rich_spans` and `WikiLinks`' own offsets
      # all keep counting the buffer exactly as they did. Obsidian's
      # live preview and Notion both work this way.
      #
      # **Only bound links.** ADR-0016 says "links become atomic tokens"
      # and this is deliberately the narrower rule, because the whole
      # argument above is about the hidden run: an unbound `[[Ideas]]`
      # has none, so a caret inside it is an ordinary caret in ordinary
      # characters and there is nothing to protect it from. Taking the
      # wider reading would have made a link somebody is still typing --
      # the one they most want to fix a letter of -- undeletable except
      # whole, in exchange for nothing. The distinction is the one the
      # colour already draws: a link that is *bound* is a thing, a link
      # that is only text is text.
      #
      # Accepted with it, as the ticket states: editing a bound link's
      # display text is a deliberate act (delete it and write it again,
      # or #41's picker), and undo restores the whole token. What is
      # explicitly *not* affected is the file format -- a hand-written
      # or externally-edited `[[Title::id]]` still parses, because this
      # is a rule about a caret and not about a body.
      #
      # **Multi-cursor is no longer an exception** (ticket #63). It was
      # one, and the reason was purely mechanical: the only way to put a
      # caret somewhere was `TextEditor#move_to`, which collapses every
      # cursor onto one -- the right answer for a click, and a disaster
      # as a way to rescue one stray secondary caret, since it would
      # delete the rest. So each of the three enforcement points below
      # gave up whenever a second caret existed, and `Ctrl+D` or
      # Ctrl+click could put a caret inside a link where the id is
      # hidden, with typing there editing text nobody can see.
      #
      # That is narrow, and it was still the wrong shape: the paragraph
      # above claims *no call site ever needs a caret position inside a
      # hidden run*, and a containment argument with a known hole is not
      # a containment argument. `TextEditor#move_each` (a shard change,
      # since the gap was the shard's) rewrites every cursor where it
      # stands without collapsing them, which is the missing verb; and
      # `#select_next_occurrence`'s new block lets `Ctrl+D` refuse an
      # occurrence rather than land a caret this file then has to
      # rescue. Neither knows what a wiki link is -- both take positions
      # and hand positions back, and the rule stays here.

      # The bound link that `pos` is strictly inside, or nil.
      #
      # "Strictly": `Ref#covers?` is half-open, so a caret one past the
      # final `]` is already outside, and `pos.col == ref.start` is
      # excluded here because the first character is one of the two
      # places the caret is allowed to be.
      #
      # An embed, `![[Title::<line id>]]` (plan note 188), is one token
      # with its `!`: `WikiLinks` widens the `Ref` over the prefix, so
      # `ref.start` is the `!` and a caret between it and `[[` is inside.
      #
      # **An image anchor deliberately does not come through here, and
      # the reason is the paragraph above** (#91). The atomicity this
      # method provides exists because a bound link has a HIDDEN RUN: a
      # caret inside it has no column on screen to name, so no call site
      # may ever hold one. An image span occupies exactly ONE character
      # -- forced by `RichText#normalize` rejecting an empty span, not
      # chosen -- and a single character has no interior. The caret can
      # be at the anchor or one past it and nowhere between, so there is
      # no position to protect it from.
      #
      # #91 names "#42's atomic-token work" as the precedent for its
      # anchor, and it is the precedent for the SHAPE rather than a
      # mechanism to import: the property comes out of the encoding, and
      # importing this machinery would be a guard over a state that
      # cannot arise. The same reasoning this method already makes about
      # an unbound `[[Ideas]]` -- no hidden run, nothing to protect.
      #
      # What an image DOES still need is in the layout piece, not here:
      # the image is wider than the glyph of the character it anchors, so
      # a pixel hit test measuring that character will not land where the
      # picture is.
      #
      # The quote of a recipe step's place, `table named "Filed::<id>"`, has a
      # hidden run too (plan 430, RL9a; slice 3), and it is the id *and its closing
      # quote* that are one token: the caret rests before the id, at the
      # end of the name as drawn, or after the quote. Past the id and
      # before the quote is the same place on screen, where typing would
      # join the id and Backspace would eat it. A step that remembers
      # links its note, so the `[[` gate holds for both.
      private def atomic_link_at(pos : RaylibWidgets::TextEditor::Pos) : AtomicToken?
        line = @body_editor.line(pos.row)
        return nil unless line.includes?(Burl::WikiLinks::OPEN)
        ref = Burl::WikiLinks.on(line, pos.col)
        return AtomicToken.new(ref.start, ref.end_index) if ref && ref.bound? && pos.col > ref.start
        atomic_place_ids(line).find { |token| token.start < pos.col < token.end_index }
      end

      # What the caret passes whole: its first column and one past its last.
      # `table` is an id and its closing quote, which a click never means:
      # it means the end of the name.
      private record AtomicToken, start : Int32, end_index : Int32, table : Bool = false

      private def atomic_place_ids(line : String) : Array(AtomicToken)
        BodyDisplay.place_ids(line).map { |(at, size)| AtomicToken.new(at, at + size + 1, table: true) }
      end

      # `pos`, moved out of any bound link it is inside.
      #
      # `forward` is the direction the caret was travelling -- true
      # leaves it after the link, false before it, nil (a click, or a
      # move with no direction to speak of) takes the nearer edge, which
      # is what makes clicking the left half of a link put the caret in
      # front of it and the right half behind it.
      private def atomic_pos(pos : RaylibWidgets::TextEditor::Pos,
                             forward : Bool?) : RaylibWidgets::TextEditor::Pos
        ref = atomic_link_at(pos)
        return pos unless ref
        col = case forward
              when true  then ref.end_index
              when false then ref.start
              else
                return RaylibWidgets::TextEditor::Pos.new(pos.row, ref.start) if ref.table
                (pos.col - ref.start) <= (ref.end_index - pos.col) ? ref.start : ref.end_index
              end
        RaylibWidgets::TextEditor::Pos.new(pos.row, col)
      end

      # Put every caret back on a token boundary after a frame that
      # moved it, having remembered where each of them started.
      #
      # One call at the end of `#update_edit_body` rather than a guard
      # per motion: arrows, Home/End, a click, a drag, undo and redo all
      # move the caret, several of them without passing through anything
      # the others do, and "the caret moved this frame" is a single
      # before/after compare -- the same trick the autosaver's own edit
      # detection already leans on two lines further down, and for the
      # same reason (a dozen call sites, one fact).
      #
      # Every caret, not just the primary (ticket #63): `#move_each`
      # rewrites each cursor where it stands, so correcting a secondary
      # caret no longer costs the others.
      #
      # Each cursor keeps its **own** anchor, which is why this goes
      # through whole `CursorState`s rather than an `extending:` flag --
      # there is no value of that flag meaning "each of you keep
      # whatever anchor you already had". So a Shift+arrow that ran into
      # a link still extends *that* caret's selection over the whole of
      # it, a plain arrow still starts no selection, and a third caret
      # quietly selecting something else is not disturbed by either. The
      # dropped sticky column is `#move_to`'s old behaviour kept
      # deliberately: the snap is a correction, and a Down after it
      # should aim from where the caret actually is.
      #
      # `before` is positionally aligned with the cursor list, which
      # holds for every motion -- `#move_each` is a map, so it preserves
      # order and count -- and can only be short where the frame *added*
      # a caret, which is `Ctrl+D` and Ctrl+click. Those have no
      # recorded origin and so leave by the nearer edge; that degrades
      # the direction a caret leaves by, never whether it leaves.
      #
      # Nothing is written back when nothing needs moving, which is not
      # an optimisation but a correctness point: `#move_each` clears
      # `TextEditor`'s coalescing marker, and calling it every frame
      # would give a held key one undo step per character.
      private def snap_caret_out_of_link!(before : Array(RaylibWidgets::TextEditor::Pos)) : Nil
        cursors = @body_editor.cursors
        snapped = cursors.map_with_index do |state, i|
          was = before[i]?
          pos = state.cursor
          next state if was == pos
          next state unless ref = atomic_link_at(pos)
          forward = if was.nil? || was.row != pos.row
                      nil
                    elsif was.col <= ref.start
                      true
                    elsif was.col >= ref.end_index
                      false
                    end
          target = atomic_pos(pos, forward)
          next state if target == pos
          RaylibWidgets::TextEditor::CursorState.new(target, state.anchor)
        end
        return if snapped == cursors
        i = -1
        @body_editor.move_each { |_| i += 1; snapped[i] }
      end

      # Backspace behind a bound link, or Delete in front of one, takes
      # the whole token -- the other half of the rule above, and the
      # half a user meets first.
      #
      # Selected and deleted rather than deleted character by character
      # so it is *one* edit: `TextEditor` snapshots per edit, so 52
      # `delete_backward`s would be 52 presses of Ctrl+Z to put back
      # something the user removed with one press of Backspace.
      #
      # This only does the *selecting*, and the ordinary delete follows
      # it -- it used to do both and answer "I consumed the keystroke",
      # which worked precisely because there was only ever one caret to
      # consume it for. With several, one caret can be behind a link
      # while another sits in plain text, and swallowing the key would
      # have starved the second one while letting it through would have
      # eaten one character of the link. Selecting first and then
      # deleting normally gets both right in one edit, because a delete
      # over a selection already removes it whole: `delete_backward` at
      # a selecting cursor takes the selection, and at a bare one takes
      # its character, in the same sweep and the same undo step.
      #
      # A cursor that is *already* selecting is left alone, so Backspace
      # over a selection that happens to end at a link still deletes
      # what the user selected.
      private def select_link_tokens!(backward : Bool) : Nil
        cursors = @body_editor.cursors
        # The cheap gate first, so the common Backspace pays a
        # substring check per caret and nothing else.
        return unless cursors.any? do |c|
                        c.anchor.nil? && @body_editor.line(c.cursor.row).includes?(Burl::WikiLinks::OPEN)
                      end
        selected = cursors.map do |state|
          pos = state.cursor
          next state unless state.anchor.nil?
          line = @body_editor.line(pos.row)
          next state unless line.includes?(Burl::WikiLinks::OPEN)
          tokens = Burl::WikiLinks.extract(line).select(&.bound?).map { |r| AtomicToken.new(r.start, r.end_index) }
          tokens.concat(atomic_place_ids(line))
          ref = tokens.find { |r| backward ? r.end_index == pos.col : r.start == pos.col }
          next state unless ref
          RaylibWidgets::TextEditor::CursorState.new(
            RaylibWidgets::TextEditor::Pos.new(pos.row, ref.end_index),
            RaylibWidgets::TextEditor::Pos.new(pos.row, ref.start))
        end
        return if selected == cursors
        i = -1
        @body_editor.move_each { |_| i += 1; selected[i] }
      end

      # --- #187: Tab in the body ---------------------------------------
      #
      # ## Soft tabs, and what hard tabs would have cost
      #
      # Tab inserts **spaces**. The buffer, and therefore the `.burl`
      # file, never holds a `\t` that burl put there.
      #
      # The decision turns on one measured fact: `Fonts.load` bakes
      # `Fonts::CODEPOINTS`, which starts at codepoint 32 -- so **tab is
      # codepoint 9 and is below the atlas entirely**. There is no glyph
      # for one, `#measure_text` returns whatever the fallback measures,
      # and nothing anywhere expands one to a tab stop.
      #
      # Hard tabs would therefore not have been "store a different
      # character". Every place this app turns characters into pixels
      # would have to compute a stop: `#prefix_width` and
      # `#visual_column_for_pixel` (the caret's two directions),
      # `#token_runs` and the hit test — the cluster #167 declined to
      # split precisely because it is called from both the drawing and
      # the input sides — plus `TextEditor#wrap_measured`,
      # `Reflow`'s column counting (#158), the structural markdown and
      # richtext views, which measure their own runs, and a decision
      # about what the atlas does with codepoint 9. Every one of those
      # is a place a golden would move. Against that, soft tabs are a
      # keybinding and an edit operation, and every existing
      # measurement, wrap and caret calculation keeps working untouched.
      #
      # What that costs, stated rather than hidden: a note whose author
      # wanted literal tabs cannot have them, and the width is baked in
      # at the moment the key is pressed rather than being a view
      # preference somebody can change afterwards. If hard tabs are ever
      # wanted, the list above is the bill.
      #
      # A `\t` that reached a body some other way — a paste, an import,
      # the MCP server — is left exactly where it is. Rewriting stored
      # text on the way past is not something a Tab key gets to do, and
      # `TextEditor#outdent_lines` takes a leading one as a whole indent
      # so Shift+Tab can at least get it back out. It draws as the
      # atlas's fallback glyph, which is the pre-existing bug #187 asks
      # about and is filed rather than fixed here.
      #
      # ## What each format does with an indent
      #
      # All five go through this one buffer, so none of them is
      # *prevented* from being indented. Two have opinions:
      #
      #   * **markdown** — four leading spaces on a top-level line that
      #     does not follow a paragraph is an indented code block, in
      #     #161's editing lexer and in cmark alike. With the default
      #     `tab_size` of 4 that is what one Tab at a paragraph start
      #     does, and it is the format's own rule being honoured rather
      #     than a surprise burl invented. Inside a list, no indent
      #     changes the colouring at all.
      #   * **todo.txt** — indentation is not part of the grammar.
      #     `Todotxt.parse_line` lstrips and keeps the indent verbatim
      #     in `Layout#indent`, so an indented task still parses (`x `,
      #     `(A) `, `+project`, `@context`, `due:` and the dates all
      #     match against the stripped remainder) and still round-trips
      #     byte for byte. The *reading* view draws every task flush
      #     left, so the indent is invisible there — filed, not fixed.
      #
      # **plain** keeps it literally, **code** is where leading
      # whitespace is the whole point, and **richtext** is the one that
      # needed real work: its spans are character offsets into the body,
      # which is what `#shift_rich_spans_by_row!` is for. Verified
      # rather than assumed: nothing on the save path strips or
      # normalises leading whitespace, so what Tab inserts is what the
      # database holds.

      # Enter, in whichever editor has the keyboard: the body, the
      # guidance box or a remark. A named verb, as Tab's are, so a render
      # scenario reaches the same call the key does (BUG GUIDECARET).
      # The box and the remark follow their caret here, as `#type_char`
      # does, because a script step runs no frame to follow it; a real
      # key's frame follows again, which moves nothing.
      def insert_newline! : Nil
        case @mode
        when Mode::EditBody
          @body_editor.insert_newline
        when Mode::EditGuidance
          @guidance_editor.insert_newline
          follow_guidance_caret!
        when Mode::EditRemark
          @remark_editor.insert_newline
          follow_remark_caret!
        when Mode::MergeEditor
          @merge_editor.try &.resolution.insert_newline
        when Mode::ShaderEdit
          @shader_editor.insert_newline
          follow_shader_caret!
        end
      end

      # Tab. With no selection anywhere this inserts one indent at each
      # caret; with any selection it indents every line the selection
      # touches, keeping the selection.
      #
      # **Any selection, not only a multi-line one.** The alternative —
      # replacing a selected word with an indent, which is what a code
      # editor does — loses text somebody selected to a key they pressed
      # to move it, and burl is a notes app whose Tab has no history of
      # doing anything at all. One rule reads better than two, and
      # Shift+Tab has only ever had the one meaning anyway.
      #
      # **A caret mid-line inserts a whole indent rather than aligning
      # to the next tab stop.** Alignment is what a soft-tab code editor
      # does and it buys nothing here: the UI font is proportional (an
      # `i` and a `w` are not the same width — `#position_body_cursor`
      # is a whole method about that), so a column computed to a
      # multiple of four lines nothing up on screen. What it would cost
      # is that Tab's effect depends on where the caret happens to be,
      # invisibly. "One press, one indent" is the rule at every caret,
      # in every selection, on every line.
      def indent_body_lines! : Nil
        # The guidance box shares Tab (2026-09-24). No rich spans to
        # shift there and no body scroll to follow.
        if @mode == Mode::EditGuidance
          @guidance_editor.selection_ranges.empty? ? @guidance_editor.insert_text(@settings.indent_string) : @guidance_editor.indent_lines(@settings.indent_string)
          return
        end
        # A remark's Tab is the remark's (plan 185 S2d), and it has to be
        # asked BEFORE the guard below: `#editing_body?` is true while a
        # remark has the keyboard, so without this arm Tab indented the
        # body's lines behind the card.
        if @mode == Mode::EditRemark
          @remark_editor.selection_ranges.empty? ? @remark_editor.insert_text(@settings.indent_string) : @remark_editor.indent_lines(@settings.indent_string)
          return
        end
        # A shader's Tab is the shader's (plan 186 slice 10), for the same
        # reason: `#shader_tab!` says what it does there.
        if @mode == Mode::ShaderEdit
          shader_tab!
          return
        end
        return unless editing_body?
        # Typing hands the body view back to the caret after a wheel
        # scroll (#75), and so does this: the line that grew may be off
        # screen.
        @body_scroll.follow!
        if @body_editor.selection_ranges.empty?
          # `#insert_text` inserts at every cursor in one undo step and
          # reports nothing per line, which is right -- these insertions
          # are mid-line at arbitrary columns and have no per-line
          # shape. Nothing is left for `#sync_rich_spans!` to do
          # differently: the ordinary before/after compare is exact for
          # one caret, and for several it is the same approximation
          # typing at several carets already makes.
          @body_editor.insert_text(@settings.indent_string)
        else
          before = body_text
          changed = @body_editor.indent_lines(@settings.indent_string)
          @rich_row_shifts = {changed, before} unless changed.empty?
        end
      end

      # Shift+Tab: outdent every line the selection touches, or the
      # caret's own line when nothing is selected.
      #
      # No insert half, deliberately -- Shift+Tab has exactly one
      # meaning, which is why this is not the mirror image of
      # `#indent_body_lines!` and does not consult the selection at all
      # beyond asking the editor which rows it covers.
      #
      # A press that changes nothing -- no line had any indent to lose --
      # leaves no trace at all: `#outdent_lines` reports an empty list
      # and pushes no undo entry, so the frame's own before/after
      # compare finds the text unchanged and the note is never marked
      # dirty for it.
      #
      # Neither of these two tells the autosaver anything itself, and
      # neither re-maps a span. Both are the caller's job, and the
      # caller is whichever of `#update_edit_body`'s end-of-frame
      # compare and `#run_script`'s per-step one is running -- see
      # `#sync_rich_spans!` for why the description is left for them
      # rather than acted on here.
      def outdent_body_lines! : Nil
        if @mode == Mode::EditGuidance
          @guidance_editor.outdent_lines(@settings.tab_size_clamped)
          return
        end
        # `#indent_body_lines!`'s arm, for the same reason.
        if @mode == Mode::EditRemark
          @remark_editor.outdent_lines(@settings.tab_size_clamped)
          return
        end
        if @mode == Mode::ShaderEdit
          @shader_editor.outdent_lines(@settings.tab_size_clamped) unless @shader_name_focused
          return
        end
        return unless editing_body?
        @body_scroll.follow!
        before = body_text
        changed = @body_editor.outdent_lines(@settings.tab_size_clamped)
        @rich_row_shifts = {changed, before} unless changed.empty?
      end

      # One typed character arriving somewhere -- the single place that
      # decision is made, for the real per-frame `GetCharPressed` drains
      # (`#update_edit_body`, `#update_find`) and for `#run_script`'s
      # `"type:"` alike.
      #
      # It used to be two: the script step called
      # `TextEditor#insert_char` itself, which was harmlessly identical
      # right up until "insert at the cursor" stopped being one
      # unambiguous thing. A scripted typing test that quietly only
      # ever fed one hardcoded cursor would assert nothing at all about
      # the multi-cursor path it looks like it is covering -- the exact
      # "no back door" failure `build_actions`' own comment is about,
      # arrived at from the other direction.
      #
      # Find-as-you-type made this a real *router* rather than a guarded
      # single destination, and that is why it earns being one method:
      # `"type:hello"` now reaches the query field for the same reason a
      # keyboard does, with no second script primitive and no second
      # place that has to remember what mode it is in. `Mode::Rename`
      # joined it once the rename row stopped being a raygui text box
      # (double-click rename needed the title to arrive *selected*,
      # which raygui's box cannot express) -- all three destinations are
      # now hand-drawn buffers this method owns the routing for, which is
      # what let ticket #16 give the same treatment to Ctrl+V. Modes with
      # nothing listening for characters still fall through to nothing.
      def type_char(ch : Char) : Nil
        return note_find_type_char(ch) if note_find_open?
        return uconv_type_char(ch) if uconv_picker_open?
        return recipe_verb_type_char(ch) if recipe_verb_value_focused?
        case @mode
        when Mode::EditBody
          # #285's pairs editor is the one field that opens *inside*
          # this mode rather than as a mode of its own, so it is the
          # one arm here with a second question in it. `#focused_field`
          # asks the same one.
          return todo_pairs_type_char(ch) if todo_pairs_panel_open?
          # Typing hands the body view back to the caret after a wheel
          # scroll (ticket #75). `Scrollbar#follow` re-arms itself
          # whenever the caret changes *visual line*, which is most
          # keys -- but a character inserted into the middle of a line
          # leaves that index alone, and text appearing off-screen while
          # you type is exactly the failure this ticket is about.
          @body_scroll.follow!
          @body_editor.insert_char(ch)
        when Mode::EditGuidance
          # #525: straight into the guidance buffer. No `follow!` --
          # the section does not scroll, it is capped.
          @guidance_editor.insert_char(ch)
          # The caret must stay in the box while you type into it,
          # which is the one thing scrolling has to get right for an
          # EDITABLE box rather than a readable one.
          follow_guidance_caret!
        when Mode::EditRemark
          # Plan 185 S2d: into the remark, and never the body behind it.
          @remark_editor.insert_char(ch)
          follow_remark_caret!
        when Mode::Find        then find_type_char(ch)
        when Mode::Search      then search_type_char(ch)
        when Mode::Rename      then rename_type_char(ch)
        when Mode::KeyBindings then kb_type_char(ch)
          # #213's table cell. The *first* arm this method has had for
          # `Mode::Tree`, and it is not a reversal of "the tree takes no
          # text": `#table_cell_type_char` is a no-op unless a cell holds
          # the caret, so what this says is that the keyboard in Tree mode
          # goes to the table when there is a caret in one and nowhere
          # otherwise. Routed through here rather than read straight out
          # of `GetCharPressed` in `#update_table_cell_keys`, for the
          # reason `#theme_type_char` is: `type:foo` is a scenario step,
          # and a field a script cannot type into is a field nothing
          # verifies.
        when Mode::Tree
          table_cell_type_char(ch)
          # Plan 308's field: a no-op unless it has the caret, as above.
          question_field_type_char(ch)
          # Plan 1009's table filter field, on the same terms.
          table_filter_type_char(ch)
          # Plan 1009's new-column name field (app_board_drag.cr), likewise.
          board_naming_type_char(ch)
          # #507's saved-view query row, on `Mode::Tree`'s terms exactly:
          # `#view_query_type_char` is a no-op unless that field has the
          # keyboard, so what this says is that typing while a reference
          # is shown goes to the query row when there is a caret in one
          # and nowhere otherwise.
        when Mode::Tasks then view_query_type_char(ch)
          # ADR-0027 (#215): the Resolution pane, and only that one of the
          # merge editor's three -- Mine/Theirs are read-only by the same
          # "never call a mutating method on them" convention
          # `app_merge_editor.cr` documents. `.try` rather than `.not_nil!`
          # for the same defensiveness every other arm here has against a
          # stale mode.
        when Mode::MergeEditor then @merge_editor.try &.resolution.insert_char(ch)
          # #166's hex field, and it is here rather than in a
          # `Raygui.text_box` for the reason `#draw_find_field` gives:
          # raygui's box reads the keyboard itself from inside its own
          # draw call, so `BURL_UI_SCRIPT` can never reach it. Routing it
          # through this one method is what makes `type:#1d2021` a
          # scenario step.
        when Mode::ThemeEditor then theme_type_char(ch)
          # #248's filename field, and the fourth destination this router
          # has. `#browse_type_char` is a no-op unless the open browser's
          # purpose actually writes something -- the same shape the
          # `Mode::Tree` arm above has, where the mode alone does not
          # decide whether there is anywhere for a character to go.
        when Mode::FileBrowser then browse_type_char(ch)
          # #563 S6b's collector address and CA path, here for
          # `Mode::ThemeEditor`'s reason one arm up. A field a script
          # cannot type into is a field nothing verifies, and this panel's
          # whole subject is a value somebody types.
        when Mode::Tracing  then tracing_type_char(ch)
        when Mode::Identity then identity_type_char(ch)
          # The Serve panel's address and code, through the method
          # `#update_serve` also calls, so a scripted `type:` takes the
          # keyboard's path (serve-small-window-type-hidden).
        when Mode::Serve     then serve_type_char(ch)
        when Mode::Proposals then proposal_type_char(ch)
        when Mode::ShaderEdit
          # Plan 186 slice 10: a new shader's name, or its source.
          if @shader_name_focused
            @shader_name_field.insert_char(ch)
          else
            @shader_editor.insert_char(ch)
            follow_shader_caret!
          end
        end
      end

      # Cyclomatic complexity 48 against the tree's limit of 30 (#304).
      # This is a raylib per-frame input handler: a chain of
      # `Key.pressed?` tests whose *order* is the semantics -- Escape
      # unwinds the outermost open layer first, and #231/#232 were both
      # bugs in that ordering rather than in any one branch. A metric
      # counting branch points cannot see an ordering, and
      # `press_route.cr` is what extracting from here actually looks
      # like: it was done for testability, it is the right seam, and
      # `PressRoute.body_gesture` still scores 13. The count moves; it
      # does not go away.
      #
      # **The exemption is gone since 2026-09-24**: the editing core moved
      # to `#update_editor_input` to be shared with the guidance box, and
      # split there into motion, pointer and chords, so no method in the
      # chain is over the limit any more. The ordering the argument above
      # protects is kept, and `#update_editor_input` states it.
      # Escape in an editor: true when it was pressed and answered. The
      # row is `Keys::DefaultRows.editor_commits`' `editor-escape`.
      private def escape_editor? : Bool
        dispatch_keys(Keys::Chain::EditorEscape) do |row|
          fire!(row)
          true
        end
      end

      # `"editor-escape"`: unwinds one layer of whichever editor has the
      # keys.
      private def editor_escape! : Nil
        case @mode
        when Mode::EditBody
          # The pairs editor (#285) is the outermost layer when it is
          # open: it has the keyboard, so Escape gives the keyboard
          # back before it does anything to the carets or the mode.
          if todo_pairs_panel_open?
            close_todo_pairs_panel!
            return
          end
          # Escape unwinds one layer at a time: with several carets it
          # drops back to one and stays in the editor, and only a
          # second press leaves. Collapsing *and* leaving on the same
          # press would make an accidental Ctrl+D cost the caret
          # position as well as the extra cursors.
          if @body_editor.cursors.size > 1
            @body_editor.collapse_to_primary
            return
          end
          # A merge open from "Take both" (app_take_both.cr): Escape puts
          # the line back and stays in the editor, the conflict still open.
          if line_merge
            put_back_line_merge!
            return
          end
          leave_body_editor!
        when Mode::EditGuidance
          if @guidance_editor.cursors.size > 1
            @guidance_editor.collapse_to_primary
            return
          end
          leave_guidance_editor!
        when Mode::EditRemark
          if @remark_editor.cursors.size > 1
            @remark_editor.collapse_to_primary
            return
          end
          cancel_remark!
        end
        nil
      end

      # Whether an editor has the keys. The `editor-*` verbs act only then,
      # as `"newline"` and `"indent-lines"` do: any scenario step can name
      # them, and outside an editor `#input_editor` is the body behind the
      # reading view, which an edit there would change without the guards
      # that refuse one (burl-support2's break pass on plan 1501 slice 2c1;
      # `keymap_dispatch_spec.cr`, "the editor-* verbs outside an editor").
      # The merge editor's Resolution pane is not one of these: undo, the
      # motions and the deletions answer it in their own arm (slice 2c3,
      # `#merge_move!`), and Escape and Ctrl+D do not act there.
      private def editor_has_keys? : Bool
        @mode.edit_body? || @mode.edit_guidance? || @mode.edit_remark? ||
          # The shader editor (plan 186 slice 10), while its source has the
          # keys: with a new shader's name field focused, a motion would
          # move the source's caret behind the field.
          (@mode.shader_edit? && !@shader_name_focused)
      end

      # `"editor-undo"` and `"editor-redo"`.
      private def editor_undo!(redo : Bool) : Nil
        return merge_undo!(redo) if @mode.merge_editor?
        return unless editor_has_keys?
        redo ? input_editor.redo : input_editor.undo
        nil
      end

      # `"editor-left"` and the other motions. Left and Right move one
      # character; Up, Down, Home and End run over the drawn rows
      # (`#input_move_visual`).
      private def editor_move!(kind : Symbol, extending : Bool) : Nil
        return merge_move!(kind, extending) if @mode.merge_editor?
        return unless editor_has_keys?
        ed = input_editor
        case kind
        when :left  then ed.move_left(extending)
        when :right then ed.move_right(extending)
        else             input_move_visual(kind, extending)
        end
        nil
      end

      # `"editor-delete-backward"` and `"editor-delete-forward"`.
      # `#select_link_tokens!` first is where "Backspace deletes a bound
      # link whole" lives (ticket #42). It selects the token at every caret
      # that has one, so the delete after it is the ordinary one.
      private def editor_delete!(backward : Bool) : Nil
        return merge_delete!(backward) if @mode.merge_editor?
        return unless editor_has_keys?
        ed = input_editor
        select_link_tokens!(backward: backward) if @mode == Mode::EditBody
        backward ? ed.delete_backward : ed.delete_forward
        nil
      end

      # `"editor-select-next"`: Sublime's Ctrl+D, the word under the caret,
      # then a caret at each further occurrence, one per press. An
      # occurrence that would put an end of the selection inside a bound
      # link is skipped rather than snapped (ticket #63): the caret cannot
      # enter it, so it is not an occurrence.
      private def editor_select_next! : Nil
        return unless editor_has_keys?
        body = @mode == Mode::EditBody
        input_editor.select_next_occurrence do |from, to|
          !body || (atomic_link_at(from).nil? && atomic_link_at(to).nil?)
        end
        nil
      end

      # What a press at (mx, my) means while the caret is in the body: the
      # gesture `PressRoute.body_gesture` gives, with the hit tests that
      # went into it, which the arms then act on. One method so a real press
      # (`#update_edit_body`) and a scripted `click:` or `right-click:`
      # (`#scripted_click`, `#scripted_right_click`) ask the same thing
      # (plan 285, REVIEW 1698).
      private record EditBodyPress, gesture : PressRoute::Gesture,
        toolbar_button : RaylibWidgets::Button?, gutter_block : String?, remark_block : String?,
        remark_plus : Int32?, remark_line : String?, footer_target : FooterTarget?

      private def edit_body_press(mx : Int32, my : Int32, left_pressed : Bool, right_pressed : Bool) : EditBodyPress
        # The two hit tests the table consults, asked only for a press
        # that could possibly land on them. That guard is a cost guard
        # and not a routing decision restated: `#body_gesture` reads
        # neither unless `left_pressed`, so a `false` here and the real
        # answer there are the same answer. `#rich_toolbar_button_at`
        # additionally *places* the toolbar as a side effect, which is
        # not something to do sixty times a second for a frame with no
        # press in it.
        # Plan 2052 S3: the conflict notice's arrows answer on the toolbar's
        # terms, which swallow the whole press and dispatch by action name.
        toolbar_button = left_pressed ? (rich_toolbar_button_at(mx, my) || conflict_notice_button_at(mx, my)) : nil
        in_context_controls = left_pressed && in_context_controls?(mx, my)
        # #338's mark, asked on the same terms as `toolbar_button`
        # above: only for a press that could land on it, and reduced to
        # the yes/no the routing table consults. The block is empty for
        # every note with nothing queued, so this is one array lookup on
        # a press.
        gutter_block = left_pressed ? body_mark_at(mx, my) : nil
        # Plan 185 S2c: a remark mark owns the gutter's RIGHT half (frame
        # A3), so it is asked first; the conflict mark's target is the whole
        # gutter and keeps the left half.
        remark_block = left_pressed ? remark_mark_at(mx, my) : nil
        # ...and the faint "+" of an unremarked line, in the same half.
        remark_plus = left_pressed && remark_block.nil? ? remark_plus_at(mx, my) : nil
        # Plan 185 S2d: a card's `+ add remark`, or back into an editor
        # that a click outside left open, asked on the gutter's terms.
        remark_line = left_pressed ? remark_press_line(mx, my) : nil
        # The footer's target as drawn this frame, before the leave moves it
        # (plan 369 slice 2; every bound reads the footer's current state).
        footer_target = left_pressed ? footer_target_at(mx, my) : nil
        gesture = PressRoute.body_gesture(mx, my,
          left_pressed: left_pressed, right_pressed: right_pressed,
          panes: @panes,
          # `&& !#guidance_at?`: #525's section is inside the pane's
          # bounds and is NOT the body. Without this the table scores a
          # press on it as a caret move and the guidance arms in
          # `#handle_click` are never reached -- a dead click, measured
          # on a real display.
          in_body_pane: in_body_pane?(mx, my) && !guidance_at?(mx, my),
          on_toolbar: !toolbar_button.nil?,
          in_context_controls: in_context_controls,
          on_gutter: !gutter_block.nil? || !remark_block.nil? || !remark_plus.nil?,
          # #510: the strip can be up while the caret is in the body, and
          # it is in neither pane, so the table needs to be told about it
          # the same way it is told about the toolbar and the gutter.
          # Asked for both buttons rather than only a press, since the
          # right-button arm above consults it too.
          on_search_surface: (left_pressed || right_pressed) && on_search_surface?(mx, my),
          on_remark_add: !remark_line.nil?,
          # The bar and panel, and the buttons a recipe draws in its text: a
          # lint row's fix and an Example line's run (BARHIT-SIBLINGS).
          on_recipe_run: left_pressed && (on_recipe_run?(mx, my) || !recipe_fix_button_at(mx, my).nil? ||
                                          !recipe_example_button_at(mx, my).nil?),
          on_footer_target: !footer_target.nil?)
        EditBodyPress.new(gesture, toolbar_button, gutter_block, remark_block, remark_plus, remark_line,
          footer_target)
      end

      # A press on one of the footer's targets while a note is edited: which
      # one, and which of the bell's tabs (BELLTABS), are asked before the
      # leave moves them, and the target is acted on after it.
      private def leave_body_editor_for_footer!(target : FooterTarget?, px : Int32) : Nil
        tab = footer_bell_tab_at(px)
        leave_body_editor_then { target.try { |on| press_footer_target!(on, tab) } }
      end

      private def update_edit_body : Nil
        # Escape first, before anything reads the pointer: its own method
        # (plan 185's removal needed the branch room), still the first
        # thing asked, so the ordering above is unchanged.
        return if escape_editor?

        # The source view's author card, on a tinted line's gutter
        # (app_author_card.cr), ticked before any arm below returns, as
        # `#update_tree` ticks it in the reading view.
        tick_author_card # rule:sourcecardtick
        tick_bad_date
        tick_recipe_hover

        # Where this frame's mouse press goes, asked once (#235).
        #
        # The decision is `PressRoute.body_gesture`'s and its reasoning
        # lives there; what stays here is the raylib polling that module
        # deliberately cannot do, and the doing it deliberately does not.
        # The split is the whole point of the ticket: every arm below is
        # reachable from a spec now, and four bugs have lived in this
        # exact region -- #115, #210, #231, #217 -- each of them green in
        # the scripted scenarios throughout, because `BURL_UI_SCRIPT`
        # dispatches into `#handle_click`/`#handle_right_click` in every
        # mode and never enters this method's mouse block at all.
        #
        # Every arm except `Ignore` ends the frame's mouse handling,
        # which is why each of them returns. `Ignore` falls through to
        # the caret block further down.
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        left_pressed = Raylib::MouseButton::Left.pressed?
        right_pressed = Raylib::MouseButton::Right.pressed?
        press = edit_body_press(mx, my, left_pressed, right_pressed)
        toolbar_button = press.toolbar_button
        gutter_block = press.gutter_block
        remark_block = press.remark_block
        remark_plus = press.remark_plus
        remark_line = press.remark_line
        # Removing a remark (plan 185): a card's "remove" or "undo", by the
        # controls drawn last frame (`#answer_remark_act_press?`).
        return if left_pressed && answer_remark_act_press?(mx, my)
        case press.gesture
        in PressRoute::Gesture::ClickRemarkAdd
          # The caret stays where it was, for the gutter's reason: the
          # keyboard goes to the remark, and comes back to the same word.
          remark_line.try { |line| begin_remark!(line) }
          # Answered: its hold is not a drag (burl-ff's F1/F2 shape).
          consume_body_press!
          return
        in PressRoute::Gesture::ClickBodyGutter
          # Opens the three-way for that line and leaves the caret
          # exactly where it was. That is the point of it being its own
          # arm rather than a branch inside the caret block: answering a
          # conflict is not a place to be typing, and coming back from
          # the panel should come back to the word somebody was in the
          # middle of.
          # ...or, on a remark mark, opens or closes its card (plan 185 S2c),
          # on the same terms: the caret does not move.
          if remark = remark_block
            toggle_remark_card!(remark)
          elsif plus = remark_plus
            start_first_remark!(plus)
          else
            gutter_block.try { |block| open_line_conflict!(block) }
          end
          # Every branch answers the press without moving the caret, so the
          # frames the button stays down for are this press's, not a drag
          # (burl-ff F1). A conflict mark needs it too: when its rows were
          # resolved since the marks were last read, `#open_line_conflict!`
          # only re-reads them and the mode stays EditBody, and the hold
          # would move the caret to the start of the marked line (#383).
          consume_body_press!
          return
        in PressRoute::Gesture::Ignore
          # Nothing for this block: the press, if there is one, belongs
          # to the caret and is answered after the keyboard below.
        in PressRoute::Gesture::ToolbarButton
          # The rich-text toolbar. It sits inside the body pane's x range
          # but above its text, so `in_body_pane?` says yes to it --
          # which is why the table answers it before anything else the
          # mouse can mean in here, and without that the press would fall
          # through to the caret block and put the cursor somewhere the
          # user was not pointing. Dispatched through `@actions` by name,
          # the same way the settings panel and the File menu route their
          # entries.
          #
          # The latch is what makes this arm swallow the *press* rather
          # than only its first frame (#98). This block sees exactly one
          # frame of a real click -- `pressed?` is edge-triggered -- and
          # the several frames the button stays down for afterwards fall
          # past it to the caret block, where `#in_body_pane?` says yes
          # to the strip (it starts at `TEXT_TOP - 2` and that predicate
          # starts at `TEXT_TOP`) and the drag path moves the
          # selection's active end to wherever the pointer has got to.
          # Nothing on screen changes -- the band is still drawn and
          # still the right width -- so the only symptom is that
          # pressing B and then I styles two different runs, which is
          # also why no golden could have caught it. `press_route.cr`
          # carries the measurement and the reason the damage ranges
          # from one character to the whole selection.
          @body_toolbar_press = true
          if button = toolbar_button
            unless act = @actions[button.action]?
              raise "burl: toolbar button #{button.action.inspect} has no matching action"
            end
            act.call
          end
          return
        in PressRoute::Gesture::RightClickInBody
          # The spellcheck menu's trigger (#115), and it has to be polled
          # *here* rather than only in `#update_tree`.
          #
          # `#update_tree` is where every other right-click is read, and
          # it runs only in `Mode::Tree` -- so in the editor the right
          # button was never polled at all and `#handle_right_click`'s
          # body arm was unreachable by mouse. `BURL_UI_SCRIPT`'s
          # `right-click:x:y` step calls that method directly and was
          # perfectly happy, which is HANDOFF.md's standing warning about
          # scripted scenarios in its exact shape: they are only evidence
          # about the real path where they take it. Found with xdotool
          # against the running binary, which is the pass that finds
          # these -- and, since #235, the arm a spec asserts.
          handle_right_click(mx, my)
          return
        in PressRoute::Gesture::LeaveAndRightClick
          # The other half of #210: a right-click *outside* the body pane
          # while the editor has the caret. Until this, the right button
          # was polled nowhere but the arm above and `#update_tree`
          # (which only runs in `Mode::Tree`), so right-clicking a tree
          # row -- or the CONTEXT column, to arm/remove an attachment --
          # did nothing at all while a note was open for editing.
          #
          # Click-away first, same as the left button below and for the
          # same reason: routing through `Mode::Tree`'s own
          # `#handle_right_click` call site means this is one path, not a
          # second copy of "what does a right-click mean here".
          #
          # The two destructive lines here are why #217 was worth a
          # ticket: they run *before* any routing, so while the gate was
          # an x-band this fired on the footer too and a right-click on
          # the save-state text flushed the note to disk and threw the
          # user out of the editor, to reach a router that then declined
          # the click. What the gesture *did* was nothing; the damage was
          # entirely in getting there. `PressRoute` asks the pane
          # rectangles, and `press_route_spec.cr` puts a press on the
          # footer and reads the answer.
          leave_body_editor_then { handle_right_click(mx, my) }
          return
        in PressRoute::Gesture::ClickRecipeRun
          # A recipe's RUN bar or panel (BARHIT). Answered where it was aimed,
          # with the editor kept open: `#handle_click` reaches
          # `#recipe_run_clicked!` before any pane, as a scripted click does.
          # The actions flush a dirty body themselves (`#recipe_accept!`).
          # Consumed, so the held frames are not a drag in the text behind.
          handle_click(mx, my)
          consume_body_press!
          return
        in PressRoute::Gesture::ClickContextControls
          # The CONTEXT column's REFLOW controls (#158), its EXTENSION
          # control (#160) and #178's TODO section, which act on the
          # buffer *being edited*. Leaving `EditBody` first would take
          # their subject away and their geometry with it
          # (`#reflow_section_visible?` is mode-gated), so the press
          # would land on a section that no longer exists and do nothing
          # at all -- and it would do nothing only for a real mouse: a
          # scripted `click:x:y` calls `#handle_click` directly with the
          # mode still `EditBody` and would work perfectly, which is
          # HANDOFF.md's standing warning again. #178's section needs it
          # most: its subject is the caret's *line*, and its three raygui
          # dropdowns act on the draw -- which never happens for a frame
          # whose update changed the mode.
          #
          # #296's show/hide-completed button is the fourth, and it is
          # here for the mirror image of that argument rather than for
          # it. That button acts on the *reading* view, so leaving
          # `EditBody` does not take its subject away -- what leaving
          # does is move it, by up to five rows, because the TODO
          # section above it goes. A press routed after the mode change
          # would be hit-tested against a geometry it was never drawn
          # at, which is how a click on the blank space under the counts
          # ends up toggling a filter. Same fix, opposite reason: the
          # press is answered where it was aimed.
          #
          # The four predicates are pure geometry and not a second
          # dispatch: what happens to the click is still `#handle_click`
          # -> `#handle_context_click` -> `@actions[name]`, the identical
          # path a scripted step takes.
          handle_click(mx, my)
          # Answered here, so the frames the button stays down for are this
          # press's and not a drag: the mode stays EditBody, and a hold that
          # wandered into the body selected from the caret to the pointer,
          # which the next key replaced (BUG CTXDRAG, measured on a real
          # display). PRIORITY's dropdown is untouched by it: raygui reads
          # the mouse itself, opening on the press and picking on the
          # release.
          consume_body_press!
          return
        in PressRoute::Gesture::LeaveAndClick
          # Click-away: pressing anywhere outside the body pane gives the
          # caret back to the tree and saves *now*, rather than leaving
          # the note's text undurable until the 1.5s debounce happens to
          # fire (that stays as the while-you-type backstop, not as the
          # thing that makes leaving safe). The click is then routed
          # exactly as if it had arrived in `Tree` mode -- a click that
          # only dismissed the caret and swallowed itself would make
          # selecting another row take two clicks, which is precisely the
          # "hidden mode" feel this is removing. The CONTEXT column is in
          # for the same reason as the tree pane: a click there means
          # something (open an attachment, press `+ add file`).
          leave_body_editor_then { handle_click(mx, my) }
          return
        in PressRoute::Gesture::LeaveAndPressFooter
          leave_body_editor_for_footer!(press.footer_target, mx)
          return
        in PressRoute::Gesture::Leave
          # The same click-away, landing somewhere with nothing to route
          # to: the divider and its two gaps, which belong to `Splitter`,
          # and the footer. Leaving the editor on a left-click down there
          # is a decision the comment above argues; leaving it on a
          # *right*-click that then does nothing at all never was, which
          # is the asymmetry #217 fixed.
          leave_body_editor!
          return
        end

        # The pairs editor's field has the keyboard while it is open
        # (#285), so everything below -- every motion, deletion, chord
        # and typed character the body editor answers -- is answered by
        # `#update_todo_pairs_keys` instead. The one thing that falls
        # through is a press that reached here, which is a press the
        # table routed `Ignore`: it landed in the body pane, and a
        # click in the body is the user taking the keyboard back, so
        # the panel closes and the click goes on to place the caret
        # exactly as it would have with nothing open.
        if todo_pairs_panel_open?
          if left_pressed
            close_todo_pairs_panel!
          else
            update_todo_pairs_keys
            return
          end
        end

        text_before = body_text
        # Where each caret started the frame, for
        # `#snap_caret_out_of_link!` at the bottom -- one compare
        # covering every way a caret can move below, arrows and clicks
        # and undo alike.
        caret_before = @body_editor.cursors.map(&.cursor)
        update_editor_input(mx, my)

        # A bound link is one token to the caret (ticket #42): whatever
        # moved it above, it does not come to rest inside the hidden
        # half of a link. Here rather than beside each motion for the
        # reason the method's own comment gives.
        snap_caret_out_of_link!(caret_before)

        # A single before/after text compare per frame -- cheap at
        # single-note-body scale (the same "not worth optimising
        # further" call this codebase already makes elsewhere) -- is
        # simpler and just as correct as threading an `edited` call
        # through every one of the dozen call sites above, including
        # undo/redo, which change the text without going through any
        # single "this is an edit" chokepoint.
        # Through the memo as well, which makes the compare below cost a
        # join only on the frames an edit actually landed: an idle frame
        # hits, gets back the very `String` `text_before` is holding, and
        # `!=` answers on identity. A frame that typed misses once, and
        # that one join is the same one this line always did.
        text_after = body_text
        if text_after != text_before
          # The same before/after compare, used a second time: the
          # rich-text spans are offsets into this buffer, so every edit
          # that moved a character has to move them too, and this is the
          # one place in the app that knows an edit happened at all.
          # Hanging the span update off the identical comparison the
          # autosaver already needed is what keeps "the text changed"
          # and "the spans were re-mapped" from being two conditions
          # that can drift apart -- including for undo/redo, which
          # change the text without passing through any single "this is
          # an edit" call above.
          sync_rich_spans!(text_before, text_after, consume_pending: true)
          @body_autosaver.edited
        end

        # A queued style that nothing was typed into is discarded the
        # moment the caret goes somewhere else (#102, ADR-0020 section
        # 1). Here rather than inside the `if` above, because the frames
        # it is about are exactly the frames that changed no text: an
        # arrow key, a click, a search hit. A frame that typed has
        # already consumed the style and left nothing to discard.
        rich_discard_pending_if_caret_moved

        # Ticket #41's one hook, last so it sees the caret this frame
        # left behind: is it inside an unclosed `[[`? Everything that
        # follows from the answer -- opening, refreshing, closing the
        # dropdown -- is `app_link_picker.cr`'s, and deliberately reads
        # the caret rather than being told what was typed, so a click, an
        # arrow key and an undo reach it exactly like a keystroke does.
        # Plan 430 slice 2: the recipe completer first, so a slot it is
        # filling owns `[[` before the link picker looks (app_recipe_complete.cr).
        sync_recipe_complete!
        sync_link_picker!
      end

      # The editing keys and mouse gestures the body editor and the
      # guidance box SHARE (Paul, 2026-09-24: "the guidance editor needs
      # to absorb the selection gestures and ctrl-a,c,v kind of shortcuts
      # the editor has", ruled as full parity by sharing, not copying).
      #
      # One body of code, run against `#input_editor` -- the note in
      # `Mode::EditBody`, the guidance buffer in `Mode::EditGuidance`.
      # What differs between the two surfaces is only where a pixel lands
      # (`#input_position_cursor`) and what a visual row is
      # (`#input_move_visual`), and those answer by mode. What the box
      # must NOT do is gated on `body` in place, each with its reason, so
      # the exclusions are read where they happen rather than kept in a
      # second copy: `Alt+Left` history, the atomic-link and follow-link
      # behaviour (links are for the markdown-guidance ADR), and the
      # calendar hold. The gutter, toolbar, pairs panel and right-click
      # are routed before this in `#update_edit_body` and never reach it.
      private def update_editor_input(mx : Int32, my : Int32) : Nil
        body = @mode == Mode::EditBody
        ed = input_editor
        extending = @shift_down.call
        before = {ed.text, ed.cursors.map(&.cursor)} unless body
        # Through the memo, so an idle frame compares one String with
        # itself, as `#update_edit_body`'s own compare does.
        body_before = {@body_note_id, body_text} if body
        # Three parts in the order the frame always ran them -- the keys
        # that move and edit, then the pointer, then the chords and the
        # typed characters -- split only so each is a readable size.
        update_editor_motion(body)
        update_editor_pointer(mx, my, body, extending)
        update_editor_wheel(mx, my)
        update_editor_chords(body)
        # The box follows its caret only on a frame that MOVED the caret
        # or changed the text, the way the body follows on typing. It used
        # to follow on every frame, which snapped a wheel scroll straight
        # back to the caret: measured on a real display, two wheel notches
        # over the box while editing changed 0 pixels, before this change
        # and after sharing the core, while the same notches in Tree mode
        # scrolled it.
        if before && before != {ed.text, ed.cursors.map(&.cursor)}
          case @mode
          when Mode::EditRemark then follow_remark_caret!
          when Mode::ShaderEdit then follow_shader_caret!
          else                       follow_guidance_caret!
          end
        end
        follow_body_edit!(body_before)
      end

      # Any edit to the body hands the view back to the caret, after a
      # wheel scroll as much as before one. The scrollbar re-arms itself
      # only when the caret changes row, and a cut, an undo, a paste or a
      # Backspace inside one line leaves the row alone, so the edit
      # happened off screen (burl-ff on lane-pastefollow). Asked once,
      # here and per script step, instead of at each edit, so a new edit
      # follows without anyone remembering to.
      #
      # `before` is the note id and text from the start of the frame or
      # step. A different note is a navigation, not an edit, and it lays
      # its own view out.
      private def follow_body_edit!(before : {Int64?, String}?) : Nil
        return unless before && @mode == Mode::EditBody
        @body_scroll.follow! if before[0] == @body_note_id && before[1] != body_text
      end

      # The arrows, Home/End, Enter, Tab, Backspace and Delete: independent
      # `if`s, so several keys can act in one frame. The rows, and the
      # reason for each, are `Keys::DefaultRows.editor_motion`; every row is
      # an action (plan 1501 slice 2c1).
      private def update_editor_motion(body : Bool) : Nil
        dispatch_keys(Keys::Chain::EditorMotion) do |row|
          # Note history, not editing: `nav-back` is excluded from the
          # guidance box and the remark box. The row is taken anyway, so the
          # Left motion does not also run.
          fire!(row) if body || row.action != "nav-back"
          true
        end
      end

      # Click, drag, Shift-click, Ctrl-click, double-click, and the wheel.
      #
      # The button's state is a parameter, defaulting to Raylib's, so a
      # spec can drive a held frame with no window.
      private def update_editor_pointer(mx : Int32, my : Int32, body : Bool, extending : Bool,
                                        clicking : Bool = Raylib::MouseButton::Left.pressed?,
                                        held : Bool = Raylib::MouseButton::Left.down?) : Nil
        # Click (or click-and-drag) to position the cursor, and the
        # second half of #235's seam. A press sets the cursor;
        # continuing to hold and move extends the selection to the new
        # point the same way Shift-arrow does, since both are "move with
        # extending: true" as far as `TextEditor` is concerned -- a drag
        # has no selection logic of its own beyond that.
        # Every press starts a fresh gesture, so the word-select latch
        # below is answered by *this* press or not at all. Cleared out
        # here rather than inside the routing, and on a press anywhere:
        # a press that misses the pane is still a new gesture, and
        # leaving a stale `true` behind is precisely how a latch turns
        # into a mode. Cleared *before* the table is asked, which is the
        # order it documents.
        @body_word_selected = false if clicking
        # The toolbar latch (#98) is cleared on the same terms and on one
        # more: when the button comes back up. A press on the strip is
        # answered in the routing block above, which returns before this
        # line, so the frames that reach here holding it are exactly the
        # ones to swallow -- and the release frame is where the gesture
        # ends, whether or not another press ever follows it.
        @body_toolbar_press = false if clicking || !held
        # Plan 185 S2c: the same latch for every press the remark surfaces
        # answer -- a remark mark's toggle, a press anywhere in a card --
        # and on the same terms. Such a press is answered on its own frame
        # without moving the caret, but the mode stays EditBody, so the
        # frames that follow while the button is held arrive here as a
        # plain hold and `PressRoute.body_caret` answered DragExtend: a
        # selection from the caret to wherever the pointer was, which the
        # next key then replaced. burl-ff measured it deleting five lines
        # of a note with one click and one key (F1).
        @body_press_consumed = false if clicking || !held
        # Only in EditBody: this path is shared by every editor the input
        # router serves, and a remark editor's own box sits inside a card,
        # so asking in any mode would swallow the presses that place its
        # caret.
        consume_body_press! if clicking && @mode == Mode::EditBody && remark_card_at?(mx, my)
        # #476: a calendar press's latched hold lets go once it moves.
        @body_word_selected = false if body && calendar_hold_released?(mx, my, clicking, held)
        # A thumb held on either gutter bar is a third such press: the bar
        # takes it in the update pass, before this, and keeps it until
        # release. Without it, a drag that drifted left into the text
        # selected from the caret to the pointer while it scrolled
        # (burl-ff's G1 on lane-guidebar).
        case PressRoute.body_caret(left_pressed: clicking, left_down: held,
          shift: extending, accel: @accel_down.call,
          in_body_pane: input_pane_at?(mx, my),
          word_selected: @body_word_selected,
          toolbar_press: @body_toolbar_press || @body_press_consumed || body_scroll_dragging?)
        in PressRoute::Caret::Ignore
          # Either the mouse is doing nothing in here, or the button is
          # still down after a gesture that has already had its answer --
          # Ctrl+click's added caret, a word a double-click has just
          # selected, or a toolbar button somebody is still pressing
          # (#98). All three of those holds are swallowed on purpose; see
          # `PressRoute::Caret` for why letting them through undoes the
          # press in the same gesture.
        in PressRoute::Caret::AddCursor
          # Ctrl+click adds a caret instead of moving the one there --
          # the gesture every multi-cursor editor uses, and the one
          # `"add-cursor:x:y"` scripts through `#add_body_cursor`. The
          # scripted step cannot see the bug this arm's `Ignore` twin
          # fixes, because a script step is a single frame and that bug
          # needs the second one.
          input_add_cursor(mx, my)
        in PressRoute::Caret::ExtendToPointer
          # Shift+click (#232). Until it landed, Shift was consulted in
          # no click path at all: the plain arm asked `extending:
          # dragging`, so holding Shift and clicking landed a bare caret
          # and threw away whatever was selected. Every editor burl is
          # competing with treats that as "extend to here", and burl
          # already had the mechanism -- a mouse extend and a Shift+arrow
          # extend are one `move_to(extending: true)`.
          #
          # The anchor rule is `TextEditor#set_cursor`'s and is asserted
          # there rather than assumed here: an extend keeps the anchor a
          # selection already had, so Shift+click after a double-click
          # grows *from the word's start* rather than from the caret the
          # double-click parked at the word's end.
          input_position_cursor(mx, my, extending: true)
        in PressRoute::Caret::PlaceAndSelectWord
          # The plain press, and #231's arm. `#handle_click`'s body arm
          # calls `#select_word_on_double_click!` and was the only place
          # that ever did -- but it only runs while the caret is
          # somewhere else, because a real double-click's *first* press
          # already moved the mode to `EditBody`, and from there every
          # in-pane press is answered right here and never reaches that
          # router. So the second press could not possibly complete the
          # gesture, and a real double-click in the body selected nothing
          # while the identical gesture on a tree row opened a rename.
          # `BURL_UI_SCRIPT`'s `click:x:y` goes through `#handle_click`
          # in *every* mode, so #99's scenarios passed throughout.
          #
          # `App#double_click?`'s one token slot is shared with the tree
          # and the file browser, and the two call sites for the body do
          # not fight over it because they are never both the *same*
          # press. Tree -> double-click arms the token in `#handle_click`
          # (first press) and completes it here (second press);
          # already-in-`EditBody` -> double-click does both here. The
          # token is the word, not the pixel, so either pairing matches.
          input_position_cursor(mx, my, extending: false)
          @body_word_selected = input_select_word_on_double_click!
        in PressRoute::Caret::DragExtend
          # The drag path. A real click holds the button down for
          # several frames after the press, and every one of them lands
          # here with `extending: true` at the pointer's own position.
          # That is right for a sweep and wrong immediately after a
          # word-select, which is what the latch above keeps it off.
          #
          # Swallowed there rather than promoted to a word-wise drag (the
          # double-click-and-sweep that selects whole words at a time in
          # some editors). That is a real gesture and burl may want it,
          # but it is a feature with its own decisions -- which end
          # anchors, what happens when the sweep crosses back over the
          # origin word -- and not the fix for a double-click that
          # selects nothing. It stays unbuilt rather than half-built.
          input_position_cursor(mx, my, extending: true)
        end
      end

      # The wheel, after the pointer: its own method so a scripted press
      # can take the pointer's arms without reading raylib's wheel.
      private def update_editor_wheel(mx : Int32, my : Int32) : Nil
        # Mouse wheel scrolls the body pane directly -- independent of
        # where the cursor is, the same "wheel moves the view, arrows
        # move the cursor" split every text editor makes.
        #
        # Over the body *pane* (#217), and through the same predicate
        # `Mode::Tree` asks (#235): the two lines used to be two lines in
        # two files, which is exactly how this one got left behind when
        # #211 fixed the other.
        #
        # **#327 is the third thing that had to be added to both**, which
        # is why this comment now names the sibling rather than only its
        # history: the CONTEXT column scrolls in `Mode::EditBody` too --
        # that is where its TODO section lives and where it is longest --
        # so an arm added only to `#update_tree` would have shipped a
        # column that scrolls everywhere except while editing. The
        # scripted `context-wheel:` step (`app_script.cr`) reaches
        # `#handle_context_wheel` and therefore covers neither of these
        # two call sites: a step calls the handler directly and never
        # asks `Raylib.get_mouse_wheel_move`, so *which* of these two
        # lines exists is a question only a real wheel on a real display
        # can answer. It was asked that way.
        # The shader editor floats over the body and CONTEXT columns and
        # takes the wheel itself (`#update_shader_wheel`), so nothing
        # behind it scrolls (burl-support2's break pass, F2).
        return if @mode == Mode::ShaderEdit
        wheel = Raylib.get_mouse_wheel_move
        unless handle_guidance_wheel(mx, my, wheel) || handle_context_wheel(mx, my, wheel) ||
               handle_board_wheel(mx, my, wheel) || handle_recipe_accept_wheel(mx, my, wheel)
          if PressRoute.wheel_scrolls_body?(mx, my, wheel, @panes, !@body_note_id.nil?)
            @body_scroll.scroll(-(wheel * 3).to_i)
          end
        end
      end

      # Undo, redo, the clipboard, select-all, Ctrl+D, Ctrl+Enter and
      # Ctrl+S -- or, with no Ctrl held, the characters typed this frame.
      # The rows are `Keys::DefaultRows.editor_chords`, one `elsif`, and
      # every row is an action (plan 1501 slice 2c1).
      private def update_editor_chords(body : Bool) : Nil
        if key_input.mods.accel?
          dispatch_keys(Keys::Chain::EditorChords) do |row|
            case row.action
            when "note-find", "next-action", "prev-action", "recipe-complete-open", "recipe-name-card"
              # Only the body finds in its note (plan 410 slice 2, frame F2)
              # and has open items (plan 1501, NEXTACTION). In a guidance or
              # remark editor the row is not taken, so the chain goes on.
              next false unless body
              fire!(row)
            when "follow-link"
              # D7's follow-the-link (ticket #1), for the link the caret is
              # inside, which is why the tree has no such chord. Links are
              # left to the markdown-guidance ADR, so body only; elsewhere
              # the chord is taken and does nothing.
              fire!(row) if body
            when "save"
              # The one Ctrl chord from the tree that belongs here: Ctrl+O
              # and Ctrl+N abandon the note being typed into, and "save
              # now" is what someone mid-sentence means. `App#save_now!`
              # flushes the editor buffer first.
              #
              # The guidance box saves AND STAYS (Paul, 2026-09-24, G3). In
              # a remark it is taken and does nothing: nothing is written
              # until [add] (plan 185 S2d), and with the row not taken the
              # guidance would be saved instead.
              if body
                fire!(row)
              elsif @mode == Mode::EditGuidance
                save_guidance_in_place!
                traced!(row)
              end
            else
              # undo, redo, select-all, copy, cut, paste and Ctrl+D go
              # through the action table so a scenario can name them: a
              # script step cannot press a key (#99, #188, ticket #16).
              fire!(row)
            end
            true
          end
        else
          # raylib queues typed characters separately from key-press
          # events specifically so a caller can drain more than one per
          # frame; GetCharPressed returns 0 once the queue is empty.
          while (ch = Raylib.get_char_pressed) != 0
            typed_char!(ch.chr)
          end
        end
      end

      # The buffer `#update_editor_input` edits: the guidance box's while
      # it is being edited, a remark's while one has the keyboard (plan
      # 185 S2d), the note's otherwise.
      #
      # **The remark arms are named in all six of these, never left to
      # the `else`**, because the `else` is the body -- the one surface
      # S2d's invariant says a remark's keys and clicks must not reach.
      private def input_editor : RaylibWidgets::TextEditor
        case @mode
        when Mode::EditGuidance then @guidance_editor
        when Mode::EditRemark   then @remark_editor
        when Mode::ShaderEdit   then @shader_editor
        else                         @body_editor
        end
      end

      # Is the pointer over the text the current editor draws? The body
      # pane for a note, the box's own rows for guidance, the remark's
      # text rows (not its button row) -- a press outside is not a caret
      # gesture.
      private def input_pane_at?(mx : Int32, my : Int32) : Bool
        case @mode
        when Mode::EditGuidance then guidance_body_at?(mx, my)
        when Mode::EditRemark   then remark_at?(mx, my)
        when Mode::ShaderEdit   then shader_at?(mx, my)
        else                         in_body_pane?(mx, my)
        end
      end

      # Up, Down, Home or End by the row the person SEES, on each
      # surface. The body runs over its drawn grid when there is one and
      # falls back to the buffer's own wrap (#42, #9); the box and the
      # remark wrap by measured pixels and have their own walks.
      private def input_move_visual(kind : Symbol, extending : Bool) : Nil
        if @mode == Mode::EditGuidance
          guidance_move_visual(kind, extending)
          return
        end
        if @mode == Mode::EditRemark
          remark_move_visual(kind, extending)
          return
        end
        if @mode == Mode::ShaderEdit
          shader_move_visual(kind, extending)
          return
        end
        case kind
        when :up
          @body_editor.move_up(@body_wrap, extending) unless body_move_visual(extending, &.move_up(@body_wrap, extending))
        when :down
          @body_editor.move_down(@body_wrap, extending) unless body_move_visual(extending, &.move_down(@body_wrap, extending))
        when :home
          @body_editor.move_home(@body_wrap, extending) unless body_move_visual(extending, &.move_home(@body_wrap, extending))
        else
          @body_editor.move_end(@body_wrap, extending) unless body_move_visual(extending, &.move_end(@body_wrap, extending))
        end
      end

      private def input_position_cursor(mx : Int32, my : Int32, extending : Bool) : Nil
        case @mode
        when Mode::EditGuidance
          return unless pos = guidance_position_at(mx, my)
          @guidance_editor.move_to(pos, extending: extending)
        when Mode::EditRemark
          return unless pos = remark_position_at(mx, my)
          @remark_editor.move_to(pos, extending: extending)
        when Mode::ShaderEdit
          return unless pos = shader_position_at(mx, my)
          @shader_editor.move_to(pos, extending: extending)
        else
          position_body_cursor(mx, my, extending: extending)
        end
      end

      private def input_add_cursor(mx : Int32, my : Int32) : Nil
        case @mode
        when Mode::EditGuidance
          return unless pos = guidance_position_at(mx, my)
          @guidance_editor.add_cursor_at(pos)
        when Mode::EditRemark
          return unless pos = remark_position_at(mx, my)
          @remark_editor.add_cursor_at(pos)
        when Mode::ShaderEdit
          return unless pos = shader_position_at(mx, my)
          @shader_editor.add_cursor_at(pos)
        else
          add_body_cursor(mx, my)
        end
      end

      # The body's own method names its double-click token by the body,
      # so the box gets its own token rather than sharing one: a
      # double-click that started in one surface must not complete in
      # the other.
      private def input_select_word_on_double_click! : Bool
        surface = case @mode
                  when Mode::EditGuidance then "guidance"
                  when Mode::EditRemark   then "remark"
                  when Mode::ShaderEdit   then "shader"
                  else                         return select_word_on_double_click!
                  end
        ed = input_editor
        pos = ed.cursor
        return false unless range = ed.word_range_at(pos)
        return false unless double_click?("#{surface}-word:#{pos.row}:#{range[0]}")
        ed.select_word_at_primary
        true
      end

      # Puts the body editor's cursor under the pixel (`mx`, `my`), or
      # leaves it alone if that pixel is past the last wrapped line.
      #
      # Extracted from `#update_edit_body` because entering the editor by
      # clicking into it (`#handle_click`, from `Tree` mode) has to place
      # the cursor with the *same* arithmetic a click already inside the
      # editor uses -- two copies of this would be two chances for the
      # caret to disagree with the glyphs, which is exactly the bug this
      # session's predecessor spent its time on.
      #
      # The pixel -> character column step uses `#measure_text`
      # against the actual visual line's text (`visual_column_for_pixel`
      # below), not a flat px-per-char division -- the UI font
      # is proportional (an 'i' and a 'w' are not the same width), so a
      # flat divisor drifts out of alignment with the real glyphs by more
      # than a full character within a short line. Found by actually
      # clicking/typing and looking at the cursor, not by reading the
      # math: a screenshot after scripting `"type:hello world"` showed
      # the cursor rendered two characters into the *next* word, not at
      # the end of what was just typed.
      private def position_body_cursor(mx : Int32, my : Int32, extending : Bool) : Nil
        # A fresh press where the last one was lands where it did
        # (app_body_repeat_press.cr; plan 430 backlog (m)).
        repeat = extending ? nil : repeat_body_press(mx, my)
        return unless pos = repeat || body_position_at(mx, my)
        note_body_press(mx, my, pos) unless extending
        # Snapped here and not in `#body_position_at`, which is also the
        # hit test's route to `WikiLinks.on` (`#source_link_at`): a
        # position snapped to a link's *end* is one past its last
        # character, and half-open `#covers?` would then answer "no
        # link here" for a click that landed squarely on one.
        # `#body_position_at` says where the pixel is; this says where a
        # caret may sit.
        @body_editor.move_to(atomic_pos(pos, nil), extending: extending)
      end

      # The pixel -> logical position half of the above, split out so
      # `#add_body_cursor` (Ctrl+click) computes exactly the same
      # position an ordinary click does. Two copies of this arithmetic
      # is the shape of the cursor-misalignment bug this codebase
      # already had to find by hand once, and a second caret landing a
      # character off from where a first one would is the same bug
      # wearing a hat.
      private def body_position_at(mx : Int32, my : Int32) : RaylibWidgets::TextEditor::Pos?
        wrapped = body_wrapped_lines
        # `body_text_top`, not `TEXT_TOP`: a richtext note's body starts
        # one row lower, to leave the toolbar its strip
        # (`#rich_toolbar_reserved?`), and `app_draw.cr` draws from this
        # same method -- one origin for where a line is drawn and where
        # a click is resolved, the same rule the horizontal
        # `measure_text` half already follows.
        #
        # Through `BodyRows` (plan 185 S2b): the row under the pointer is
        # a *visual* row, and a card slot above it means it is not the
        # same number as the wrapped index. A click on a slot's row is
        # not a click on the buffer, so it resolves to nothing and the
        # caret stays where it was. `#wrapped_at` also answers nil above
        # the first row, which is where Crystal's negative indexing used
        # to need its own guard here.
        rows = body_rows(wrapped)
        wrapped_index = rows.wrapped_at(rows.visual_at(my, @body_scroll.offset, body_text_top)) || return nil
        return nil unless wl = wrapped[wrapped_index]?
        # `wl.text` is what was drawn on that row -- ids already gone
        # (ticket #42) -- so the pixel arithmetic below is unchanged and
        # measures exactly the glyphs the pointer was over.
        # `#body_text_x`, not `@body_pane_x`: since #338 a note with an
        # unresolved write conflict reserves a gutter to the left of its
        # text, and this is the click half of the one function that owns
        # where text starts. The draw half reads the same method; a
        # second answer here is a caret two characters out on every
        # marked note.
        visual_col = visual_column_for_pixel(wl, mx - body_text_x)
        # ...and the answer comes back in buffer columns, because that
        # is what every caller of this counts in. The conversion is the
        # boundary, and it is the only one.
        buffer_pos(body_layout.position_at(@body_wrap, wrapped_index, visual_col))
      end

      # Which columns of each logical line are hidden, memoised -- see
      # `@body_hidden_memo`'s declaration for the key, and ticket #62 for
      # why every format is now answered the same way.
      #
      # `app_rich_text.cr` reopens the same class and asks for it (a
      # Crystal `private def` is per-type, not per-file):
      # `#rich_hidden_cuts` lifts these very runs to whole-body offsets,
      # and deriving them a second time from the same lines would be two
      # scanners that have to keep agreeing about what is hidden.
      private def body_hidden_runs : Array(Array(BodyDisplay::Run))
        @body_hidden_memo.get(@body_editor, nil) do |lines|
          lines.map { |line| BodyDisplay.runs(line) }
        end
      end

      # The drawn buffer, or nil when it is the same as the real one.
      # See `@body_display_memo` for why this is an editor rather than
      # an array of strings.
      private def display_editor : RaylibWidgets::TextEditor?
        @body_display_memo.get(@body_editor, nil) do |lines|
          runs = body_hidden_runs
          if runs.all?(&.empty?)
            nil
          else
            RaylibWidgets::TextEditor.new(
              lines.map_with_index { |line, row| BodyDisplay.visible(line, runs[row]) }.join('\n'))
          end
        end
      end

      # Whichever editor the pane is laid out from. Every wrap, row
      # index and visual column in this file comes from here, and every
      # one of them is a *display* coordinate.
      #
      # Line numbers are shared, not converted: a hidden run never
      # spans a newline (`WikiLinks` refuses to let a link do so), so
      # the display buffer has exactly the lines the real one does, in
      # order. Only columns differ, which is why `#display_pos` and
      # `#buffer_pos` touch nothing but `col`.
      private def body_layout : RaylibWidgets::TextEditor
        display_editor || @body_editor
      end

      # The body's visual rows, at the width `#recompute_layout!`
      # decided.
      #
      # Not memoised here, and that is not an oversight: since ticket
      # #209 `TextEditor#wrapped_lines` keeps the last wrap and
      # validates it against its own line objects, so every caller of
      # this -- the draw pass, the click hit-test, the spell menu, the
      # link picker -- shares one computation per changed buffer rather
      # than one per call. A memo here would be a second cache in front
      # of that one, keyed on strictly less.
      private def body_wrapped_lines : Array(RaylibWidgets::TextEditor::WrappedLine)
        body_layout.wrapped_lines(@body_wrap)
      end

      # Rows the source editor draws that are not in the buffer (plan
      # 185 S2b): `@body_card_slots`, declared and written only in
      # app_annotations.cr, whose remark cards are their tenant (one
      # writer, `burl-seams`' "app state is written in one file").

      # Every visual row of the source editor, slots included, over
      # `wrapped`. The draw pass, the click, the spell menu, the link
      # picker and the scrollbar all ask this, so a slot moves all of
      # them together or none of them (see `BodyRows`).
      private def body_rows(wrapped : Array(RaylibWidgets::TextEditor::WrappedLine) = body_wrapped_lines) : BodyRows
        BodyRows.new(wrapped, @body_card_slots + recipe_lint_slots + conflict_card_slots, ROW_HEIGHT)
      end

      # The scrollbar counts visual rows, slots included, and follows the
      # primary caret's VISUAL row: `caret_wrapped` is a wrapped index,
      # and following it unconverted would scroll the caret under a card
      # above it.
      #
      # Follows the caret, and stops following the moment the wheel is
      # turned -- the "wheel moves the view, arrows move the cursor"
      # split this file's own wheel handler claims, which was not
      # actually true before ticket #75: this ran in the draw pass and
      # pinned the offset back onto the caret's line on the same frame
      # the wheel moved it. Worst in `Tree` mode, where the caret is
      # always line 0 and so a plain body could not be scrolled past its
      # first screen at all (`#draw_structured` has the comment that
      # noticed it).
      private def scroll_body_to_caret!(rows : BodyRows, caret_wrapped : Int32) : Nil
        @body_scroll.update(rows.size, body_visible_rows)
        # Plan 285 N1: a re-layout keeps the caret's row, before the follow
        # below can move the view (app_caret_relayout.cr).
        keep_caret_across_relayout!
        @body_scroll.follow(rows.visual_of(caret_wrapped))
        record_caret_for_relayout!
      end

      private def display_pos(pos : RaylibWidgets::TextEditor::Pos) : RaylibWidgets::TextEditor::Pos
        runs = body_hidden_runs[pos.row]? || BodyDisplay::NONE
        return pos if runs.empty?
        RaylibWidgets::TextEditor::Pos.new(pos.row, BodyDisplay.visible_col(runs, pos.col))
      end

      private def buffer_pos(pos : RaylibWidgets::TextEditor::Pos) : RaylibWidgets::TextEditor::Pos
        runs = body_hidden_runs[pos.row]? || BodyDisplay::NONE
        return pos if runs.empty?
        RaylibWidgets::TextEditor::Pos.new(pos.row, BodyDisplay.buffer_col(runs, pos.col))
      end

      # Up, Down, Home and End, over the grid that is on screen.
      #
      # These four are the only motions `TextEditor` resolves against a
      # *wrap*, and a wrap of the buffer is not the wrap being drawn
      # once an id is hidden -- so run them on the display editor and
      # write the result back through `#buffer_pos`. Everything else
      # (left, right, click, typing) is column arithmetic that needs no
      # wrap at all and goes straight to the real buffer as before.
      #
      # The shadow editor is driven one real cursor at a time and the
      # answer written straight back, so N carets are N trips through
      # the same one-cursor motion rather than anything the shadow has
      # to model. (`#buffer_pos` and `#display_pos` round-trip exactly
      # for every position a caret can hold --
      # `ui/spec/body_display_spec.cr` pins that, and the atomic rule
      # above is what keeps a caret out of the one column where they
      # would not.)
      #
      # `TextEditor`'s sticky desired column rides on the **real**
      # cursors, handed down into the shadow before the motion and
      # collected back after it. It used to live in the shadow itself,
      # kept by leaving its cursor where it landed -- which worked for
      # exactly one caret and could not have worked for two, since one
      # shadow cursor cannot hold two sticky columns. This also survives
      # the shadow being rebuilt, which the memo does on every edit.
      #
      # Returns false only when there is nothing hidden, so the caller
      # uses the plain path unchanged. It used to answer false for
      # several cursors as well -- `TextEditor#move_to` collapsed them
      # all onto one, and losing every extra caret to an arrow key would
      # have been a worse bug than the one this fixes -- and ticket #63's
      # `#move_each` is what removed the need to choose.
      private def body_move_visual(extending : Bool, & : RaylibWidgets::TextEditor -> Nil) : Bool
        d = display_editor
        return false unless d
        @body_editor.move_each do |state|
          from = display_pos(state.cursor)
          d.move_each { |_| RaylibWidgets::TextEditor::CursorState.new(from, nil, state.desired_col) }
          yield d
          landed = d.cursors[0]
          RaylibWidgets::TextEditor::CursorState.new(
            buffer_pos(landed.cursor),
            extending ? (state.anchor || state.cursor) : nil,
            landed.desired_col)
        end
        true
      end

      # Shared empty, so a segment drawn entirely in the regular face --
      # almost every segment of almost every note -- allocates nothing
      # per frame and takes `#prefix_width`'s single-measurement path.
      private NO_FACE_RANGES = [] of {Int32, Int32, Fonts::Face}

      # Which of a segment's columns are drawn in a face that is not
      # `Regular`, as segment-local `[from, to)` ranges carrying the
      # face (tickets #155, #96).
      #
      # **`{from, to, face}` rather than the `{from, to}` of bold
      # columns this was until #96**, and the widening is a correctness
      # fix rather than generalisation for its own sake. *"Which columns
      # are bold"* is a true question with two faces and the wrong one
      # with four: an `*emphasis*` run measured against the regular
      # atlas puts the caret, the selection band and the run's own
      # origin somewhere the glyphs are not, which is exactly the class
      # of bug #155 exists to have fixed. DejaVu's oblique is a drawn
      # face rather than a shear of the regular one, so its advances are
      # its own and cannot be assumed equal.
      #
      # Ascending and non-overlapping, inherited from `#token_runs`'
      # own contract rather than re-established here -- which is what
      # lets `#prefix_width` walk them in one pass.
      private def face_ranges(runs : Array({Int32, Int32, Symbol})) : Array({Int32, Int32, Fonts::Face})
        faces = NO_FACE_RANGES
        runs.each do |(from, to, kind)|
          face = token_face(kind)
          next if face.regular?
          faces = [] of {Int32, Int32, Fonts::Face} if faces.same?(NO_FACE_RANGES)
          faces << {from, to, face}
        end
        faces
      end

      # The one place a markdown token kind becomes a face, so the
      # glyphs drawn and the columns measured are the same question
      # asked twice rather than two answers kept in step by hand.
      # `#face_ranges` and the draw loop both read it.
      private def token_face(kind : Symbol?) : Fonts::Face
        return Fonts::Face::Regular if kind.nil?
        Fonts::Face.for(TOKEN_BOLD.includes?(kind), TOKEN_OBLIQUE.includes?(kind))
      end

      # The same answer for a caller that has a segment and no runs --
      # the click and right-click paths, which are not in the draw loop
      # and so have nothing precomputed to hand. Recomputed rather than
      # cached: `#body_line_tokens` is already memoised on the buffer,
      # so this is a clip of tokens that are lying there, and a click is
      # not sixty times a second.
      #
      # **A richtext body no longer returns empty here (ticket #95).**
      # It used to, on grounds that were true when written: a richtext
      # body asked for the bold atlas exactly never, because the B
      # button recoloured rather than emboldening. Now that it does
      # embolden, returning empty would place every click in a styled
      # richtext note by regular-atlas widths while the glyphs were
      # drawn in another face -- the hit test and the paint disagreeing,
      # which is the one thing `#prefix_width` exists to prevent.
      private def segment_face_ranges(wl : RaylibWidgets::TextEditor::WrappedLine) : Array({Int32, Int32, Fonts::Face})
        return rich_segment_face_ranges(wl) if @body_format == "richtext"
        tokens = body_line_tokens(body_layout)[wl.logical_row]? || NO_TOKENS
        face_ranges(token_runs(wl, tokens))
      end

      # How many pixels of `text`'s first `col` characters are drawn,
      # with `bold`'s ranges measured against the bold atlas (#155).
      #
      # **The one place the pane converts a column to an x**, and that
      # is the whole design rather than tidiness: the caret, the
      # selection band, each coloured run's origin, the misspelling
      # squiggles and the click hit-test all come through here, so they
      # agree about where a column is *by construction*. Two of them
      # measuring differently is the exact bug this file's comments
      # record being found by typing into the editor and looking at the
      # result.
      #
      # With no bold ranges this is the identical single `#measure_text`
      # call every one of those sites used to make, so a note with no
      # heading and no `**strong**` in it is not merely close to what it
      # was -- it is the same integer, and its golden does not move.
      #
      # With them it is a sum of slices, which is a real trade and worth
      # naming: `RaylibCompose::MeasureCache` rounds each answer to an integer,
      # so k slices can carry up to k halves of a pixel that one
      # measurement of the whole prefix would not. It is bounded by the
      # number of bold runs on one wrapped row (one, for a heading --
      # the whole row is a single slice and the sum is exact), it is the
      # *same* rounding for every caller since they all come through
      # here, and the alternative is glyphs and caret disagreeing by the
      # several pixels a bold face is genuinely wider.
      private def prefix_width(text : String, faces : Array({Int32, Int32, Fonts::Face}), col : Int32) : Int32
        size = @settings.font_size
        return measure_text(text[0, col], size) if faces.empty?
        px = 0
        at = 0
        faces.each do |(from, to, face)|
          break if at >= col
          stop = {from, col}.min
          px += measure_text(text[at...stop], size) if stop > at
          at = stop
          stop = {to, col}.min
          px += measure_text(text[at...stop], size, face) if stop > at
          at = stop
        end
        px += measure_text(text[at...col], size) if col > at
        px
      end

      # The character column in `wl.text` whose glyph boundary is
      # closest to `target_px` pixels from the line's start, measured
      # with `#prefix_width` against the real font/size/face rather than
      # a flat per-character divisor -- see the comment where this is
      # called for why that matters. A linear scan, not a binary search:
      # body lines are editor-buffer lines, not megabyte strings (the
      # same single-user-desktop scale `TreeView`/`Scrollbar` already
      # assume elsewhere), so this is microseconds, not a hot path worth
      # more machinery.
      #
      # Takes the whole `WrappedLine` rather than its text since #155:
      # which columns are bold is a property of the segment, and the
      # pixel this is resolving was produced by a draw that knew it.
      private def visual_column_for_pixel(wl : RaylibWidgets::TextEditor::WrappedLine,
                                          target_px : Int32) : Int32
        return 0 if target_px <= 0
        text = wl.text
        faces = segment_face_ranges(wl)
        0.upto(text.size) do |i|
          return i if prefix_width(text, faces, i) >= target_px
        end
        text.size
      end

      # --- drawing ----------------------------------------------------

      # The primary editor caret's painted row y this frame, nil when none
      # was painted: read by the CARETBOUNCE trace (`app_caret_trace.cr`).
      @drawn_body_caret_y : Int32? = nil

      private def draw_body_pane : Nil
        # The path row first: everything this pane draws starts below it
        # (`#path_row_h`, in `#guidance_section_top`).
        draw_path_row
        draw_conflict_notice
        draw_history_band
        # CARETBOUNCE C3: a reload's reading-view keep, applied before this
        # frame lays out and draws the body (`app_caret_anchor.cr`).
        apply_deferred_caret_screen_row!
        @drawn_body_caret_y = nil # CARETBOUNCE trace (app_caret_trace.cr)
        # #525's guidance section, above everything this pane draws and
        # before either dispatch below -- a virtual note shows it too,
        # because a smart view is a `notes` row (#500) and can carry
        # guidance, and a model reading one should meet the same
        # prohibition a person does.
        #
        # First, so that an early `return` further down cannot skip it:
        # its height is already inside `#body_text_top`, so a frame that
        # reserved the space and then did not draw the section would be
        # a gap with nothing in it.
        draw_guidance_section
        @body_lines = 0
        # #338's marks, cleared on the same terms as the drawn-link list
        # below and for the identical reason: the hit test answers off
        # what was drawn, so a frame that draws none must leave none
        # behind for a click to find.
        @drawn_body_marks.clear
        reset_drawn_remarks!
        # #309's manifest field, cleared on the same terms as the count
        # beside it: only `#draw_structured` fills it, so a frame in the
        # editor or on the plain path reports no structural rendering
        # rather than the last one that happened to be drawn.
        @body_drawn = ""
        forget_rows_past_pane!
        # Cleared here rather than in `#draw`, beside the other
        # drawn-record lists: this pane is the only thing that fills it,
        # and an early `return` below (no note selected) has to leave
        # the previous frame's links behind no more than a drawn frame
        # does.
        @drawn_body_links.clear
        @drawn_body_verbs.clear
        @drawn_bad_dates.clear
        forget_drawn_names!
        forget_citation_markers!
        @drawn_body_images.clear
        begin_svg_wants!
        @drawn_body_chips.clear
        @drawn_body_selection.clear
        forget_seen_rows_drawn!
        forget_read_caret_frame!
        # Drawn whenever a note is selected, in `Tree` mode as much as in
        # `EditBody` -- the body is a view of the selection, and gating it
        # on the edit mode is what made it a pane nobody could find. The
        # only thing the mode still decides down here is the caret.
        #
        # `app_manifest.cr`'s "body" region is gated on this same
        # `@body_note_id`, and the two have to move together: the render
        # harness fails any frame with ink outside a declared region, so
        # drawing here without declaring there breaks every scenario at
        # once.
        #
        # ...and the third state (#495): a held reference draws instead of
        # the buffer, whatever the selection is, and `app_manifest.cr`
        # declares `body.results` on the same predicate.
        if ref = @shown
          draw_virtual_note(ref)
          return
        end
        # ...and the fourth (plan 369 slice 3): the Updates view, which
        # hides any reference as it opens, so the two never meet here.
        # ...and the fifth (REVIEW 3101): the To accept page.
        if to_accept_page_shown?
          draw_to_accept_page
          return
        end
        if updates_shown?
          draw_updates_view
          return
        end
        return unless @body_note_id

        # Item 3b: *viewing* a "markdown" or "todotxt" note draws a
        # modest structural rendering of it instead of its raw source.
        # Editing one never does -- `Mode::EditBody` falls straight
        # through to the wrapped-source path below, unchanged, and so do
        # "plain" and "richtext" in either mode. That split is the whole
        # design: there is exactly one editable representation of a note
        # (its source, through `TextEditor`), and this is a read-only
        # view drawn *from* that same buffer, never a second thing the
        # user can put a caret into. See the reversal note dated
        # 2026-08-10 in docs/design/0001-ui-overview.md for why a
        # deliberately narrow version of this is worth doing at all.
        #
        # `!= Mode::EditBody`, not `== Mode::Tree`: the body pane keeps
        # showing behind every later-landing overlay too (the right-click
        # menu, Settings, the File menu, the "Open database" browser) --
        # none of those put a caret in the body, so "not actively
        # editing" is the real condition, and `== Mode::Tree` alone missed
        # every mode added after this was written. Caught by
        # `context-menu-open`'s own golden: right-clicking a todo.txt
        # note's row selected it, and the body pane fell back to raw
        # source underneath the menu instead of showing the checkboxes.
        #
        # An empty structural result (an empty body, or one that parses
        # to nothing drawable) falls through rather than drawing zero
        # lines: the render harness asserts every declared body region
        # reports at least one wrapped line, and the plain path already
        # renders an empty body correctly.
        # `@body_format`, not `@tree.selected_row.try(&.item.format)`:
        # both name the same note for the whole of every drawn frame,
        # but only one of them is *by construction* the format of the
        # note `@body_editor` is holding (see `App#sync_body_to_selection!`,
        # where the two genuinely differ for the length of a flush).
        # Deriving it from the selection was one more place that had to
        # be kept agreeing with the buffer, which is precisely the shape
        # of bug this pane already produced once.
        if structured = structured_body_lines
          read_name_frame!
          # Plan 285 N1: a re-layout keeps the reading caret's row, before
          # anything below places a row (app_caret_relayout.cr).
          keep_read_caret_across_relayout!
          # No recipe reason slots under a structured view; a todo.txt
          # note's reading view lays its reasons out in its lines instead
          # (app_todo_lint.cr).
          clear_recipe_lint_slots!
          note_drawn_todo_marks!
          # A code block's band, before every layer below so none of them
          # is hidden under it (`StyledSpan#under`).
          # The scroll's clamp first (SCROLLLAG): `#draw_structured` updates
          # it too, but it runs after the layers below, so a note that shrank
          # under a scrolled view drew them at the old offset for a frame.
          @body_scroll.update(structured.size, body_visible_rows)
          draw_structured_under(structured)
          # Plan 409 slice 4 (F4b): the changes view's row tints are the
          # rows' background, under Ctrl+F's bands and the selection -- a
          # solid band drawn over them hid a match on a changed line.
          draw_seen_view_rows(structured)
          # SLICE NAVREMARKS: the remarked lines' bands and the gutter's
          # triangles, under the text (app_reading_remarks.cr).
          draw_reading_remarks_under(structured)
          # Plan 2052 S2b: conflict marks and the unfolded card's choices.
          draw_reading_conflicts
          # Plan 369 (frame Q6): the question a search result opened at.
          draw_asked_tint(structured)
          # Ctrl+F's matches under everything else (plan 410 slice 2, F1).
          draw_note_find_reading(structured)
          # #476: the reading selection under the text, its caret over it.
          draw_read_selection(structured)
          draw_structured(structured, under_painted: true)
          # Plan 1857 S1b: the note's stamps, over the text (app_stamps.cr).
          draw_page_stamps(structured.size)
          # ...and over it, each open card's controls and editor.
          draw_reading_remarks_over(structured)
          draw_reading_conflict_choices
          draw_read_caret(structured)
          # Plan 285 D1: the position Escape kept, dimmed, while no live
          # caret is drawn.
          draw_read_kept(structured)
          # #325's drop target, after the grid and over it. Here rather
          # than inside `#matrix_layout` because it is a rectangle that
          # changes no geometry, and putting the drag's state into that
          # method would put it into the structural memo's key -- which
          # would relay the whole note on every frame of a gesture.
          draw_matrix_drag
          # Plan 1009's row drag, for the same reason (app_table_drag.cr).
          draw_table_row_drag
          # ...and its column drag (app_table_column_drag.cr).
          draw_table_column_drag
          # ...and the cells a sum left out, while its line is pointed at
          # (app_table_totals.cr).
          draw_table_total_left_out
          # ...and a board's card and column drags (app_board_drag.cr).
          draw_board_drag
          return
        end

        # The *drawn* buffer's wrap (ticket #42): with an id hidden, the
        # line on screen is shorter than the line in the editor, and
        # wrapping the latter would break a paragraph up to 34 columns
        # early. `#body_layout` is the same editor `#body_position_at`
        # hit-tests against, so what is drawn and what is clicked cannot
        # be two answers -- the rule this pane already keeps for the two
        # renderers, applied to the two buffers.
        layout = body_layout
        wrapped = layout.wrapped_lines(@body_wrap)
        @body_lines = wrapped.size
        # One visual row per caret. The *primary* (index 0) is what the
        # viewport follows: with several carets there is no single
        # "the" cursor to keep on screen, and scrolling to whichever
        # one happens to be last in the list would yank the view around
        # every time Ctrl+D found a match further down.
        caret_rows = @body_editor.cursors.map { |c| layout.visual_index_of(display_pos(c.cursor), wrapped) || 0 }
        # Every caret's selection, in the coordinate system the rows
        # below are measured in (ticket #82).
        #
        # `#selection_ranges`, not `#selection_range`: since ticket #63
        # each caret carries its own anchor, so a Ctrl+D that found four
        # occurrences has four selections and drawing only the primary's
        # would show one of the four things about to be replaced. It is
        # the plural accessor `TextEditor` has always had for exactly
        # this reader ("what a renderer highlighting selections needs",
        # where `#selection_range` answers "what would Copy copy").
        #
        # Mapped through `#display_pos` once here rather than per row:
        # it is a per-line scan of the hidden runs, and a body with a
        # selection redraws sixty times a second like every other one.
        # Only in `EditBody` -- the structural views draw no caret, and a
        # band with no caret in it is a highlight nothing explains.
        selections = if editing_body?
                       @body_editor.selection_ranges.map { |(a, b)| {display_pos(a), display_pos(b)} }
                     else
                       [] of {RaylibWidgets::TextEditor::Pos, RaylibWidgets::TextEditor::Pos}
                     end
        # One space's worth of band for a selected newline. A measured
        # glyph rather than a constant, so it tracks the font size the
        # same way every other horizontal number in this pane does.
        eol_width = selections.empty? ? 0 : measure_text(" ", @settings.font_size)
        # Ctrl+F's matches in the source view (plan 410 slice 2, F2), in
        # display columns like the selection, painted under it.
        find_ranges = note_find_display_ranges
        # A richtext note's colours come from its spans, not from
        # markdown tokens, so the whole tokenizer pass is skipped rather
        # than run and discarded -- and, more to the point, a stray `*`
        # in a richtext body is a literal asterisk, not emphasis.
        rich = @body_format == "richtext"
        # Tokenised from `layout`, so the columns tokens carry are the
        # columns the segments below are sliced in (ticket #42). The
        # scanner sees a link with its id already gone, which changes
        # nothing about where the link starts or ends on screen -- and
        # where it starts and ends *in the buffer* is asked of the real
        # line further down, because that is the half carrying the id
        # that decides where the link goes.
        line_tokens = rich ? [] of Array(RaylibWidgets::SyntaxHighlighter::Token) : body_line_tokens(layout)
        # Spellcheck (ADR-0022), from the same `layout` the tokens come
        # from so the columns agree, and computed only in the mode that
        # draws it -- viewing a note runs no dictionary at all, which is
        # the same "skipped rather than run and discarded" trade the
        # `rich` line above makes for the tokeniser.
        # Not in a recipe note (plan 430 slice 2): its words are verbs and
        # names, which the recipe linter judges and marks itself.
        misspellings = editing_body? && @body_format != Burl::Recipe::FORMAT ? body_misspellings(layout, rich) : NO_MISSPELLINGS
        bad_dates = edited_bad_dates(layout)
        # The body pane drew every wrapped line unconditionally before
        # this session -- harmless with the demo seed's short bodies, a
        # real bug the moment a body actually grew past the window. Now
        # virtualised the same way the tree pane always was.
        # The open remark cards first (plan 185 S2c): they decide the slots
        # `BodyRows` steps over, and the click reads the same layout.
        # A recipe's lint marks (app_recipe_lint.cr), whose reason rows
        # are slots after the cards'.
        refresh_recipe_lint!
        refresh_remark_cards!
        refresh_conflict_card!
        rows = body_rows(wrapped)
        scroll_body_to_caret!(rows, caret_rows[0])
        # Plan 409 slice 4 (F2g (c)): the lines changed since you looked,
        # asked once per frame rather than once per row.
        seen_tinted = seen_tinted_ids
        verb_runs = frame_verb_runs
        read_name_frame!
        wrapped.each_with_index do |wl, i|
          # `i` stays a wrapped index for everything below that asks the
          # buffer (`wrapped[i + 1]`, `caret_rows`); only where it is
          # drawn is a visual row, which a card slot above it moves.
          v = rows.visual_of(i)
          next if v < @body_scroll.offset || v >= @body_scroll.offset + body_visible_rows
          y = rows.y_of(v, @body_scroll.offset, body_text_top)
          # Plan 185 S2a: the hovered line's band, first, because
          # everything else on the row -- marks, selection, text -- is
          # drawn on top of it.
          draw_body_line_tint(wl, y)
          # A recipe run's mark for this line, its band under the text.
          draw_recipe_run_segment(wl, y)
          # ...and an open merge's band (TAKEBOTH, app_take_both.cr).
          draw_line_merge_segment(wl.logical_row, y)
          # ...and the changed-since-you-looked tint, in the gutter only,
          # before the marks it sits behind (app_seen.cr).
          draw_seen_tint(wl, y, seen_tinted)
          # #338: the conflict mark for this line, in the gutter
          # `#body_text_x` reserved. Before the text rather than after
          # it, so a marked line's ink is drawn in reading order; it
          # cannot overlap the text either way, the gutter being a
          # column nothing else may draw in.
          draw_body_mark(@body_editor.line_id(wl.logical_row),
            wl.start_col.zero?, y)
          # ...and its neighbour in the right half: the remark mark, the
          # faint "+" or the hover's count (app_annotations.cr).
          draw_body_remark(wl, y)
          # One `draw_text` per coloured run rather than one per line --
          # markdown tokens for most notes, rich-text spans for a
          # richtext one. Both branches produce the same
          # `{from, to, colour}` shape so the placement arithmetic below
          # is written once: whatever decided the colour, a run is
          # positioned by measuring the segment's own prefix, the
          # identical call the caret below uses, so a coloured run and
          # the caret can never disagree about where a column is.
          #
          # The kind rides along as a fourth element rather than being
          # thrown away with the colour lookup (ticket #17): a `:link`
          # run is the one the pane has to *record* as well as draw,
          # and recovering "was that blue a wikilink" from a
          # `Raylib::Color` afterwards would be guessing -- rich-text
          # spans can be any colour a swatch produces, this one
          # included. Rich runs carry no kind, which is the truth: a
          # richtext body's colours come from `rich_spans`, and D7
          # colours no links in it.
          #
          # Computed *before* the caret and the selection band since
          # ticket #155, where it used to sit between them and the
          # glyphs. It is what says which columns are bold, and the
          # caret standing after a `**strong**` run has to be placed
          # past a bold run's width rather than a regular one's -- so
          # the row's runs are now the first thing the row knows, and
          # `#prefix_width` is the single conversion all four of the
          # things below make.
          # A step's verb words are cut out of these runs as `:verb` (plan
          # 430, VERBLINKS item 1, app_verb_links.cr). Regular face, so the
          # faces measured below are unchanged by the cut.
          # Its names are cut out after them (slice NAMES, app_recipe_names.cr).
          kind_runs = rich ? nil : overlay_name_runs(overlay_verb_runs(token_runs(wl, line_tokens[wl.logical_row]), wl, verb_runs), wl)
          faces = kind_runs ? face_ranges(kind_runs) : rich_segment_face_ranges(wl)
          runs = if kind_runs
                   kind_runs.map do |(from, to, kind)|
                     {from, to, Palette.token_colors[kind]? || Palette.token_colors[:plain], kind.as(Symbol?), token_face(kind)}
                   end
                 else
                   # Rich runs used to carry no kind at all, on the
                   # grounds that "a richtext body's colours come from
                   # `rich_spans`, and D7 colours no links in it". The
                   # first half is still true and is why the colour is
                   # left alone below; the second was the bug (ticket
                   # #77) -- a wikilink in a richtext note is in LINKS
                   # OUT and follows with Ctrl+Enter, and this view was
                   # the one place it was neither drawn nor recorded.
                   rich_segment_link_runs(wl)
                 end
          # The selection, under the caret and under the text (ticket
          # #82). First in the row, so it is a background and not a
          # coat of paint over the glyphs it is supposed to be behind --
          # the same order `#draw_rows` fills a tree row's band in, and
          # `Chrome.selection` for the same reason: this app already spells
          # "selected" in exactly one colour, on four other surfaces,
          # and the body pane was the one that spelt it in nothing.
          #
          # Every caret's band, and one rectangle per *visual* row: a
          # selection that crosses a soft wrap is drawn as the several
          # rectangles it actually is, because the row loop is already
          # the only place that knows where those rows are.
          #
          # Which columns is `RaylibWidgets::BodySelection.band`'s, and it is
          # a separate raylib-free module for the reason its own header
          # gives: the whole risk in a band is off-by-one, and there it
          # is asserted directly by that shard's
          # `spec/body_selection_spec.cr` rather than only by a
          # photograph.
          unless find_ranges.empty?
            find_last = wrapped[i + 1]?.try(&.logical_row) != wl.logical_row
            find_ranges.each do |(from, to, current)|
              next unless band = RaylibWidgets::BodySelection.band(wl, from, to, find_last)
              band_x = body_text_x + prefix_width(wl.text, faces, band[0])
              band_end = body_text_x + prefix_width(wl.text, faces, band[1])
              next unless band_end > band_x
              note_find_band(band_x, y - 2, band_end - band_x, ROW_HEIGHT, current)
            end
          end
          unless selections.empty?
            last_segment = wrapped[i + 1]?.try(&.logical_row) != wl.logical_row
            selections.each do |(from, to)|
              next unless band = RaylibWidgets::BodySelection.band(wl, from, to, last_segment)
              band_from, band_to, band_eol = band
              # Both edges measured as a *prefix* of the drawn row,
              # never as the width of the slice between them. The caret
              # one line down is placed by measuring the identical
              # prefix, so a band edge and a caret standing on the same
              # column land on the same pixel by construction --
              # `#measure_text` adds inter-character spacing, so
              # `measure(prefix) + measure(slice)` is a different and
              # slightly wrong number.
              band_x = body_text_x + prefix_width(wl.text, faces, band_from)
              band_end = body_text_x + prefix_width(wl.text, faces, band_to)
              band_end += eol_width if band_eol
              Raylib.draw_rectangle(band_x, y - 2, band_end - band_x, ROW_HEIGHT, Chrome.selection)
              @drawn_body_selection << DrawnBand.new(
                x: band_x, y: y - 2, w: band_end - band_x, h: ROW_HEIGHT)
            end
          end
          # Not while a remark has the keyboard (plan 185 S2d): two carets on
          # screen would say two places take the next key, and only the
          # remark's does. The body's caret is kept, and comes back with Esc.
          if editing_body? && @mode != Mode::EditRemark
            # One caret per cursor, each measured against the actual
            # glyphs raylib is about to draw on the next line -- same
            # font, same size, same spacing, because both go through
            # `App#draw_text`/`#measure_text` -- not a flat px-per-char
            # guess. The UI font is proportional, and a flat divisor
            # drifted the cursor a full character or more out of
            # alignment with real text within a single short line.
            # Found by actually typing into the editor and looking at
            # the result, not by reading the math (see
            # `App#visual_column_for_pixel`, which does the same
            # measurement in the other direction for clicks). A second
            # caret computed any other way would drift against the
            # first, which is the same bug with an extra witness.
            @body_editor.cursors.each_with_index do |state, ci|
              next unless caret_rows[ci] == i
              # `#display_pos`, because the caret is a buffer position
              # and this row is drawn text (ticket #42) -- the one
              # conversion the caret needs, and it is a no-op for every
              # note with nothing hidden in it.
              caret_col = (display_pos(state.cursor).col - wl.start_col).clamp(0, wl.text.size)
              caret_x = body_text_x + prefix_width(wl.text, faces, caret_col)
              Raylib.draw_rectangle(caret_x, y - 2, 2, ROW_HEIGHT, Chrome.ink)
              # Ticket #140, and the region that made a target id name a
              # *set* of rectangles rather than one.
              #
              # This is inside the cursor loop deliberately: every caret
              # on screen records its own rectangle under the one name,
              # so `body.caret` is one binding drawn N times. Hoisting it
              # out to record only the primary cursor would make a shader
              # bound here decorate the first caret and silently skip
              # every Ctrl+click one, which is exactly the kind of
              # half-working that looks like a shader bug rather than a
              # binding bug.
              record_region("body.caret", caret_x, y - 2, 2, ROW_HEIGHT)
              @drawn_body_caret_y ||= y # CARETBOUNCE trace: the primary caret's row y
            end
          end
          runs.each do |(from, to, color, kind, face)|
            # Which link, asked of the one scanner rather than parsed
            # back out of the drawn text -- a soft wrap can cut
            # `[[Getting started]]` in half, and half a link parses to
            # nothing. `wl.start_col + from` is the run's column in the
            # *logical* line, which is the coordinate system
            # `#with_link_tokens` tokenized in, so the two agree by
            # construction.
            #
            # Asked *before* the draw now rather than after it (ticket
            # #42), because the answer decides the colour: a link that
            # points at nothing is drawn in `Palette.link_dangling`.
            # Still only for a `:link` run, so nothing else on the line
            # pays for it.
            # Asked of the *real* line at the *real* column (ticket
            # #42): the drawn line has had the id taken out of it, and
            # the id is the half that says where the link goes. So the
            # column is mapped back with `#buffer_pos` and the scanner
            # is pointed at `@body_editor`'s own text -- which is also
            # what makes `ref.target`, recorded below, the target rather
            # than a re-parse of what happens to be on screen.
            #
            # Both scanners, wikilink first (#156), on exactly the
            # precedence `BodyTokens#with_link_tokens` coloured this run
            # by and `#source_link_at` resolves a click by -- three
            # readings of the same characters that have to agree, kept in
            # agreement by all three asking in the same order rather than
            # by a comment asking them to.
            ref = if kind == :link
                    at = buffer_pos(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, wl.start_col + from))
                    line_text = @body_editor.line(wl.logical_row)
                    Burl::WikiLinks.on(line_text, at.col) || ExternalLinks.on(line_text, at.col)
                  end
            # Never in a richtext body (ticket #77):
            # `Palette.link_dangling` is a colour, and this view has
            # just decided it may not spend one -- overwriting a swatch
            # the user applied would be exactly the overrule the
            # underline exists to avoid. The cost is stated rather than
            # hidden: a dangling link in a richtext note is not
            # distinguished from a live one here, the same limit the
            # read-only half carries.
            # `is_a?`, because `Palette.link_dangling` is a statement
            # about a `[[wikilink]]` and only about one: it means "this
            # resolves to no note in this database", which is a question
            # a URL cannot be asked. A URL burl would refuse to open is
            # *not* drawn in this colour either -- see
            # `#followable_link?` for why the pointer says that instead.
            # `exact`: `ref` was scanned from the raw line just above.
            color = Palette.link_dangling if !rich && dangling_ref?(ref, exact: true)
            # `#prefix_width`, not a bare `measure_text` of the slice: a
            # bold run on this row is wider than the regular atlas would
            # measure it, and the caret, the selection band and this
            # origin all have to agree (ticket #155).
            run_x = body_text_x + prefix_width(wl.text, faces, from)
            run_text = wl.text[from...to]
            # **The face is now the run's fifth tuple element, which is
            # exactly what #155 declined to add and #95 made necessary.**
            #
            # That decision rested on a fact about the world: *"a rich
            # run's kind is nil or `:link`, so a richtext body asks for
            # the bold atlas exactly never"*. True when written, and
            # true only because the B button recoloured rather than
            # emboldening. With richtext drawing real faces the kind can
            # no longer answer -- `:link` says nothing about weight, and
            # nil says nothing at all -- so the producer that knows
            # (`#rich_face`, or `#token_face` for markdown) puts the
            # answer on the run and this reads it.
            #
            # Still the one map, which was the good half of #155's
            # argument and is unchanged: `#face_ranges` measures the
            # columns from the same `#token_face` the markdown runs are
            # drawn from, and `#rich_segment_face_ranges` from the same
            # `#rich_face`. The glyphs drawn in a face and the columns
            # measured in it stay the same question asked twice rather
            # than two answers that have to be kept in step.
            draw_name_ground(wl, from, run_text, run_x, y, color, face, kind)
            draw_text(run_text, run_x, y, @settings.font_size, color, face)
            draw_verb_rule(wl, from, run_text, run_x, y, color, face, kind)
            # What says "link" in a richtext body instead of the colour
            # the plain path uses: the same rule the structural view
            # draws under one (`#draw_structured`), in the run's own
            # colour. `draw_rectangle` rather than `draw_line`, which
            # HANDOFF records as rasterising differently between
            # hardware GL and llvmpipe and would cost the goldens.
            #
            # **Solid or broken, on `dangling_link?` (#97)**, through
            # `LinkRule` so this and `#draw_structured` cannot disagree
            # about what a dangling link looks like. The colour is still
            # left alone, which is #77's constraint and is not relaxed
            # here -- the second bit rides in the rule, not in the ink.
            #
            # **A stale read, and it does NOT fail safe** -- the first
            # version of this comment said it did, and a scenario now
            # proves otherwise. `@dangling_links` is refreshed on
            # selection change and body flush, not per keystroke (see
            # `#update_body_link_cursor`), so it is wrong in both
            # directions: a link typed in this session reads as live
            # until a flush, and a link whose note was deleted by an
            # `undo` reads as live too, because neither is a refresh.
            # `richtext-link-gone-under-it` asserts the second -- a link
            # to a deleted note, drawn solid. **That is the failure this
            # indicator exists to prevent.**
            #
            # Markdown is late in exactly the same way and always has
            # been -- `bound-link-id-hidden` draws a dead-id link in
            # `Palette.link` for this reason -- so it is a limit #97
            # could not have known rather than one it introduced. Fixing
            # it means a database query on a clock
            # `#update_body_link_cursor` refuses in writing, which is a
            # decision about the refresh clock and not about an
            # indicator.
            if rich && ref
              rule_broken = dangling_ref?(ref, exact: true)
              LinkRule.segments(run_x, measure_text(run_text, @settings.font_size, face),
                rule_broken).each do |(rx, rw)|
                Raylib.draw_rectangle(rx, y + {@settings.font_size, ROW_HEIGHT - 2}.min,
                  rw, 1, color)
              end
            end
            next unless ref
            # #93: an attachment reference is reported by `body_chips`
            # and never by `body_links`, wherever it is drawn. See the
            # matching skip in `#draw_structured` for the argument; this
            # is the same rule at the other site that builds this array.
            next if ref.is_a?(AttachmentRefs::Ref)
            @drawn_body_links << DrawnLink.new(
              target: link_manifest_target(ref), x: run_x, y: y,
              dangling: dangling_ref?(ref, exact: true),
              w: measure_text(run_text, @settings.font_size, face), h: ROW_HEIGHT)
          end

          # The squiggles, after the glyphs so the wave is not painted
          # over by the text it belongs to, and only while actually
          # editing.
          #
          # `Mode::EditBody` for exactly the reason the selection band a
          # hundred lines up carries the same gate: a mark in a pane with
          # no caret in it is something nothing on screen explains, and
          # the one thing a person can *do* about a misspelling (#115's
          # right-click suggestions) is an editing action. The structural
          # views are further out still -- they return before this loop,
          # which is ADR-0022's "the rendered views are out of scope"
          # holding by construction rather than by remembering.
          if editing_body? && (line_misspellings = misspellings[wl.logical_row]?)
            line_misspellings.each do |word|
              # Segment-local columns, clipped: a soft wrap can cut a
              # word in half, and half a squiggle under each half is
              # what a person would draw by hand.
              from = (word.start_col - wl.start_col).clamp(0, wl.text.size)
              to = (word.end_col - wl.start_col).clamp(0, wl.text.size)
              next if to <= from
              # Both edges measured as a *prefix* of the drawn row, the
              # identical call the caret and the selection band use --
              # `#measure_text` adds inter-character spacing, so
              # measuring the slice instead would put the squiggle a
              # fraction off the word on every row but the first.
              x0 = body_text_x + prefix_width(wl.text, faces, from)
              x1 = body_text_x + prefix_width(wl.text, faces, to)
              draw_squiggle(x0, x1, y + {@settings.font_size, ROW_HEIGHT - 3}.min)
            end
          end
          draw_bad_dates_segment(bad_dates, wl, y, faces)
          # A recipe's lint underlines and margin bar, in every mode the
          # marks show in (app_recipe_lint.cr).
          draw_recipe_lint_segment(wl, y, faces)
        end
        # Plan 409 slice 4 (F2g-removed (c)): where lines were removed,
        # after every row so a wedge on a boundary is not painted over by
        # the row below it.
        draw_seen_wedges(wrapped, rows)
        # Stamps over the text, in a markdown note (app_stamps.cr).
        draw_page_stamps(rows.size)
        # Plan 185 S2c: the open remark cards, on the slot rows `rows`
        # reserved for them under their lines.
        draw_remark_cards(rows, wrapped)
        draw_conflict_card(rows)
        # A recipe's lint reasons, on the slot rows after the cards'.
        draw_recipe_lint_reasons(rows)
        # The RUN bar, or the RUN panel over the pane's lower part, last so
        # it covers the rows it took (app_recipe_run.cr).
        draw_recipe_run

        draw_rich_toolbar if rich_toolbar_visible?
      end

      # A wavy underline from `x0` to `x1`, its topmost pixel at `top`.
      #
      # One 1x1 `draw_rectangle` per pixel column, and that is not
      # laziness: `draw_line` rasterises differently between hardware GL
      # and llvmpipe (HANDOFF records the diagonal that cost a golden),
      # and the render suite compares images at `MAX_DIFF_PIXELS=0`. A
      # rectangle is the same rectangle everywhere, so a wave built from
      # rectangles is the same wave everywhere.
      private def draw_squiggle(x0 : Int32, x1 : Int32, top : Int32) : Nil
        x = x0
        while x < x1
          Raylib.draw_rectangle(x, top + SQUIGGLE_WAVE[(x - x0) % SQUIGGLE_WAVE.size], 1, 1, MISSPELLED)
          x += 1
        end
      end

      # The structural lines this frame would draw, or nil for "the
      # plain path is what is on screen".
      #
      # Lifted out of `#draw_body_pane` verbatim when a click had to
      # know which renderer it was clicking into (ticket #17). It is
      # the *decision*, not the layout: both callers get the same
      # answer to "structural or raw source", so the hit test can never
      # be resolving against a view that is not the one drawn -- the
      # `== Mode::Tree` bug this pane already produced once, in the
      # shape it would take next.
      #
      # **Memoised (ticket #33).** This method used to carry a comment
      # saying it was "cheap enough to ask twice a frame at worst", and
      # that the alternative -- caching it on an ivar -- "would be one
      # more thing that has to be invalidated whenever the buffer
      # changes". The first half stopped being true well before a note
      # gets large: measured at 89.2% of one core on a headless display
      # with a single 60 KB markdown note selected and *nothing moving*,
      # against 34.7% for the same idle frame with the demo seed, with
      # the frame pacer's idle time gone entirely. The whole buffer went
      # through `cmark_parse_inlines` sixty times a second so that
      # `#place_structured` could virtualise it down to twenty rows.
      #
      # The second half is answered rather than ignored: there is no
      # invalidation obligation here, because `BodyMemo` decides its own
      # validity from the buffer's line objects and from the key beside
      # this computation. Nothing has to remember to call anything. See
      # `@body_structured_memo`'s declaration at the top of this file
      # for why each key field is in it, and `body_memo.cr` for why the
      # key is content rather than a revision counter.
      #
      # The two callers -- the draw and ticket #17's hit test -- now get
      # back the *same array object* within a frame instead of two runs
      # of the same layout, which makes "the view you are looking at is
      # the view being hit-tested" true by identity rather than by
      # determinism.
      private def structured_body_lines : Array(StyledLine)?
        # A shown reference is the pane's third state (ADR-0041 §2), asked
        # before the buffer so that every hit test in this file resolves
        # against the lines that were drawn.
        if ref = @shown
          return virtual_lines(ref)
        end
        return nil if editing_body?
        return nil unless @body_note_id
        # #213's three entries are the focused cell, its text and its
        # caret column, and they are here because `BodyMemo`'s own rule
        # is that "anything a memoised value reads and this key does not
        # name is a bug of exactly the kind this class exists to make
        # hard". `#append_table` reads all three: the ordinal decides
        # which cell shows its source and wears the band, the text is
        # what it draws there, and the column is where the caret goes.
        # Without them a cell would take focus and the pane would keep
        # serving the frame from before it did -- the classic memo bug,
        # visible as a feature that simply does nothing.
        # #261's thumbnail scale is the last entry, for the reason the
        # three before it are here: `#append_image` reads it through
        # `#image_max_width`/`#image_max_height`, and it moves without
        # the buffer moving. Clamped rather than raw, so that two
        # out-of-range values in a hand-edited `settings.json` cannot
        # miss the memo while drawing the identical frame.
        # #296's filter is the last entry, and it is here under the same
        # rule as #213's three and #261's one: `#todotxt_lines` and
        # `#append_list` both read it, so a key that did not name it
        # would keep serving the unfiltered layout until something
        # *else* changed -- the classic memo bug, visible as a button
        # that does nothing until you type. `@body_note_id` above is not
        # a substitute: the filter is per note, but the set it is held
        # in changes while the id does not.
        # #325's view is the last entry, and it is here under the same
        # rule as everything above it: it picks a *different producer*
        # for the same buffer, so a key that did not name it would keep
        # serving the list layout after the note was switched to the
        # matrix -- the classic memo bug in its loudest possible form,
        # a toggle that appears to do nothing at all. `@body_format` is
        # not a substitute (the format is `todotxt` either way) and
        # `@body_note_id` is not either (the view moves while the id
        # stands still).
        # #332's two are last, and they are the first entries here that
        # describe the *viewport* rather than the document. Only
        # `#matrix_layout` reads either -- it emits one line per visible
        # grid row and takes each row from a quadrant at that quadrant's
        # own offset -- and both move without the buffer moving: a wheel
        # notch, and a window dragged taller. See the declaration.
        # #344's attachment list is last, and it is the one entry here
        # that a *different process* can move: `#append_image` resolves
        # an inline `![](x.png)` against `@attachments` and asks
        # `Attachment#absent?` before it asks the texture cache, and
        # `#refresh_attachments` re-queries the list every frame. So a
        # `burl-backend rehydrate` (#337) filling a stripped handle --
        # or an out-of-process `burl_attachment_add` -- changes what
        # this pass would draw with the buffer, the note and every
        # other field here unchanged, and the CONTEXT column beside it
        # already agrees. See the declaration for why the list rather
        # than a digest of it, and for what it costs.
        # The embed generation is last (plan note 188): a line another
        # note holds, drawn here, moves with none of the above moving.
        key = {@body_format, @body_note_id, @settings.font_size, @body_pane_width,
               @rich_spans, @dangling_links, @embed_dangling, Palette.generation,
               @table_cell, table_cell_text, @table_cell_editor.try(&.cursor.col),
               @question_field, question_field_text, question_field_caret,
               @settings.image_scale_percent_clamped, hide_completed_tasks?,
               @body_view, body_visible_rows, matrix_scroll_offsets,
               calendar_month_key, calendar_agenda_offset, @attachments,
               @embed_generation, embed_writes_key, note_find_reveal_key,
               changes_view?, @seen_generation, svg_generation, table_views_key, board_drag_key,
               reading_remarks_key, todo_marks_digest, todo_gutter?, reading_conflicts_key,
               history_view_key, recipe_fence_key}
        # `svg_generation` moves when an SVG's raster lands off the frame
        # (app_svg_jobs.cr), and nothing else here moves with it. Plan
        # 1009's `table_views_key` moves with a table's sort or filter,
        # which change the drawing and never the buffer.
        @body_structured_memo.get(@body_editor, key) do
          # Ctrl+F's count of hidden done tasks is rebuilt with the lines
          # that showed them (plan 410 slice 2, F8).
          note_find_reset_hidden!
          # A new texture pass (#477): the lines this block returns
          # replace every span the last build made, so the thumbnails
          # those spans held stop being drawn here, and only here is it
          # safe for the cache to give them back. Every texture this
          # build fetches is pinned until the next one starts.
          @textures.begin_pass
          svg_textures.begin_pass
          # `body_text`, not `@body_editor.text`: the three renderers
          # want the joined buffer and the memo next door already has
          # it. Deliberately *not* the `lines` the block is handed --
          # `#richtext_lines` splits on `'\n'` again and `RichText`'s
          # offsets count the newline the split consumed, so the
          # joined string is the coordinate system the spans live in.
          # An old version, read only, while the history shows one (plan 285
          # HV2, `app_history_version.cr`).
          text = history_view_text || body_text
          # Plan 2052 S2b: the producers mark conflicted lines and emit the
          # unfolded card (app_conflict_card.cr).
          arm_reading_conflicts!
          # #325 adds a fourth producer and it is deliberately *not* a
          # fifth arm of this `case`. The case switches on
          # `notes.format`, which says how the body is read; a view says
          # how the reading is drawn, and those are two questions. So a
          # todotxt note asks `#matrix_lines` or `#todotxt_lines`
          # depending on `notes.view`, and every other format is
          # untouched -- which is what keeps "the matrix is a rendering
          # of a todo.txt file" true rather than aspirational.
          lines = case @body_format
                  when "markdown"
                    # Plan 409 slice 4 (F4b): the changes view is this
                    # note read with what changed put back, through the
                    # same producer and so this same texture pass.
                    # SLICE NAVREMARKS: the producer places each remarked
                    # line's triangle and emits its open card, by the
                    # line ids armed here (app_reading_remarks.cr); the
                    # changes view arms its own text's ids.
                    if changes_view?
                      seen_view_lines { |t| markdown_lines(t) }
                    else
                      arm_reading_remarks!(text, body_line_ids)
                      produced = with_fence_marks { markdown_lines(text) }
                      disarm_reading_remarks!(produced)
                      produced
                    end
                  when "todotxt"
                    # #374's calendar is the *fifth* producer and lands
                    # in this arm rather than a sixth, which is the
                    # shape holding: the views over a todotxt note are a
                    # list that grows, and `notes.view` is what picks
                    # between them. An unrecognised value falls through
                    # to `#todotxt_lines`, which is ADR-0033 part 7's
                    # "an unknown view opens in the format's own
                    # rendering" -- the reason the column carries no
                    # CHECK, and the reason a `.burl` written by a build
                    # with one more view than this one still opens here.
                    if matrix_view?
                      matrix_lines(text)
                    elsif calendar_view?
                      calendar_lines(text)
                    elsif changes_view?
                      # Q9 (T4b): the list's changes view, as markdown's.
                      seen_view_lines { |t| todotxt_lines(t) }
                    else
                      todotxt_lines(text)
                    end
                  when "richtext" then richtext_lines(text)
                  else
                    # A plain or code note's old version has no producer of its
                    # own: the reading view draws the buffer's lines, so its
                    # text is given line by line (plan 285 HV2).
                    history_view_text.try { |t| history_plain_lines(t) }
                  end
          # Cached as nil, not left uncached: "this note has no
          # structural rendering" is an answer worth keeping, and an
          # empty body is exactly the case that would otherwise ask
          # cmark to parse `""` sixty times a second forever.
          (lines.nil? || lines.empty?) ? nil : lines
        end
      end

      # Tokens for every *logical* body line, in order -- memoised
      # (ticket #34), computed by `BodyTokens.for_lines`.
      #
      # The tokenising itself moved to `body_tokens.cr` unchanged, along
      # with the comment explaining why it covers the *whole* buffer and
      # must keep doing so. What is here is the part that is about this
      # pane: the buffer it reads and the fact that a frame which
      # changed nothing pays nothing.
      #
      # Ticket #34's own evidence for it being real work rather than
      # noise was PCRE2 -- 3.3% of cycles with the demo file, 9.0% with
      # the sljit JIT on a 60 KB note, with `_pcre2_valid_utf_8`
      # re-validating the same subject strings as UTF-8 on every match.
      # That is per-call overhead which disappears entirely when the
      # call does not happen, which is the only optimisation available
      # for it short of rewriting the highlighter.
      # `editor` is the buffer being *drawn* -- `#body_layout`, which is
      # the real one unless something is hidden (ticket #42). Tokens are
      # columns, and columns belong to whichever text the draw loop is
      # slicing; tokenising the real buffer and slicing the drawn one
      # would put every colour on the wrong characters of any line
      # carrying a bound link. There is exactly one caller, so the memo
      # is never asked about two different buffers in turn.
      #
      # **Which grammar the buffer is in is this method's to say, and
      # both halves of the answer are passed (#321).** `#code_language`
      # is the `'code'` half and has always been here; `markdown:` is
      # the half that was missing, and its absence meant a `todotxt`,
      # `plain` or `richtext` body was walked as markdown -- so a line
      # indented four spaces was an indented *code block*, and its
      # ordinary English words came back as `SHARED`'s keywords. Nine of
      # the reporter's thirty-seven notes were being tokenised as a
      # grammar they are not written in.
      #
      # The comparison is spelled here rather than inside `BodyTokens`
      # for the reason `#draw_body_pane`'s dispatch spells its own: what
      # a format *means* is this file's, and the tokenizer's business is
      # the grammar it was handed. It is also why nothing new had to be
      # memoised -- `@body_format` has been the first element of the key
      # since the key existed, so the format that picks the walk is
      # already the format that invalidates it.
      # `StructuredKey`'s embed entry: the rows of the notes this note's
      # cards quote, nil for a missing one, or nil for a note with no card.
      # See the declaration. A card can quote a view's line, and the tree
      # holds no views, so they are looked up in `@view_notes` as well.
      #
      # Looked up again only when the tree's row array, the views or the
      # card list is replaced, and the last array is kept while the rows
      # read equal, so a frame compares the same strings rather than equal
      # copies.
      private def embed_writes_key : Array(Note?)?
        return nil if @embed_links.empty?
        rows = RaylibWidgets::Fingerprint.of(@tree.visible_rows)
        unless rows == @embed_sources_rows && @view_notes.same?(@embed_sources_views) &&
               @embed_links.same?(@embed_sources_links)
          by_id = (@tree.items + @view_notes).to_h { |note| {note.id, note} }
          sources = @embed_links.compact_map(&.source.try(&.id)).uniq!.map { |id| by_id[id]? }
          @embed_sources = sources unless sources == @embed_sources
          @embed_sources_rows = rows
          @embed_sources_views = @view_notes
          @embed_sources_links = @embed_links
        end
        @embed_sources
      end

      @embed_sources = [] of Note?
      @embed_sources_rows : RaylibWidgets::Fingerprint(RaylibWidgets::TreeView::Row(Note))? = nil
      @embed_sources_views : Array(Note)? = nil
      @embed_sources_links : Array(EmbedLink)? = nil

      private def body_line_tokens(editor : RaylibWidgets::TextEditor = @body_editor) : Array(Array(RaylibWidgets::SyntaxHighlighter::Token))
        @body_tokens_memo.get(editor, {@body_format, @body_extension}) do |lines|
          cache = editor.same?(@body_editor) ? @body_token_cache : @display_token_cache
          tokens = BodyTokens.for_lines(lines, code_language, markdown: @body_format == "markdown", cache: cache)
          # The drawn copy has lost the ids that make an embed an embed,
          # so its `!` is asked of the buffer line (plan note 188, T3).
          # Lines are shared between the two editors; only columns differ.
          if editor.same?(@body_editor)
            tokens
          else
            hidden = body_hidden_runs
            tokens.map_with_index do |row, i|
              BodyTokens.widen_links(row, BodyDisplay.embed_bangs(@body_editor.line(i), hidden[i]? || BodyDisplay::NONE))
            end
          end
        end
      end

      # The misspelled spans of each logical line of `editor`, or an
      # empty list when there is no spellchecker.
      #
      # `editor` is the *drawn* buffer (`#body_layout`), not
      # `@body_editor`, for the reason ticket #42 gives about the tokens:
      # with an id hidden the two disagree about what column a word is
      # in, and a squiggle placed in the buffer's coordinates would sit
      # a wikilink's worth of characters away from the word it marks.
      private def body_misspellings(editor : RaylibWidgets::TextEditor,
                                    rich : Bool) : Array(Array(Spell::Word))
        speller = @speller
        return NO_MISSPELLINGS unless speller
        # Asked outside the block so the tokens memo is consulted even on
        # a hit here, which is the cheap case -- and so the two memos
        # cannot end up keyed on different buffers.
        line_tokens = rich ? nil : body_line_tokens(editor)
        @misspellings_memo.get(editor, {rich, speller.generation}) do |lines|
          # Plan 1509: on a memo miss, only the lines that changed are
          # checked again (`Spell::LineCache`).
          cache = editor.same?(@body_editor) ? @body_spell_cache : @display_spell_cache
          cache.lines(lines, line_tokens, speller, speller.generation)
        end
      end

      # Double-click in the body selects the word under the caret
      # (ticket #99). Called straight after the click has positioned the
      # caret, so "the word under the pointer" and "the word under the
      # caret" are the same word by construction.
      #
      # **The token is the word, not the pixel.** `App#double_click?`
      # compares tokens for equality, and a real double-click's two
      # presses are rarely on the identical pixel or even the identical
      # column -- so a position token would miss the gesture roughly as
      # often as it caught it. Keying on the word's start column instead
      # means any two clicks inside the same word pair up, and two clicks
      # on *different* words never do, which is the failure the ticket
      # called out.
      #
      # Asked with `#word_range_at` rather than by selecting and looking:
      # a single click must not leave a selection behind, and this runs
      # on every click.
      # Answers whether it selected, which #231 made load-bearing: the
      # editor's own click path has to know not to let the frames that
      # follow the press drag that selection away again (see the latch
      # in `#update_edit_body`). A bare `Nil` would have made the caller
      # ask the editor whether a selection appeared, which is the same
      # question one layer further from the decision -- and answers yes
      # for a selection somebody else made.
      private def select_word_on_double_click! : Bool
        pos = @body_editor.cursor
        return false unless range = @body_editor.word_range_at(pos)
        return false unless double_click?("body-word:#{pos.row}:#{range[0]}")
        @body_editor.select_word_at_primary
        true
      end

      # Shared empties, so the two "there is nothing here" paths above
      # allocate nothing per frame.
      private NO_MISSPELLINGS = [] of Array(Spell::Word)
      private NO_TOKENS       = [] of RaylibWidgets::SyntaxHighlighter::Token
      # The same shared empty, one level up: "this buffer has no tokens
      # at all", which is what a PLAIN body is (`#segment_face_ranges`
      # returns early for it, and `#recompute_layout!` skips asking).
      # Shared so that the wrap key's identity test -- see
      # `App#body_wrap_key` -- sees the *same* array on every frame a
      # richtext note is open, rather than a fresh empty one that would
      # invalidate the wrap cache sixty times a second.
      private NO_LINE_TOKENS = [] of Array(RaylibWidgets::SyntaxHighlighter::Token)

      # `{from, to, kind}` runs covering one wrapped segment completely,
      # in segment-local columns, with the gaps between tokens filled in
      # as `:plain`. Complete coverage is the point: the draw loop walks
      # these instead of the segment text, so a gap would be text that
      # silently never got drawn.
      # A token's kind as the draw loop reads it. The one translation is
      # a heading deeper than `BOLD_HEADING_MAX_LEVEL`, which becomes
      # `:minor_heading`: the same colour, and not in `TOKEN_BOLD`. Made
      # here, where a token becomes a run, because a run carries a kind
      # and nothing else -- so this is the last place the level exists.
      private def run_kind(token : RaylibWidgets::SyntaxHighlighter::Token) : Symbol
        return token.kind unless token.kind == :heading && token.level > BOLD_HEADING_MAX_LEVEL
        :minor_heading
      end

      private def token_runs(wl : RaylibWidgets::TextEditor::WrappedLine,
                             tokens : Array(RaylibWidgets::SyntaxHighlighter::Token)) : Array({Int32, Int32, Symbol})
        runs = [] of {Int32, Int32, Symbol}
        seg_start = wl.start_col
        seg_end = seg_start + wl.text.size
        at = seg_start
        tokens.each do |token|
          # Tokens are line-wide; clip them to this segment, since a
          # soft wrap can cut one in half.
          next if token.end_col <= seg_start || token.start_col >= seg_end
          from = {token.start_col, seg_start}.max
          to = {token.end_col, seg_end}.min
          runs << {at - seg_start, from - seg_start, :plain} if from > at
          runs << {from - seg_start, to - seg_start, run_kind(token)}
          at = to
        end
        runs << {at - seg_start, seg_end - seg_start, :plain} if at < seg_end
        runs
      end
    end
  end
end
