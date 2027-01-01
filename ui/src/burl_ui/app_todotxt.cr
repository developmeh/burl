require "./app"
require "./app_todo_lint"
require "./app_todo_waits"
require "./app_bad_dates"
require "./app_structured_view"
require "burl-backend/burl"
require "./body_display"
require "./palette"
require "./task_list"

module Burl
  module UI
    # The todo.txt producer: one task per line, coloured by the parts
    # `Todotxt.parse` picked out, handed to `app_structured_view.cr` as
    # the same `Array(StyledLine)` markdown and rich text produce.
    #
    # Much the smallest of the three producers, and its own file since
    # ticket #92 anyway -- the alternative was leaving it in with
    # markdown, where its only relationship to the four hundred lines
    # around it was having been written on the same afternoon.
    # The raylib-free parser it consumes used to sit beside this file,
    # the pairing `app_rich_text.cr`/`rich_text.cr` still set. Ticket
    # #175 moved it one shard down to `backend/src/burl/todotxt.cr` --
    # a cross-note task reader (#179) and `burl-mcp`'s task tools
    # (#181) need it too, and `ui/` already depends on `burl-backend`.
    # #280 moved it out of burl entirely, into the zero-dependency
    # `todotxt` shard, for the reason that file's header gives: every
    # home it had was a place burl kept code rather than a place the
    # library belonged.
    #
    # The unqualified `Todotxt.parse` below resolved to `Burl::Todotxt`
    # before that and resolves to the top-level `::Todotxt` now --
    # Crystal falls back to the outer scope once the inner constant is
    # gone, which is why 41 call sites across this tree needed no edit.
    # `ui/` reaches it transitively through `burl-backend` and does not
    # declare it.
    @[Part("window")]
    class App
      # **This view names no colour of its own** (#173). It had six
      # constants until then -- `TODO_TEXT`, `TODO_DONE`, `TODO_BOX`,
      # `TODO_PRIORITY`, `TODO_PROJECT`, `TODO_CONTEXT` -- and every one
      # of them collided with a `Palette` value under `Theme::BURL`
      # without any of the collisions being meant. They were six more
      # reaches into raylib's small box of names, made here for how they
      # read against each other on a task line, with no reference to
      # what markdown or a code fence does.
      #
      # It took three tickets to get from there to six roles, and what
      # each of them added is worth knowing, because the shape recurs:
      #
      #   * **#163** recorded the collisions and refused to rename
      #     anything. Calling `TODO_CONTEXT` "`MARKER`" because both
      #     were `DARKBLUE` would have asserted a relationship nobody
      #     had decided on -- which is the state #163 existed to get out
      #     of, not an example of it.
      #   * **#164** read them as roles with all sixteen base16 slots in
      #     view, got four of the six answered, and hit a wall on the
      #     other two.
      #   * **#173** is the wall. It was a *format* question, and the
      #     answer is `theme.cr`'s seventeenth slot.
      #
      # ## What each of the six is now
      #
      #   * `[ ]`/`[x]` is **`marker`** (`base0F`). This format's
      #     structural punctuation, exactly as a bullet is markdown's --
      #     ink that says "this is the notation" rather than "this is
      #     what you wrote". `DARKGRAY` becomes `DARKBLUE`: the box
      #     stops being the colour of the words beside it and joins the
      #     bullets and fence lines it has always been a sibling of.
      #   * `(A)` is **`strong`** (`base0A`, "Markup Bold"). `(A)` is
      #     todo.txt's bold, and it was already `MAROON` for the same
      #     reason `**strong**` is.
      #   * A task's words are **`text`** (`base05`). Not "the same
      #     colour as" -- the same thing. Body prose in a note that
      #     happens to be a task list.
      #   * A completed line is **`muted`** (`base03`, "Comments,
      #     **Invisibles**"). Same value, and #173's rename is what made
      #     the name honest: `Palette` spelled that slot `code_comment`,
      #     which a finished errand cannot truthfully be called, so the
      #     *role* was renamed rather than this view borrowing a name
      #     that did not fit. See `Palette.muted`.
      #   * `+project` is **`link`** (`base08`, "Markup Link Text"). It
      #     names a thing -- an outcome with its own list, which a burl
      #     note could *be* -- and a tag you would click to see every
      #     task carrying it is what a `[[wiki link]]` is. `DARKGREEN`
      #     becomes `BLUE`.
      #   * `@context` is **`qualifier`** (`burl00`), and it is the one
      #     the format had to grow for. A context is not a name you can
      #     follow; it is a condition on doing -- `@phone` is a fact
      #     about *when* a task can be advanced. base16 has a slot for
      #     the first idea and no word at all for the second, and all
      #     eight of its accents were already spent. `Palette.qualifier`
      #     carries the argument, `theme.cr` carries the format
      #     decision, and `DARKBLUE` is unchanged because `Theme::BURL`
      #     carries `burl00` rather than deriving it.
      #
      # **Two of the six moved under the default, and that was the
      # ticket's whole cost.** #164's constraint was that burl's own
      # scheme keeps looking like burl, and it does: no new pigment
      # entered `Theme::BURL`, the ten are the ten, and every golden
      # that draws prose, markdown or code is still. What moved is
      # the two frames drawing a task list, deliberately, because a box
      # that is markup and a project that is a link are two claims this
      # view now makes and did not before.
      #
      # ## The dimming rule, unchanged
      #
      # A completed task recedes *whole* -- its priority and its tags
      # dim with its text rather than staying bright inside a greyed-out
      # line. Looked at rather than reasoned about: the first recorded
      # golden kept "@errands" bright blue on a done line, and the
      # finished task was the loudest thing in the pane.
      #
      # A completed task stays legible but recedes -- the todo.txt
      # equivalent of a strikethrough, which no font face can draw; a
      # strike is a rule over the glyphs, not a weight. Ticket #86 gave
      # markdown a real one (`StyledSpan#strike`), so this line *could*
      # have it now and deliberately does not: a whole dimmed line
      # already reads as done, and striking it as well would say the
      # same thing twice. Recorded because "todo.txt has no
      # strikethrough" stopped being a limitation and became a choice.

      # --- ticket #176: the box is a control ----------------------------

      # How many of a note's tasks get a clickable box.
      #
      # An index in an action name needs a bound, and this file's
      # neighbours say why: `#build_actions` holds zero-argument entries
      # and registers `open-recent:n` up front *because* that list is
      # capped at `Settings::MAX_RECENT_PATHS`, giving "N named actions"
      # a fixed, small, statically known size. A note's task count has
      # no such cap, so one had to be chosen rather than derived, and
      # choosing one is honest work rather than a formality.
      #
      # 512 is not a claim about the format. It is the point past which
      # a single todo.txt note has stopped being a thing a person
      # maintains by hand -- the whole reason this view exists -- and it
      # costs 512 closures built once at startup, which is the same
      # order as the sixteen theme slots and the five spell suggestions
      # registered beside them.
      #
      # Past it the boxes are still **drawn** and are simply not
      # interactive: `#todotxt_lines` does not put a name on a span it
      # cannot register, so nothing is ever looked up and missed. That
      # is a real limitation, stated here rather than left to be
      # discovered -- a note with a 513th task can still tick it in the
      # editing view, which is where every task could be ticked before
      # this ticket.
      MAX_TODO_TOGGLES = 512

      # The completion date `#toggle_todo!` stamps, pinned.
      #
      # `App::CLOCK_OVERRIDE` one axis over, and not optional decoration
      # for the same reason: a real date in a committed expectation file
      # expires at midnight. It is the *body text* rather than the
      # pixels here -- this view never draws a date, so a golden of a
      # ticked task is date-free either way -- but `expect/*.rules` can
      # assert `body_text`, and asserting the write is the only way the
      # harness sees what this ticket is about rather than just that a
      # box changed shape.
      #
      # Unvalidated on purpose. It is the same trust the harness's other
      # `BURL_UI_*` hooks are given, and a malformed value writes a
      # malformed date and reaches nothing else -- `Todotxt` keeps date
      # fields as strings precisely because a file can already contain
      # `2026-13-45`.
      #
      # #178 needs it for a second reason that is not decoration either:
      # the due-date picker draws a marker on today and opens on today's
      # month when the line has no due date, so a real wall clock would
      # make every committed calendar golden expire at midnight and
      # change shape monthly.
      TODAY_OVERRIDE = ENV["BURL_UI_TODAY"]?

      # The named action a click on the `index`-th task's box resolves
      # to. A helper rather than the string spelled at both call sites,
      # on `App.theme_slot_action`'s pattern and for its reason: the
      # producer that writes the name onto a span and the table that
      # registers it must not be able to disagree about it.
      def self.todo_toggle_action(index : Int32) : String
        "todo-toggle:#{index}"
      end

      # A todo.txt body: one line per task, `Todotxt.parse` having
      # already dropped blank lines and stripped the structural prefixes.
      private def todotxt_lines(source : String) : Array(StyledLine)
        size = @settings.font_size
        lines = [] of StyledLine
        # Stripped on the way in (ticket #42). This view colours whole
        # space-separated tokens and a two-word `[[...]]` is not one, so
        # it has never coloured wikilinks -- a known cosmetic gap, and
        # not one this ticket closes. What it *does* close is the id
        # showing through: fixing it at the source is the whole of the
        # change here, because `Todotxt.parse` indexes into the text it
        # is given and nothing downstream needs an offset back into the
        # body.
        # #296's filter, and the *only* correct place to apply it: after
        # `each_with_index` has handed out the number, never before.
        #
        # `index` is what `App.todo_toggle_action` bakes into the span's
        # action name, and `#todo_row_at` resolves that number by
        # walking the non-blank lines of the **buffer** -- which knows
        # nothing about this filter and must not have to. So the index a
        # visible task carries has to keep counting the tasks that are
        # *not* on screen. Filtering the array first (or renumbering
        # after) makes every task below a hidden one tick its
        # predecessor, which is a silent corruption of somebody's note
        # that looks, on screen, exactly like the box they clicked
        # working.
        #
        # `tasks-hidden-task-ticked` is that claim pinned: it hides the
        # done task and then clicks at `(406, 54)`, the same pixel
        # `todotxt-task-unticked` clicks to un-tick `Buy milk`, and
        # asserts through `body_text` that the line which changed is the
        # *third* task instead. Renumber here and that scenario un-ticks
        # `Buy milk` and passes every pixel rule in the file.
        hide = hide_completed_tasks?
        marks = begin_todo_layout_marks
        Todotxt.parse(BodyDisplay.strip(source)).each_with_index do |todo, index|
          # Ctrl+F's exception (plan 410 slice 2, F8), as the markdown half.
          next if hide && todo.done && !note_find_shows_todo?(index)
          first = lines.size
          spans = mark_bad_dates(todo_spans_with_source(todo, size, index, source), todo, index)
          append_wrapped(lines, spans, todo_indent_px(todo, size))
          # Slice 6b: the lint mark, on the unticked line that schedules an
          # unaccepted recipe or waits for a press (app_todo_lint.cr).
          marks[index]?.try { |issue| todo_mark_rows!(lines, first, issue, index) }
          # Plan 2052 S2b: a conflicted task's mark, and its card under it
          # when it is the unfolded one (app_conflict_card.cr).
          reading_todo_conflict!(lines, first, index)
          note_find_record_hidden(false, index, lines, first) if hide && todo.done
        end
        lines
      end

      # A task's leading whitespace, in pixels, for `#append_wrapped`
      # (ticket #255).
      #
      # Indentation is not part of todo.txt's grammar and burl handles
      # that correctly everywhere: `Todotxt.parse_line` lstrips before
      # matching `x `, `(A) `, the dates, `+project`, `@context` and
      # `due:`, keeps what it stripped verbatim in `Layout#indent`, and
      # `TodoLine#to_line` writes it back first, so an edit through
      # `#with_due` or `#toggled` round-trips it byte for byte. The one
      # place it was missing was here, and the effect was that #187's
      # Tab changed the buffer visibly and the reading view not at all
      # -- a key that appears to do nothing on one of the five formats.
      #
      # **A pixel indent on the line rather than a span of spaces in
      # front of it**, which is `#append_list`'s existing answer for a
      # nested markdown item and gets the same three things: the wrap
      # budget shrinks by the indent instead of spending it on
      # whitespace, a task that wraps keeps its continuation rows under
      # its own first row, and the `[ ]` box stays a span of its own so
      # a click still resolves to it. The boxes stop lining up down the
      # left edge, which is not a side effect -- it is what indenting a
      # task is *for*, and the only reason to want it here.
      #
      # `#todo_spans` is deliberately not the place for this. That
      # method is shared with #180's aggregate, whose rows are tasks
      # lifted out of the notes they came from and drawn under a note
      # title in a 372px column that already truncates prose; there is
      # nothing there for an indent to be relative to, and the pixels
      # would come out of the sentence. What #180 says has to match
      # between the two views is what a *task* looks like -- its box,
      # its priority, its tags, their colours -- and the indent is not
      # part of the task. It is where the line sits in its own note's
      # buffer, which is a fact only the note's own pane is drawing.
      #
      # The empty case is answered here rather than measured: almost
      # every task has no indent at all, and raylib's `MeasureTextEx`
      # subtracts one inter-glyph spacing from a string with no glyphs
      # in it.
      private def todo_indent_px(todo : Todotxt::TodoLine, size : Int32) : Int32
        indent = todo.layout.indent
        indent.empty? ? 0 : measure_text(indent, size)
      end

      # One parsed task as coloured runs: the checkbox, the priority, and
      # the text with its tags picked out.
      #
      # Extracted from `#todotxt_lines` above for ticket #180's aggregate
      # (`app_tasks.cr`), which draws task lines in the outline column
      # and must draw them the *same* way the body pane does -- a second
      # copy of this loop would be two answers to "what does a task look
      # like", and the one that drifted would be whichever nobody had a
      # golden of. Move-only: the body pane's own frames did not change
      # a pixel when this became a method.
      #
      # `BodyDisplay.strip` on the text rather than at the one call site
      # that already did it. `#todotxt_lines` strips the whole body
      # *before* parsing (ticket #42, so a bound `[[Text::id]]` does not
      # show its id), and this is a no-op on text that came through
      # there. The aggregate cannot do the same: `Burl::Tasks` parses the
      # body as it is stored, because `Task#line` has to index the real
      # body and a strip that removed characters would still be counting
      # the real *lines* but handing back text the file does not contain.
      # So the id is hidden here, at the one point that is about drawing.
      # `toggle_index` is what makes the checkbox clickable (#176), and
      # **the aggregate deliberately does not pass one.** #180 is a
      # read-only view over notes that own their text, so its rows draw
      # the identical spans with no action on them: read-only is a
      # property of the caller here rather than a second renderer, which
      # is the whole reason this method is shared.
      private def todo_spans(todo : Todotxt::TodoLine, size : Int32,
                             toggle_index : Int32? = nil) : Array(StyledSpan)
        spans = [] of StyledSpan
        # A completed task recedes *whole*: its priority and its tags
        # dim along with its text rather than staying bright inside a
        # greyed-out line. Looked at rather than reasoned about -- the
        # first recorded golden kept "@errands" bright blue on a done
        # line, and the finished task was the loudest thing in the
        # pane.
        done = todo.done
        muted = Palette.muted
        # The one clickable thing in this view (#176). The action is a
        # *name* the click resolves in `#build_actions`, which is what
        # keeps a mouse press and a scripted `todo-toggle:2` the same
        # code path -- and `#place_structured` is what makes the
        # rectangle it is hit-tested in the rectangle it is drawn in.
        # Only the box carries it, so a click in the sentence still
        # reaches whatever is under it.
        #
        # **This is what re-recorded twelve goldens**, and it is worth
        # knowing why rather than blaming drift. A *done* line draws its
        # box and its words in the same `Palette.muted`, so `#coalesce`
        # used to merge `[x] ` into the sentence after it and draw the
        # whole thing as one `draw_text`. `action` joins the merge key,
        # so it no longer can -- and `#measure_text` rounds to whole
        # pixels, which is `#coalesce`'s own stated reason for existing:
        # one string measured in two pieces is not the same width as
        # that string measured whole.
        #
        # Measured, not assumed: in `todotxt-view` exactly one row moved
        # -- the done one -- and every other row, and the tree, context
        # and footer regions, differ by 0 pixels. The open rows are
        # untouched because #173 made the box `marker` and the words
        # `text`, two roles, so they were already two spans. Before #173
        # both were `DARKGRAY` and this would have moved every row.
        toggle = toggle_index
        # A line that is not UTF-8 is no task (`Tasks.of_body`): its words
        # are drawn, with no box.
        if todo.text.valid_encoding?
          spans << StyledSpan.new(done ? "[x] " : "[ ] ", done ? muted : Palette.marker, size,
            action: toggle && toggle < MAX_TODO_TOGGLES ? App.todo_toggle_action(toggle) : nil)
        end
        # Not when the priority *is* a token of the sentence (#284). A
        # line `todo.sh` completed reads `x 2026-08-22 pri:A Email the
        # list`: the shard reports `priority == 'A'` and leaves `pri:A`
        # in `text` so the line round-trips, which drew here as
        # `[x] (A) pri:A Email the list` -- one priority, twice. The
        # `Placement` says which token carries it, and for `KeyValue`
        # the loop below is about to draw it.
        if (priority = todo.priority) && !todo.layout.priority_at.key_value?
          spans << StyledSpan.new("(#{priority}) ", done ? muted : Palette.strong, size)
        end
        rest = done ? muted : Palette.text
        # `TodoLine#text` keeps its +project/@context tokens in place
        # (see todotxt/src/todotxt.cr) and the parsed arrays are
        # an index into it, so membership -- not a bare leading
        # `+`/`@` -- is what makes a token a tag here. That is what
        # keeps "C++" and an email address out of the highlighted set
        # for free.
        #
        # `TaskList.tag_of_token` since #180, and it is the same test
        # this loop used to spell out inline: the aggregate resolves a
        # *click* on one of these tokens to the tag it names, and the
        # word that is drawn as a tag and the word that filters as one
        # have to be the same word.
        #
        # A `key:value` pair is the third coloured token (#284), on the
        # same rule: `#todo_pair_token?` asks `todo.pairs`, never the
        # shape, so `due:a:b` -- which the format does not read as a
        # pair -- draws as prose. `https://example.com` *was* a pair by
        # the spec's letter (`https` and `//example.com`, one colon
        # between) until #302: the shard stopped reporting a value
        # beginning `//` as a pair by default, because a URI authority is
        # not what anyone typing a URL into a sentence meant by it.
        # `#todo_pair_token?` still asks `todo.pairs` and nothing else, so
        # that token simply stops being a member and falls out of this
        # branch for free -- see #301 for the fourth branch that catches
        # it below instead.
        #
        # The colour is `Palette.code`, and the choice is a role, not a
        # hue. A pair is the part of the sentence written for a tool --
        # `due:2026-09-01` is read by a date picker, `rec:1m` by a
        # scheduler -- which is what inline `` `code` `` is in markdown:
        # a machine-shaped span inside prose, and `code` is the one code
        # role tuned to read *against* prose rather than inside a fence.
        # base16's own slot for "XML Attributes" and "Markup Link Url"
        # is `base09`, which names both things a pair can be, but burl
        # spent it on `code_string` -- a fence-internal role that is
        # `strong`'s maroon under `Theme::BURL`, so a `due:` would draw
        # in `(A)`'s colour on the same line and two claims would share
        # one ink.
        #
        # A bare `http`/`https` URL is the fourth (#301), and it draws as
        # a link rather than as prose -- the same `ExternalLinks` scanner
        # and the same `Palette.link` a markdown reading view uses for a
        # bare URL in a paragraph (`App#append_link`), so a task line and
        # a note body agree about what a URL looks like. `#todo_url_token`
        # asks the same question `#todo_pair_token?` does one level down
        # (does the *whole* token match, not some run inside it) so that
        # `see-https://x.test-for-details` -- a token that merely
        # contains a scheme -- draws as prose rather than as a link that
        # is not the token's own address.
        #
        # `link` and `action` are disjoint on a `StyledSpan` by
        # construction (see that record's own comment): the `[ ]` box
        # ahead of this loop carries `action`, this loop's tokens carry
        # `link`, and no span ever carries both. So the click this adds
        # cannot collide with the toggle #176 already wired up -- they
        # are different spans, hit-tested in the same pass
        # (`#body_interaction_at`), and `App#handle_click`'s own comment
        # already states there is no priority to settle between the two.
        #
        # Not on a done line. A completed task recedes *whole* (see this
        # class's header comment), and a clickable blue run inside an
        # otherwise-muted sentence would be exactly the loud exception
        # that rule exists to avoid -- so a finished task's URL is muted
        # prose like the rest of it, not a link nobody asked to keep
        # working.
        BodyDisplay.strip(todo.text).split(' ').each_with_index do |token, i|
          spans << StyledSpan.new(" ", rest, size) unless i.zero?
          tag = TaskList.tag_of_token(todo, token)
          url = done || !tag.nil? ? nil : todo_url_token(token)
          color = if done
                    rest
                  elsif tag.nil?
                    if todo_pair_token?(todo, token)
                      Palette.code
                    elsif url
                      Palette.link
                    else
                      rest
                    end
                  elsif tag.kind.project?
                    Palette.link
                  else
                    Palette.qualifier
                  end
          spans << StyledSpan.new(token, color, size, link: url)
        end
        spans
      end

      # Whether `token` is one of the line's `key:value` pairs -- equal
      # to `"#{key}:#{value}"` for some entry of `todo.pairs`, which is
      # membership rather than shape, exactly as `TaskList.tag_of_token`
      # decides a tag (#284).
      #
      # `pairs` is one value per key, the first, so a repeated key's
      # later token (`id:2` on a line that already said `id:1`) is not
      # a member and draws as prose. That is the index's own answer to
      # the same question -- the PAIRS row in the context panel lists
      # `id:1` alone -- and a view that coloured both would be claiming
      # a pair the panel does not show.
      private def todo_pair_token?(todo : Todotxt::TodoLine, token : String) : Bool
        key, sep, value = token.partition(':')
        !sep.empty? && !value.empty? && todo.pairs[key]? == value
      end

      # `token` as an `ExternalLinks::Ref`, or nil -- the same scanner
      # `App#append_link` (markdown) and `BodyTokens.with_link_tokens`
      # (source view) both defer to, asked here about one space-separated
      # word at a time rather than a whole line.
      #
      # `ExternalLinks.extract` is written against a full line and can
      # return a run that is *part* of what it was given -- trailing
      # punctuation trimmed, a wrapping `(...)` peeled off -- which is
      # right for prose and wrong for a single token that has already had
      # its own whitespace boundaries decided by `#todo_spans`' split.
      # Requiring the run to cover the token exactly (`start.zero?` and
      # `end_index == token.size`) is what keeps `(https://x.test)` -- a
      # token todo.txt's own grammar would never produce, since a `(` at
      # the front is a priority marker's job, but a body can still hold
      # one -- from drawing the parenthesis in `Palette.link` along with
      # the address.
      private def todo_url_token(token : String) : ExternalLinks::Ref?
        return nil unless token.includes?("://")
        ExternalLinks.extract(token).find { |ref| ref.start.zero? && ref.end_index == token.size }
      end

      # The buffer row holding the `index`-th task, or nil when there is
      # no such task -- the note is shorter than the view that named it,
      # which a stale scripted step or a note edited by the MCP server
      # under a running app can both produce.
      private def todo_row_at(index : Int32) : Int32?
        seen = 0
        @body_editor.line_count.times do |row|
          next if @body_editor.line(row).blank?
          return row if seen == index
          seen += 1
        end
        nil
      end

      # Tick, or un-tick, the `index`-th task of the note on screen
      # (#176). The whole of what a click on a `[ ]` does.
      #
      # ## It is a write, not a display state
      #
      # `Todotxt::TodoLine#toggled` produces the new line and the buffer
      # takes it, so what changes is the note's *text* -- `x 2026-08-23`
      # appears in front of the task, the editing view shows it, an
      # export has it, and another todo.txt tool reading the file agrees
      # with burl about which tasks are done. A `done` flag kept beside
      # the body would have been none of that.
      #
      # ## Two guards, and both of them are the same rule
      #
      # A named action must not be able to do what the gesture behind it
      # cannot -- `#build_actions`' "no back door", which
      # `#apply_spell_suggestion!` states as its own reason for gating
      # on the mode.
      #
      #   * **The format**, because this method's body spells a todo.txt
      #     line. A `todo-toggle:0` arriving here at a note of another
      #     format would rewrite its first non-blank line as a todo.txt
      #     task, which is a corruption no click can produce.
      #
      #     **Its premise moved, and the guard did not (#522).** It used
      #     to read "a `[ ]` is only drawn for a todotxt note", which
      #     stopped being true when #309 made an adopted markdown
      #     checkbox draw as a task -- box and all -- and stayed
      #     untouched for the two releases in between, because a guard
      #     that refuses is still correct when the thing it refuses has
      #     become reachable. What it was refusing then became a bug
      #     Paul reported: the box looked exactly like the clickable
      #     one beside it and nothing was behind it. So markdown now has
      #     an arm of its own above rather than a share of this one, and
      #     the reason written here is a fact about this **code** --
      #     what its body spells -- rather than about what the screen
      #     happens to draw.
      #   * **The editing view**, which is the ticket's own open
      #     question and the answer is *nothing happens*. The box is
      #     drawn by the structural producer and `#structured_body_lines`
      #     returns nil while `#editing_body?`, so with the caret in the
      #     body there is no box on screen, no span carrying an action,
      #     and a click at those pixels puts the caret between two
      #     characters of `x 2026-08-01` exactly as it always has. This
      #     line is what stops a *scripted* step reaching past that into
      #     a state the mouse cannot.
      #
      # ## Which line is the `index`-th task
      #
      # `Todotxt.parse` drops blank lines, so `index` counts non-blank
      # lines and not rows of the buffer -- the same walk, done again
      # here over the real buffer rather than over the display text
      # `#todotxt_lines` parsed. That is the ticket #42 split those two
      # methods live either side of: the view parses
      # `BodyDisplay.strip(source)` so a bound link's `::id` is not on
      # screen, and the edit happens in the buffer that still has it.
      # The two agree about *which* line because `BodyDisplay.strip`
      # rewrites lines without adding or removing any, and cannot turn a
      # non-blank line blank -- it only ever removes the `::id` from
      # inside a `[[Text::id]]`, which leaves the brackets and the text.
      #
      # ## Why it flushes rather than leaving it to the autosaver
      #
      # This edit happens in `Mode::Tree`, and `#sync_body_to_selection!`
      # deliberately only flushes a body the caret was in: "in `Tree`
      # mode the pane is a read-only view that cannot have diverged from
      # the database". Ticking a box is exactly what makes that sentence
      # stop being true for one frame, so the tick has to close the gap
      # itself -- otherwise clicking a box and then a tree row would
      # discard the write, silently, with the box drawn ticked right up
      # until the selection moved.
      def toggle_todo!(index : Int32) : Nil
        # The shown reference's arm (#442, #495): the same tick, on a line
        # of the aggregate, written where it lives through its address
        # rather than through a buffer. See `app_tasks.cr`.
        return toggle_virtual_task!(index) if @shown
        return if gesture_refused?("tick a task")
        # #522's arm. A markdown checkbox is a task in a different
        # grammar and the write is a different write, so it gets a
        # method rather than a share of the guard below -- see
        # `#toggle_markdown_task!` for what differs and why the box and
        # the text have to move together.
        #
        # Above that guard rather than inside it, on the `@shown` arm's
        # pattern directly overhead: which *kind* of task this index
        # names is settled first, and the todo.txt body below is then
        # written under one answer instead of three.
        return toggle_markdown_task!(index) if @body_format == Tasks::MARKDOWN_FORMAT
        return unless @body_format == "todotxt"
        return if editing_body?
        return unless @body_note_id

        row = todo_row_at(index)
        return unless row
        source = @body_editor.line(row)
        # No box is drawn on a damaged line, so no scripted step ticks one.
        return unless source.valid_encoding?
        # `Time.local`, not `Time.utc`: a task ticked at 11pm is done
        # today, in the timezone of the person who ticked it.
        #
        # `#completed`/`#reopened` and not a `copy_with` here -- the two
        # transitions set the layout as well as the fields, and doing it
        # by hand at a call site is how a completed line ends up spelled
        # `x (A) 2026-08-23 …`, which burl reads back perfectly and no
        # other todo.txt tool does. See those methods.
        today = TODAY_OVERRIDE || Time.local.to_s("%Y-%m-%d")
        task = Todotxt.parse_line(source)
        # The third guard, and the same rule as the two at the top of
        # this method (#296). A task the filter is hiding has no box on
        # screen, so no click can reach it and no *named action* may
        # either -- `todo-toggle:1` scripted at a note hiding its
        # completed tasks would otherwise re-open a line the person at
        # the keyboard cannot see, which is exactly the back door
        # `#build_actions` forbids.
        #
        # Here rather than beside the format guard because it needs the
        # parse: `#todo_row_at` answers *which* buffer row, and only
        # `Todotxt.parse_line` answers whether that row is done. The
        # filter hides done tasks and nothing else, so this is the whole
        # of the test.
        return if task.done && hide_completed_tasks?
        # ADR-0031's rule 1 -- **a line burl completes carries both
        # dates** -- and the one place its rule 3 has to be obeyed
        # exactly (#289).
        #
        # The date goes on *before* the transition, and before the write
        # below, because the write is what destroys the only evidence of
        # it. `Blocks#replace_all` re-mints a block's `stable_id` on
        # every text change, and ticking a box changes the text -- so
        # completing a task is the exact act that would make the uuid
        # say "created today" about a task from three weeks ago. It is
        # read here, at the last moment it still means anything.
        #
        # **Completion only, and reopening deliberately stamps
        # nothing.** The temptation is symmetry, and symmetry is wrong
        # here: a line burl completed already carries its creation date,
        # so `#reopened` gives back the line that was there byte for
        # byte and the cycle is an identity with no help. What a stamp
        # on reopen would do instead is invent a date for a *legacy*
        # line -- `x 2026-08-01 Buy milk` unticks to `2026-08-23 Buy
        # milk`, a task now claiming to have been created three weeks
        # after it was finished. Rule 1 asks for a date on a line that
        # is completed; nothing asks for one on a line that is not.
        toggled = TaskDates.tick(task, !task.done, today, todo_creation_date(row, today)).to_line
        return if toggled == source

        before = body_text
        replace_body_row!(row, toggled)
        after = body_text
        # A todotxt note has no rich spans of its own, but one switched
        # here from `richtext` keeps them (`#set_selected_format!`), and
        # a line getting eleven characters longer moves every offset
        # after it. Same call and same reason as `#replace_word!`'s.
        sync_rich_spans!(before, after)
        @body_autosaver.edited
        flush_body_or_defer!
      end

      # The creation date to give the task on buffer row *row*, falling
      # back to *today* (ADR-0031 rules 2 and 3, #289).
      #
      # The block id is the whole signal, and a *text* comparison is not
      # a substitute for it: `Blocks#replace_all` matches `current[i]`
      # against `wanted[i]` **by index**, so inserting one line at the
      # top of a forty-line note makes all forty indices mismatch while
      # every task on them is the same task. `TextEditor#line_id` is the
      # identity that survived the insert, and its `nil` is the answer
      # to rule 2 -- a line burl has never stored was never seen before,
      # so there is nothing to infer and the clock is exactly right.
      #
      # **`TODAY_OVERRIDE` wins over the inference**, which looks like
      # the harness reaching into the feature and is the same fact one
      # step along. The render harness seeds a fresh `.burl` per
      # scenario (`harness.sh`), so every block id in it is a `UUID.v7`
      # minted seconds ago and the date this would infer *is* the wall
      # clock, read through a uuid instead of from `Time.local`. Without
      # this line a committed `.rules` asserting a backfill would expire
      # at midnight -- exactly what `TODAY_OVERRIDE` exists to prevent,
      # and its own comment already says a real date in an expectation
      # file cannot stand. The cost is stated rather than hidden: under
      # the override the harness cannot see the inference at all, so the
      # thing that proves it is `backend/spec/task_dates_spec.cr`, which
      # is where a pure function of an id belongs anyway.
      private def todo_creation_date(row : Int32, today : String) : String
        return today if TODAY_OVERRIDE
        TaskDates.minted_on?(@body_editor.line_id(row)) || today
      end

      # Replace buffer row *row*, whose current text is *source*, with
      # *replacement*.
      #
      # `TextEditor` has no line-replace, so this is the idiom
      # `#replace_word!` and `#insert_link_at_caret!` already use: park
      # every cursor at the end of the run, delete backwards over it,
      # insert. Exactly `source.size` deletions from column
      # `source.size`, so the loop stops at column zero and can never
      # eat the newline above -- which would join this task onto the one
      # before it.
      #
      # A method since #289 gave it a second caller. It is deliberately
      # not a `TextEditor` primitive: every use of this idiom in burl
      # parks the carets somewhere the user is not, and each one is
      # gated on a modal or read-only state first for that reason
      # (`#toggle_todo!` and `#stamp_new_todos!` on `!editing_body?`,
      # `#commit_table_cell!` on the cell having the keyboard).
      # `move_to` collapses every cursor to one, clears the selection,
      # and pushes no undo snapshot, so there is no way back to the
      # carets it dissolved -- which is exactly why this must not become
      # something callable while somebody is typing.
      #
      # **One undo entry, since #79.** This was `move_to`, `source.size`
      # deletions and an `insert_text`, which is *two* entries -- the
      # deletions coalesce into one snapshot and `insert_text` always
      # pushes its own -- so a single ticked checkbox undid to the state
      # between them, which is the row with its whole line gone. Three
      # keystrokes reached it: tick in the structural view, `E` into the
      # editor, Ctrl-Z. `TextEditor#replace_line` is the primitive that
      # does it in one snapshot, and its comment carries the rest.
      private def replace_body_row!(row : Int32, replacement : String) : Nil
        @body_editor.replace_line(row, replacement)
      end

      # How many leading characters *a* and *b* share -- the column at
      # which one line became the other.
      private def common_prefix_size(a : String, b : String) : Int32
        limit = a.size < b.size ? a.size : b.size
        i = 0
        while i < limit && a[i] == b[i]
          i += 1
        end
        i
      end

      # Give every task this editing session *created* a creation date,
      # on the way out of the editor (ADR-0031 rule 2, #289).
      #
      # ## The gesture is leaving, and it had to be
      #
      # Not "as you type", and that is a constraint of today's
      # `TextEditor` rather than a preference. Writing eleven characters
      # into a row the user is not on means `#replace_body_row!` above,
      # and its comment says what that costs: `move_to` collapses every
      # cursor to one and clears the selection, `insert_text` applies at
      # *every* cursor rather than the named one, and undo cannot put
      # the carets back because `move_to` pushes no snapshot. A person
      # holding three carets in a note would lose two of them to a
      # background stamp, silently, mid-sentence. The primitive that
      # would make a live stamp safe -- a public line-write that
      # re-columns the carets around it, the way `#indent_lines` already
      # does internally -- is a real answer and is not this ticket's.
      #
      # Leaving is also the honest moment on its own terms. A half-typed
      # line is not yet a task anybody wrote; it becomes one when the
      # person stops writing it.
      #
      # ## `return if editing_body?` is the gate, and the mode moves
      # first
      #
      # The same line `#toggle_todo!` carries, for the same reason and
      # with one extra consequence. `#build_actions`' "no back door"
      # rule is that a named action must not do what the gesture behind
      # it cannot -- and here the gate is load-bearing beyond that,
      # because the paragraph above is a *safety* property and not a
      # policy one. So `#leave_body_editor!` sets `@mode` before calling
      # this rather than after: the gate is only true if the mode has
      # already left, and a gate that is decoration is worse than none.
      #
      # ## What it will not touch
      #
      #   * **A line that was already in the note when this buffer was
      #     loaded** -- `#body_row_added?` is false. ADR-0031's rule 3
      #     says a legacy line takes its date from the block's uuid
      #     "when it is edited", and this is deliberately still not the
      #     place that honours it: rule 4's boundary is that opening
      #     somebody else's todo.txt and editing one line must not date
      #     the other forty, and a stamp on every *edited* row is that
      #     failure one step removed. The backfill stays in
      #     `#toggle_todo!`, where the gesture is discrete, names one
      #     line, and is the one write that destroys the uuid it reads.
      #
      #     What did change here is only *which* lines count as added
      #     (#292). This asked `#line_id(row).nil?` and had #289's own
      #     debounce problem in it, from the other direction: a line
      #     typed at the top of a session comes back from the first
      #     autosave flush **with** an id (`BodyBlocks.flush!` writes
      #     them into the buffer), so whether a brand-new task got its
      #     creation date depended on whether the 1.5s timer fired
      #     before the user left. Pause to think mid-note and rule 2
      #     silently did not apply. `#body_row_added?` asks the entry
      #     snapshot instead, which no flush moves.
      #   * **A blank row**, which is not a task in any grammar.
      #   * **A line the stamp would change the meaning of** --
      #     `TaskDates.stamp` decides that, not this loop.
      #
      # A paste of forty lines into the editor *is* stamped, all forty
      # with today. That is the boundary rule 4 draws in the right
      # place rather than a hole in it: the whole-body replaces the ADR
      # excludes -- import, `burl_note_set_body`, a checkout -- reach
      # `Notes#set_body` and never come through a buffer at all, so no
      # call site here can see them. What is left is a person who put
      # forty task lines into a note just now, which is the thing rule 2
      # describes.
      private def stamp_new_todos! : Nil
        return unless @body_format == "todotxt"
        return if editing_body?
        return unless @body_note_id

        today = TODAY_OVERRIDE || Time.local.to_s("%Y-%m-%d")
        before = body_text
        # Where the caret was, and how far the stamp pushed it along its
        # own line. `#replace_body_row!` parks the carets to do its
        # work, so without this, leaving a note and coming straight back
        # into it would drop the caret at the end of whichever line was
        # stamped last -- a gesture that is supposed to be "save and
        # step out" would quietly move the place you were.
        caret = @body_editor.cursor
        shift = 0
        touched = false
        # Downwards, and the rows do not move under the walk: a creation
        # date carries no newline, so every replacement leaves the line
        # count and every other row's index exactly where it was.
        @body_editor.line_count.times do |row|
          next unless body_row_added?(row)
          source = @body_editor.line(row)
          # A line that is not UTF-8 is no task, and keeps its bytes.
          next if source.blank? || !source.valid_encoding?
          stamped = TaskDates.stamp(Todotxt.parse_line(source), today).to_line
          next if stamped == source
          replace_body_row!(row, stamped)
          # Only when the date went in *ahead* of the caret. The common
          # prefix is where the two lines part company, which is where
          # `#to_line` put the date -- after the indent, after a leading
          # priority -- so a caret out in the sentence moves with its
          # words and one sitting in the indent stays put rather than
          # being pushed into the middle of a date.
          if row == caret.row && caret.col >= common_prefix_size(source, stamped)
            shift = stamped.size - source.size
          end
          touched = true
        end
        return unless touched
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(caret.row, caret.col + shift))

        # Both for `#toggle_todo!`'s reasons one method up: a richtext
        # note switched to todotxt keeps its spans, and every line that
        # grew moved the offsets after it.
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
      end

      # `#todo_spans`, with each drawn character's source (#476) -- the
      # list, the matrix and the calendar all draw a task through this, so
      # a reading selection and a double-click land on the same characters
      # whichever view drew them. The checkbox is drawn, not written, so
      # it is left out: it has no source to stand on and would otherwise
      # match the first `[` in the line.
      private def todo_spans_with_source(todo : Todotxt::TodoLine, size : Int32,
                                         index : Int32, source : String) : Array(StyledSpan)
        spans = todo_spans(todo, size, index)
        if range = todo_source_ranges(source)[index]?
          attach_source(spans, (0...spans.size).reject { |i| spans[i].action }, range[0], range[1],
            todo_align_source(source))
        end
        spans
      end

      # `source` as a `SourceAlign::Source`, kept with the body it was
      # built for: the list, matrix and calendar align once per task, and
      # a fresh `Source` per task would re-read the whole body per task
      # (#574).
      @todo_align_source = SourceAlign::Source.new("")

      private def todo_align_source(source : String) : SourceAlign::Source
        return @todo_align_source if @todo_align_source.string.same?(source)
        @todo_align_source = SourceAlign::Source.new(source)
      end

      # The last `#todo_source_ranges` answer and the body it was for:
      # the matrix and calendar ask once per task, so without this a
      # note of n tasks re-scans its body n times per layout.
      @todo_ranges_source : String? = nil
      @todo_ranges = [] of {Int32, Int32}

      # The character range of every line `Todotxt.parse` keeps -- it
      # drops blank ones -- so the n-th task's range is the n-th entry
      # (#476).
      private def todo_source_ranges(source : String) : Array({Int32, Int32})
        return @todo_ranges if @todo_ranges_source.same?(source)
        ranges = [] of {Int32, Int32}
        at = 0
        source.split('\n').each do |line|
          ranges << {at, at + line.chomp('\r').size} unless line.blank?
          at += line.size + 1
        end
        @todo_ranges_source = source
        @todo_ranges = ranges
      end
    end
  end
end
