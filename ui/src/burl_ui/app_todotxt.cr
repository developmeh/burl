require "./app"
require "./app_structured_view"
require "burl-backend/burl"
require "./body_display"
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
      # **This view's six colours are deliberately not in `Palette`**,
      # and the reason is the same judgement #163 was about rather than
      # an exception to it.
      #
      # Every one of them collides with a text-palette value under
      # `Theme::BURL`: `TODO_TEXT` and `TODO_BOX` are `Palette.text`'s
      # `DARKGRAY`, `TODO_PRIORITY` is `strong`'s `MAROON`,
      # `TODO_PROJECT` is `code`'s `DARKGREEN`, `TODO_CONTEXT` is
      # `marker`'s `DARKBLUE`, and `TODO_DONE` is `code_comment`'s
      # `GRAY`. **None of those collisions is meant.** They are six more
      # reaches into raylib's small box of names, made here for how they
      # read against each other on a task line, with no reference to what
      # markdown or a code fence does. Recording that is the point;
      # renaming them to the roles they happen to match would assert a
      # relationship nobody has decided on, which is precisely the state
      # #163 existed to get out of.
      #
      # ## What a `@context` tag is, under named roles (#164's question,
      # answered)
      #
      # #163 left this open and handed it to #164 on the grounds that it
      # wanted all sixteen base16 slots in view. It has them now, and
      # the answer has two halves: what each of the six *is*, and why
      # that does not make them palette roles yet.
      #
      # Read as roles, with `palette.cr`'s mapping beside them:
      #
      #   * `TODO_TEXT` is `text` (base05). Not "the same colour as" --
      #     the same thing. It is body prose in a note that happens to
      #     be a task list.
      #   * `TODO_PRIORITY` is `strong` (base0A, "Markup Bold"). `(A)`
      #     is todo.txt's bold, and it is already `MAROON` for the same
      #     reason `**strong**` is.
      #   * `TODO_BOX` is `marker` (base0F). The `[ ]`/`[x]` is this
      #     format's structural punctuation exactly as a bullet is
      #     markdown's -- ink that says "this is the notation" rather
      #     than "this is what you wrote".
      #   * `TODO_DONE` is base03, "Comments, **Invisibles**" -- a
      #     completed line is the one thing here meant to recede, which
      #     is that slot's whole job. `Palette` spells base03
      #     `code_comment`, so taking it would need the role renamed to
      #     something both a fenced comment and a done task can honestly
      #     be, not this view borrowing that name.
      #   * `TODO_PROJECT` and `TODO_CONTEXT` are the interesting pair,
      #     and they are **cross-references**. A `+project` and a
      #     `@context` are burl's other linking device: a tag you would
      #     want to click to see every task carrying it, which is what a
      #     `[[wiki link]]` is. base08's own words cover both readings
      #     ("XML Tags", "Markup Link Text") and `palette.cr` maps
      #     `link` there.
      #
      # **And that last line is where it stops.** Both would be `link`,
      # one colour where this view currently draws two, so `+home` and
      # `@home` would stop being distinguishable by hue -- a real
      # distinction traded away to make the mapping close. The
      # alternative is a slot each, and there is not one to give:
      # `palette.cr`'s mapping spends all eight of base16's accents on
      # markdown's eight inks, exactly, with none spare. A todo.txt tag
      # vocabulary is a ninth and tenth ink, and base16 does not have a
      # ninth accent.
      #
      # So the decision is: **the six stay here, named as they are, and
      # a themed todo.txt view waits for a format with room for it** --
      # base24 (which is base16 plus eight, and which
      # `tinted-theming/schemes` already carries) or a burl-specific
      # extension past sixteen. That is a *format* choice, and #166 is
      # where it should be made rather than here: an editor is the thing
      # that would have to show the extra slots, so it is the thing that
      # discovers whether they earn their place.
      #
      # Four of the six could not move today in any case. `TODO_BOX`,
      # `TODO_PROJECT` and `TODO_CONTEXT` would each change colour under
      # burl's own scheme -- `DARKGRAY` to `DARKBLUE`, `DARKGREEN` and
      # `DARKBLUE` to `BLUE` -- and `TODO_DONE` needs a role renamed.
      # #164's hard constraint is that the default does not move, so
      # this could not have shipped with it even if the format had room.
      # Filed as #173 rather than left here as a paragraph.
      TODO_TEXT     = Raylib::DARKGRAY
      # A completed task stays legible but recedes -- the todo.txt
      # equivalent of a strikethrough, which no font face can draw --
      # a strike is a rule over the glyphs, not a weight.
      #
      # Ticket #86 gave markdown a real one (`StyledSpan#strike`), so
      # this line *could* have it now and deliberately does not: a whole
      # dimmed line already reads as done, and striking it as well would
      # say the same thing twice. Recorded because "todo.txt has no
      # strikethrough" stopped being a limitation and became a choice.
      TODO_DONE     = Raylib::GRAY
      TODO_BOX      = Raylib::DARKGRAY
      TODO_PRIORITY = Raylib::MAROON
      TODO_PROJECT  = Raylib::DARKGREEN
      TODO_CONTEXT  = Raylib::DARKBLUE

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
        spans << StyledSpan.new(done ? "[x] " : "[ ] ", done ? TODO_DONE : TODO_BOX, size)
        if priority = todo.priority
          spans << StyledSpan.new("(#{priority}) ", done ? TODO_DONE : TODO_PRIORITY, size)
        end
        rest = done ? TODO_DONE : TODO_TEXT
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
                    TODO_PROJECT
                  else
                    TODO_CONTEXT
                  end
          spans << StyledSpan.new(token, color, size)
        end
        spans
      end
    end
  end
end
