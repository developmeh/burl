module Burl
  # A parser *and writer* for one line of
  # [todo.txt](https://github.com/todotxt/todo.txt), the plain-text task
  # format.
  #
  # Hand-rolled, with no dependency at all — the deliberate exception to
  # this project's "use the real library" rule that `ui/…/markdown.cr`
  # follows to the letter. The justification is the grammar itself:
  # todo.txt is one flat line format with four optional, order-fixed
  # prefixes and two kinds of whitespace-delimited tag token. It has no
  # nesting, no recursion, no escaping, and no ambiguity — the whole
  # specification fits on one page. There is also no Crystal shard for
  # it to vendor. Reimplementing CommonMark would be a lapse;
  # reimplementing this is a hundred lines.
  #
  # ## Why it lives in `backend/`
  #
  # It was `ui/src/burl_ui/todotxt.cr` until ticket #175. It is pure
  # Crystal with no raylib in it, and the readers that need it are not
  # all in the UI: a cross-note task reader (#179) and `burl-mcp`'s task
  # tools (#181) both live down here, and `ui/shard.yml` already depends
  # on `burl-backend`, so moving it down reaches both with no new shard.
  # #152's carve-out — "pure, but not widget-shaped", so *not* part of
  # the `raylib-widgets` move — stays exactly right, and this does not
  # reopen it: `backend/` is a different destination and the reason for
  # coming here is reach rather than shape.
  #
  # #175 justified that by saying the design doc "already assigns
  # `rich_text.cr`" the same destination. It does not, quite, and the
  # difference is worth keeping straight: the doc's answer for the
  # rich-text rule is **a zero-dep shard both `ui/` and `backend/`
  # depend on**, because `RichText` and `RichSpans` are a duplication to
  # delete. Nothing here is duplicated anywhere — there is one todo.txt
  # parser and `ui/` can simply depend on it — so a third shard would
  # buy nothing that this move does not.
  #
  # ## The writer's contract: a line burl did not change comes back
  # byte-identical
  #
  # `TodoLine#to_line` is not a pretty-printer. todo.txt is a format many
  # other tools write, and a burl that silently reformats somebody's file
  # because it touched an unrelated line of it is worse than a burl that
  # cannot edit the file at all. So the invariant this module owes its
  # callers is
  #
  #     Todotxt.parse_line(s).to_line == s
  #
  # for *every* string, asserted over a corpus in
  # `spec/todotxt_spec.cr` rather than over a handful of examples. Three
  # things fall out of that, and each one is why some part of this file
  # looks heavier than the format does:
  #
  # 1. **Whitespace between fields is not canonical in the wild.** Tabs,
  #    doubled spaces, an indented line, a trailing space — real files
  #    have all of them and none of them mean anything. They are
  #    captured verbatim in `Layout` rather than normalised on the way
  #    out.
  # 2. **A completed line's priority sits in either of two places.**
  #    `todo.sh` rewrites `(A)` to a `pri:A` pair when it completes a
  #    task; other tools leave `x 2026-08-10 (A) …` alone; and some
  #    write `x (A) 2026-08-10 …`. The parser has accepted both
  #    positions for a while, which means the position is information
  #    the record has to carry — `Layout#priority_after_dates`.
  # 3. **Unknown `key:value` pairs have to survive.** They do, for free,
  #    because this module does not lift them out of `text` in the first
  #    place. See `TodoLine`.
  module Todotxt
    # Where the whitespace went, and where the priority was.
    #
    # Everything in here is presentation: two lines that differ only in
    # their `Layout` describe the same task. It is separate from
    # `TodoLine`'s own fields so that the eight things a caller actually
    # cares about are not buried among six things only the writer reads,
    # and it defaults to the shape a hand-built line wants — single
    # spaces, no indent, priority in front — so constructing a
    # `TodoLine` from scratch never has to mention it.
    #
    # Each `after_*` is the run of whitespace that followed *that* token,
    # keyed by which token it followed rather than by position. That
    # matters for the callers this exists for: #176 marks a task done by
    # setting `done` and `completion_date`, which inserts two tokens at
    # the front, and a positional list of gaps would smear every
    # remaining space one slot to the left.
    record Layout,
      indent : String = "",
      after_marker : String = " ",
      after_priority : String = " ",
      after_completion_date : String = " ",
      after_creation_date : String = " ",
      trailing : String = "",
      priority_after_dates : Bool = false

    # One parsed line.
    #
    # `text` **keeps** its `+project`/`@context` tokens in place rather
    # than stripping them out. They are part of the sentence, not
    # metadata bolted onto the end of it — todo.txt's own canonical
    # example, "(A) Call Mom @Phone +Family", becomes the useless "Call
    # Mom" if they are removed, and a renderer that wants to highlight a
    # token in place needs to know where in the line it sat. `projects`
    # and `contexts` are therefore an index into `text`, not a partition
    # of it.
    #
    # **`due` is a third index into `text`, on the same terms**, and that
    # is the more interesting choice. The tempting alternative is to lift
    # `due:2026-09-01` out of the sentence into a typed field and have
    # the writer put it back — but *back where?* The format says
    # key/value pairs live at the end of the line and real files put them
    # wherever the tool that wrote them felt like, so re-emitting means
    # either remembering the offset (the index, with extra steps) or
    # moving somebody's token. Leaving it in place also settles the
    # unknown-key question by construction: `t:`, `rec:`, `pri:`, `id:`
    # and whatever a tool nobody has heard of writes are not modelled,
    # not extracted, and therefore cannot be dropped. `due` is the one
    # key burl reads; it is not the one key burl owns.
    #
    # A caller wanting a `Time` out of any of the three date fields calls
    # `Todotxt.parse_date`. They are `String?` here because that is what
    # losslessness requires: `2026-13-45` is a well-formed todo.txt date
    # token and not a well-formed date, and a `Time` cannot hold it or
    # remember that the file said it.
    #
    # `completion_date` is only meaningful on a done line, and `to_line`
    # will not write one without the `x ` marker that makes it readable
    # back — un-completing a task means clearing both, which is what #176
    # does.
    record TodoLine,
      done : Bool,
      priority : Char?,
      completion_date : String?,
      creation_date : String?,
      due : String?,
      text : String,
      projects : Array(String),
      contexts : Array(String),
      layout : Layout = Layout.new do
      # This line, as it would appear in a file — byte-identical to the
      # string it was parsed from if nothing has been changed since.
      #
      # Structural tokens are emitted in the format's fixed order, each
      # followed by the whitespace run that followed it in the original.
      # The one adjustment is the last one: its gap is dropped when there
      # is no `text` for it to separate from anything, so a hand-built
      # `TodoLine` with an empty body does not acquire a trailing space.
      # On a parsed line that is a no-op — a prefix token that ran to the
      # end of the line captured an empty gap already.
      #
      # **And the mirror of it, which #178 found by running the corpus
      # through an edit rather than by reading this method.** That same
      # prefix token captured an *empty* gap, so the moment something
      # gives the line a body — `with_due` on `"x 2026-08-10"`, which is
      # a real line in a real file — the two get emitted with nothing
      # between them and `"x 2026-08-10due:2026-09-01"` reads back as a
      # task about a word. So the last gap is forced to a single space
      # when there is text for it to separate. That is provably a no-op
      # on every parsed line: `DONE_MARKER` and `PRIORITY` capture
      # `(\s+)`, and the only pattern that can capture an empty gap at
      # all is `LEADING_DATE`'s `(\s+|\z)` — whose `\z` arm means there
      # was nothing after it, i.e. exactly the case above where the gap
      # is dropped instead.
      #
      # ## What it cannot round-trip
      #
      # Only records the format itself cannot express. A done line whose
      # `completion_date` is nil but whose `creation_date` is set writes
      # its one date in the completion slot, because that is where the
      # format's first date is; reading it back moves the value to
      # `completion_date`. Nothing that parsing produced can be in that
      # state — it is reachable only by constructing one by hand.
      # This task, marked done on `on` (a `YYYY-MM-DD` string).
      #
      # **Not `copy_with(done: true, completion_date: on)`**, and the
      # difference is an interop bug rather than a tidiness one.
      #
      # The format's rule for a completed task is that the completion
      # date appears *directly* after the `x`. But `layout
      # .priority_after_dates` records where the priority sat on the
      # line as it was read, and on an open `(A) Call Mom` it sat first
      # -- correctly, because there were no dates for it to follow. Flip
      # `done` alone and `#to_line` faithfully writes
      # `x (A) 2026-08-23 Call Mom`, which is a form neither the spec nor
      # any common tool produces: a reader looking for a date directly
      # after the `x` does not find one, swallows `(A) 2026-08-23` into
      # the task text, and loses the completion date without saying so.
      #
      # It is invisible from inside burl, which is what makes it worth a
      # method. `.parse_line` deliberately accepts a done line's priority
      # in *either* position, so burl reads its own malformed output back
      # perfectly and the byte-identical round trip still holds.
      #
      # Hence the split this pair exists to draw: **round-tripping must
      # preserve even non-conforming input verbatim, but a transition
      # must emit conforming output.** Reordering inside `#to_line`
      # would fix the transition and break the round trip on a file that
      # genuinely contains `x (A) 2026-08-23 foo`, which is exactly the
      # damage #175 was written to prevent.
      #
      # A task that is already done is returned unchanged, so completing
      # twice does not restamp a date set a week ago.
      def completed(on : String) : TodoLine
        return self if done
        copy_with(
          done: true,
          completion_date: on,
          # The priority can no longer precede the completion date, so
          # it goes after the dates -- `x 2026-08-23 (A) Call Mom`, the
          # placement `todo.sh` and topydo both read.
          layout: priority ? layout.copy_with(priority_after_dates: true) : layout,
        )
      end

      # This task, reopened.
      #
      # Clears the marker and the completion date **together**: `#to_line`
      # refuses to write a completion date onto a line whose `done` is
      # false, because the format is positional and it would read back as
      # the line's *creation* date -- a silent corruption rather than a
      # formatting difference.
      #
      # `priority_after_dates` goes back to false **always**, and that is
      # a correctness requirement rather than a spelling preference:
      # **an open line has no after-the-dates slot at all.**
      #
      # This condition was `creation_date ? layout : …` — keep the flag
      # when a date is left for the priority to follow — and that reads
      # as the careful answer while being the one that loses data.
      # Reopening `x 2026-08-22 2026-08-01 (B) Deep clean` with it writes
      # `2026-08-01 (B) Deep clean`, and `.parse_line` reads that back as
      # a task with **no priority** whose text begins "(B)": the format's
      # only slot for a priority is in front, `#parse_line` looks for one
      # after the dates on a *done* line only, and the `(B)` is demoted
      # from a field to four characters of sentence. Silent, and the same
      # class of loss as the malformed completion this pair was written
      # to prevent, pointed the other way.
      #
      # It is invisible to a round-trip check, which is why it survived
      # one: `#to_line` of the reparsed record equals the string it was
      # given, because the record genuinely *is* now a task called
      # "(B) Deep clean". Only an assertion about `priority` sees it, and
      # `#reopened`'s specs have one.
      #
      # Nothing is given up by clearing it unconditionally. The reason it
      # was made conditional — "so a complete / reopen pair returns the
      # line it started from" — is served by clearing it and broken by
      # keeping it: `(A) 2026-08-01 Call Mom` completes to
      # `x 2026-08-23 2026-08-01 (A) Call Mom`, and only `false` brings
      # the priority back to the front where the open line had it. That
      # is checked over every open line in the corpus.
      def reopened : TodoLine
        return self unless done
        copy_with(
          done: false,
          completion_date: nil,
          layout: layout.copy_with(priority_after_dates: false),
        )
      end

      def to_line : String
        parts = [] of {String, String}
        parts << {"x", layout.after_marker} if done
        if pri = priority
          parts << {"(#{pri})", layout.after_priority} unless layout.priority_after_dates
        end
        if done && (completed = completion_date)
          parts << {completed, layout.after_completion_date}
        end
        if created = creation_date
          parts << {created, layout.after_creation_date}
        end
        if pri = priority
          parts << {"(#{pri})", layout.after_priority} if layout.priority_after_dates
        end

        String.build do |io|
          io << layout.indent
          parts.each_with_index do |part, i|
            io << part[0]
            last = i == parts.size - 1
            next if text.empty? && last
            gap = part[1]
            gap = " " if last && gap.empty?
            io << gap
          end
          io << text << layout.trailing
        end
      end

      # --- the edit path (ticket #178) ------------------------------------
      #
      # #175 stopped short of these deliberately: it made the record
      # writable and left the *token* edits to the first caller that
      # needed one, so the shape of "set a due date" would be decided by
      # something with a user in front of it rather than guessed. The
      # CONTEXT column's TODO section (#178) is that caller;
      # `burl-mcp`'s task tools (#181) are the second, which is why
      # these live here beside the parser rather than in `ui/`.
      #
      # Three of the four are **text-token rewrites**, and that follows
      # directly from the representation this record chose: `due`,
      # `projects` and `contexts` are indices into `text`, not fields
      # lifted out of it, so changing one means changing the sentence.
      # The alternative — a typed field the writer re-emits — is exactly
      # what the comment above rejects, because re-emitting has to
      # decide *where*, and the file already decided.
      #
      # Each returns a new record with `text` and the affected index
      # rebuilt together (`#with_text`), so the two cannot disagree.
      # Nothing here touches `Layout`: the structural whitespace a file
      # had is not this edit's business, and `#to_line` still writes back
      # every gap it captured.

      # This line with `priority` set, or cleared with `nil`.
      #
      # A named method rather than a bare `copy_with` at the call sites
      # because it is the one of the four that *is* a bare `copy_with` —
      # the priority is a real field, not a token in the sentence — and a
      # caller should not have to know which of the four is which. It is
      # also where the format's own rule lives: a priority is a single
      # *uppercase* letter (`PRIORITY`), so a lowercase one is upcased
      # rather than written out as something the parser would read back
      # as ordinary text.
      def with_priority(priority : Char?) : TodoLine
        copy_with(priority: priority.try(&.upcase))
      end

      # This line with `due:value`, or with its due token removed when
      # `value` is nil.
      #
      # The value is written **verbatim** and is not required to be a
      # date, for the same reason `due` is a `String?` in the first
      # place: `due:tomorrow` is in files people keep, and a setter that
      # accepted only a `Time` could not express half of what the reader
      # already reads.
      #
      # Where it lands: in place when the line already had one — which is
      # the whole point of the index representation, the token stays in
      # the sentence where the file put it — and appended to the end of
      # `text` when it did not, which is where the format says key/value
      # pairs go.
      def with_due(value : String?) : TodoLine
        with_text(Todotxt.rewrite_token(text, DUE, value.try { |v| "due:#{v}" }))
      end

      # This line's **first** `+project` replaced, or removed with `nil`.
      #
      # First, not all, and that is the deliberate half. A task may carry
      # several projects, and this is the setter behind a control that
      # names one — the CONTEXT column's `PROJECT [ +Family ▾ ]` row.
      # Replacing the first in place and leaving any others alone keeps
      # the edit the same size as the gesture: editing the *set* is a
      # different control, and one that silently dropped a line's second
      # project would be losing text the user can see.
      def with_project(name : String?) : TodoLine
        with_text(Todotxt.rewrite_token(text, PROJECT, name.try { |n| "+#{n}" }))
      end

      # This line's first `@context`, on exactly the terms above.
      def with_context(name : String?) : TodoLine
        with_text(Todotxt.rewrite_token(text, CONTEXT, name.try { |n| "@#{n}" }))
      end

      # This line with a different sentence, and the three indices into
      # it rebuilt from that sentence.
      #
      # The one write path all three token edits share, so that "text and
      # its indices agree" is a property of a single method rather than a
      # discipline three of them have to keep. Public because it is also
      # what a caller rewriting the prose itself wants: #176's completion
      # toggle does not need it, a task rename does.
      def with_text(new_text : String) : TodoLine
        copy_with(
          text: new_text,
          due: new_text.match(DUE).try(&.[1]),
          projects: Todotxt.tags(new_text, PROJECT),
          contexts: Todotxt.tags(new_text, CONTEXT))
      end
    end

    # `x` followed by a space, at the very start of the line, and only
    # there. Per the format, "xylophone lesson" is an ordinary task and a
    # bare "x" with nothing after it is too — the space is load-bearing,
    # and it is captured because the writer has to put the same one back.
    DONE_MARKER = /\Ax(\s+)/

    # A single uppercase letter in parentheses, followed by whitespace.
    # Uppercase only: the format is explicit that "(a)" is not a
    # priority, and treating it as one would silently eat a real word.
    PRIORITY = /\A\(([A-Z])\)(\s+)/

    # A leading `YYYY-MM-DD`. Dates are positional, not labelled: a done
    # line carries completion-then-creation, an open line carries at most
    # creation. Shape only — this deliberately matches `2026-13-45`,
    # which is a date token that is not a date. Rejecting it here would
    # move it into `text` and change what the line *says*; leaving it
    # keeps the file's own structure and lets `Todotxt.parse_date` be the
    # one place that has an opinion about whether the value is real.
    LEADING_DATE = /\A(\d{4}-\d{2}-\d{2})(\s+|\z)/

    # A whitespace-delimited token whose first character is `+` (project)
    # or `@` (context) and which has at least one more character after
    # it. Anchored on a word start so an email address (`a@b.com`) or a
    # `C++` do not register as tags — the format's own rule.
    PROJECT = /(?:\A|\s)\+(\S+)/
    CONTEXT = /(?:\A|\s)@(\S+)/

    # The one key/value extension burl models. Same word-start anchoring
    # as the tags, so `overdue:soon` is a word and not a due date.
    DUE = /(?:\A|\s)due:(\S+)/

    # Parses one line. Never raises and never returns nil: every string
    # is a valid todo.txt line, including an empty one, which is simply a
    # task with no text.
    def self.parse_line(line : String) : TodoLine
      # Peeled off first and kept verbatim rather than stripped, so that
      # whatever `String#lstrip`/`#rstrip` consider whitespace comes back
      # exactly — including anything Unicode that the regexes' `\s` would
      # not have matched anyway.
      body = line.lstrip
      indent = line[0, line.size - body.size]
      rest = body.rstrip
      trailing = body[rest.size..]

      done = false
      after_marker = " "
      if match = rest.match(DONE_MARKER)
        done = true
        after_marker = match[1]
        rest = rest[match[0].size..]
      end

      priority = nil
      after_priority = " "
      priority_after_dates = false
      if match = rest.match(PRIORITY)
        priority = match[1][0]
        after_priority = match[2]
        rest = rest[match[0].size..]
      end

      # Positional: the first date on a done line is the completion date
      # and the second is the creation date; an open line has at most a
      # creation date. A third leading date would be part of the task
      # text, so stop rather than eat it.
      completion_date = nil
      creation_date = nil
      after_completion_date = " "
      after_creation_date = " "
      if done
        if match = rest.match(LEADING_DATE)
          completion_date = match[1]
          after_completion_date = match[2]
          rest = rest[match[0].size..]
        end
      end
      if match = rest.match(LEADING_DATE)
        creation_date = match[1]
        after_creation_date = match[2]
        rest = rest[match[0].size..]
      end

      # A completed line may carry its priority *after* the dates rather
      # than before them. The format says a completed task's priority is
      # optional and tools disagree on where to keep it (todo.sh moves it
      # to a `pri:A` key/value pair, others leave `x 2026-08-10 (A) …` in
      # place), so accept both positions instead of silently leaving
      # "(A)" glued to the front of `text` for files another tool wrote.
      # Only on a done line, and only if a priority was not already
      # found: `(A) 2026-08-01 (B) thing` is one A-priority task about
      # "(B) thing", not a re-prioritised one.
      #
      # Which of the two it was is recorded, because the writer has to
      # put it back where the file had it.
      if done && priority.nil? && (match = rest.match(PRIORITY))
        priority = match[1][0]
        after_priority = match[2]
        priority_after_dates = true
        rest = rest[match[0].size..]
      end

      text = rest
      TodoLine.new(
        done: done,
        priority: priority,
        completion_date: completion_date,
        creation_date: creation_date,
        due: text.match(DUE).try(&.[1]),
        text: text,
        projects: tags(text, PROJECT),
        contexts: tags(text, CONTEXT),
        layout: Layout.new(
          indent: indent,
          after_marker: after_marker,
          after_priority: after_priority,
          after_completion_date: after_completion_date,
          after_creation_date: after_creation_date,
          trailing: trailing,
          priority_after_dates: priority_after_dates,
        ),
      )
    end

    # Every line of `source`, blank lines dropped — a whole todo.txt note
    # body. Blank lines carry no task and a renderer showing an empty row
    # for each one would be showing noise.
    #
    # Note that this is therefore *not* the lossless half: `parse` throws
    # away which lines were blank, so rebuilding a file from it is not
    # the round-trip `TodoLine#to_line` promises. Anything writing a body
    # back edits the line it means to edit and leaves the rest of the
    # string alone.
    def self.parse(source : String) : Array(TodoLine)
      source.lines.reject(&.blank?).map { |line| parse_line(line) }
    end

    # A `YYYY-MM-DD` field as a `Time`, or nil if the file's value is not
    # one. The nil case is real rather than defensive: `LEADING_DATE` and
    # `DUE` match token shapes, and `2026-13-45` and `due:tomorrow` both
    # occur in files people actually keep.
    def self.parse_date(value : String?) : Time?
      return nil unless value
      return nil unless match = value.match(/\A(\d{4})-(\d{2})-(\d{2})\z/)
      Time.utc(match[1].to_i, match[2].to_i, match[3].to_i)
    rescue ArgumentError
      # `Time.utc` is the calendar check the regex cannot be: month 13
      # and February 30th both get this far and neither is a day.
      nil
    end

    # Replace the first token `pattern` matches in `text` with
    # `replacement`, remove it when `replacement` is nil, or append it
    # when the line has no such token yet (ticket #178).
    #
    # One function for all three tag patterns, because all three of them
    # open with the same `(?:\A|\s)` word-start anchor and that anchor is
    # what makes removal safe: `match[0]` therefore carries the
    # *separator* as well as the token, so taking the whole match out
    # takes one space with it and never leaves a double gap where a tag
    # used to be. A rewriter that matched only the token would leave
    # `Call Mom  @Phone` behind, which is a formatting change to a line
    # the user only asked to retag — and this module's whole contract is
    # that it does not do that.
    #
    # Deliberately *first* rather than all: see `TodoLine#with_project`
    # for why the control this exists for names one tag and not a set.
    def self.rewrite_token(text : String, pattern : Regex,
                           replacement : String?) : String
      unless match = text.match(pattern)
        return text if replacement.nil?
        return replacement if text.empty?
        return "#{text} #{replacement}"
      end
      whole = match[0]
      start = text.index(whole).not_nil!
      finish = start + whole.size
      # The whitespace the anchor consumed, empty only when the token was
      # at the very start of the sentence.
      lead = whole[0, whole.size - whole.lstrip.size]
      if replacement
        "#{text[0...start]}#{lead}#{replacement}#{text[finish..]}"
      else
        rest = text[finish..]
        # A token at position 0 had no leading separator to take with it,
        # so its *trailing* one is the one that would be orphaned.
        rest = rest.lstrip if lead.empty?
        "#{text[0...start]}#{rest}"
      end
    end

    # Deduplicated, in first-appearance order: "+home +home" is one
    # project, and a renderer listing the line's projects should not show
    # it twice.
    #
    # Not `private` since #178: `TodoLine#with_text` rebuilds the two tag
    # indices after a rewrite and this is the function that built them in
    # the first place. A second copy inside the record would be two
    # answers to "what are this line's projects", which is the one thing
    # the record must not have.
    def self.tags(text : String, pattern : Regex) : Array(String)
      found = [] of String
      text.scan(pattern) do |match|
        tag = match[1]
        found << tag unless found.includes?(tag)
      end
      found
    end
  end
end
