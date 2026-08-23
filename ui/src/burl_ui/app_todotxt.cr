require "./app"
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
    # #175 moved it one shard down to
    # `backend/src/burl/todotxt.cr` -- a cross-note task reader (#179)
    # and `burl-mcp`'s task tools (#181) need it too, and `ui/` already
    # depends on `burl-backend`. `Burl::UI` sits inside `Burl`, so the
    # unqualified `Todotxt.parse` below still resolves, now to
    # `Burl::Todotxt`.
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
        Todotxt.parse(BodyDisplay.strip(source)).each do |todo|
          append_wrapped(lines, todo_spans(todo, size), 0)
        end
        lines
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
      private def todo_spans(todo : Todotxt::TodoLine, size : Int32) : Array(StyledSpan)
        spans = [] of StyledSpan
        # A completed task recedes *whole*: its priority and its tags
        # dim along with its text rather than staying bright inside a
        # greyed-out line. Looked at rather than reasoned about -- the
        # first recorded golden kept "@errands" bright blue on a done
        # line, and the finished task was the loudest thing in the
        # pane.
        done = todo.done
        muted = Palette.muted
        spans << StyledSpan.new(done ? "[x] " : "[ ] ", done ? muted : Palette.marker, size)
        if priority = todo.priority
          spans << StyledSpan.new("(#{priority}) ", done ? muted : Palette.strong, size)
        end
        rest = done ? muted : Palette.text
        # `TodoLine#text` keeps its +project/@context tokens in place
        # (see backend/src/burl/todotxt.cr) and the parsed arrays are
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
        BodyDisplay.strip(todo.text).split(' ').each_with_index do |token, i|
          spans << StyledSpan.new(" ", rest, size) unless i.zero?
          tag = TaskList.tag_of_token(todo, token)
          color = if done || tag.nil?
                    rest
                  elsif tag.kind.project?
                    Palette.link
                  else
                    Palette.qualifier
                  end
          spans << StyledSpan.new(token, color, size)
        end
        spans
      end
    end
  end
end
