require "./app"
require "./app_structured_view"
require "burl-backend/burl"
require "./body_display"
require "./palette"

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
          spans = [] of StyledSpan
          # A completed task recedes *whole* -- see this class's header
          # for why, and for what each of these six roles is.
          #
          # Read from `Palette` per span rather than hoisted into six
          # locals, which is the rule the whole file follows now that
          # the palette is methods over `@@current`: a role is read
          # where it is drawn, every frame. `Palette.muted` and friends
          # are a class-variable read plus a four-byte struct, and the
          # `draw_text` that consumes them is four orders of magnitude
          # dearer (`palette.cr` says so where it declines to cache
          # them).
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
          todo.text.split(' ').each_with_index do |token, i|
            spans << StyledSpan.new(" ", rest, size) unless i.zero?
            color = if done
                      rest
                    elsif token.starts_with?('+') && todo.projects.includes?(token[1..])
                      Palette.link
                    elsif token.starts_with?('@') && todo.contexts.includes?(token[1..])
                      Palette.qualifier
                    else
                      rest
                    end
            spans << StyledSpan.new(token, color, size)
          end
          append_wrapped(lines, spans, 0)
        end
        lines
      end
    end
  end
end
