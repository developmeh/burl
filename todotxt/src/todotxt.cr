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
# ## Why it is its own shard
#
# It was `ui/src/burl_ui/todotxt.cr`, then `backend/src/burl/todotxt.cr`
# (#175), and each move was made for *reach*: the readers that needed
# it kept turning out to live somewhere the previous home could not be
# seen from. #280 stops chasing that. There is nothing burl-specific in
# this file — no note, no database, no raylib — and the thing every
# previous home had in common is that it was a place burl happened to
# keep code.
#
# So: the `raylib-widgets` conclusion, one layer down. Zero shard
# dependencies, plain Crystal over plain records, `crystal spec` with
# no display and no link step. `backend/` depends on it by path and
# `ui/` reaches it transitively, which is the same graph #175 built,
# arrived at by naming the library rather than by picking a floor for
# it.
#
# The other half of the argument is that this is a *format*, not a
# helper. todo.txt is written by todo.sh, topydo, simpletask, sleek and
# a dozen phone apps; a Crystal program that wants to read one of their
# files should not have to vendor a note-taking application to do it.
# There is still no other Crystal shard for it — checked against
# shardbox and crystalshards, which turn up a Kemal demo app and a
# compile-time `TODO` macro and nothing that parses a line.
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
# 2. **A completed line's priority sits in any of three places.**
#    `todo.sh` rewrites `(A)` to a `pri:A` pair when it completes a
#    task; other tools leave `x 2026-08-10 (A) …` alone; and some
#    write `x (A) 2026-08-10 …`. All three are read, which means the
#    position is information the record has to carry —
#    `Layout#priority_at`, a `Placement`.
#
#    The third of those is why that field is an enum and not the
#    boolean it was until #281. `pri:A` lives *inside* `text`, so a
#    record that reported `priority == 'A'` and also let `#to_line`
#    emit `(A)` would write the priority twice and stop round-tripping
#    the file it came from. `Placement::KeyValue` is how the writer
#    knows the sentence is already carrying it.
# 3. **Unknown `key:value` pairs have to survive.** They do, for free,
#    because this module does not lift them out of `text` in the first
#    place — `#pairs` is an index into the sentence on exactly the
#    terms `projects` and `contexts` are. See `TodoLine`.
module Todotxt
  # Where a line keeps its priority.
  #
  # A priority is one field with three spellings, and which one a file
  # used is not a formatting detail the writer may choose for itself:
  # two of the three put the token somewhere `#to_line` has to *not*
  # write it again. Hence an enum on `Layout` rather than a flag, and
  # hence the rule that reading accepts all three while a transition
  # emits one.
  enum Placement
    # `(A) Call Mom` — the format's own slot, and the only legal one on
    # an open task. The default, because it is what a line built from
    # scratch wants.
    Leading

    # `x 2026-08-22 (A) Email the list` — after the dates on a
    # completed task. Not in the specification, which says a completed
    # task's priority is optional and then says nothing about where it
    # goes; topydo and simpletask write this and burl has written it
    # since #175.
    AfterDates

    # `x 2026-08-22 pri:A Email the list` — as a `key:value` pair, which
    # is what `todo.sh`, the reference implementation, writes when it
    # completes a prioritised task.
    #
    # The odd one out for the writer: the token is part of `text`, so
    # `#to_line` emits **no** parenthesised priority at all and the
    # sentence carries it. Everything else about the record is
    # unchanged — `#priority` answers `'A'`, filters and sorts see it,
    # and the line still round-trips byte-identically, which is the
    # whole reason this arm exists rather than leaving `pri:A` glued to
    # the front of `text` as four characters of prose (#281).
    KeyValue
  end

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
    priority_at : Placement = Placement::Leading

  # One `key:value` pair, as the format's "Additional File Format
  # Definitions" section defines them: a key and a value, neither
  # empty, neither containing whitespace or a colon, with exactly one
  # colon between them.
  #
  # Modelled as a record rather than folded into a `Hash(String,
  # String)` for two reasons, and both are about not answering a
  # question the file did not ask. A hash loses order, and these are an
  # index into a sentence somebody wrote — `#pairs` is in
  # first-appearance order like `projects` and `contexts`. And a hash
  # loses duplicates, which are not a defect to normalise away: `id:1
  # id:2` is a line carrying two ids, and deciding that it carries one
  # is a decision a *reader* may make and this record may not.
  #
  # That is the one place `#pairs` deliberately parts company with
  # `Todotxt.tags`, which *does* deduplicate. The asymmetry is real and
  # is about what the tokens mean: `+home +home` is one project named
  # twice, because a project is a label and a line either carries it or
  # does not. `due:mon due:tue` is not one due date named twice.
  record Pair, key : String, value : String do
    # `key:value`, the token as it appears in a line.
    def to_s(io : IO) : Nil
      io << key << ':' << value
    end
  end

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
  # **`pairs` and `due` are two more indices into `text`, on the same
  # terms**, and that is the more interesting choice. The tempting
  # alternative is to lift `due:2026-09-01` out of the sentence into a
  # typed field and have the writer put it back — but *back where?* The
  # format says key/value pairs live at the end of the line and real
  # files put them wherever the tool that wrote them felt like, so
  # re-emitting means either remembering the offset (the index, with
  # extra steps) or moving somebody's token.
  #
  # Leaving them in place also settles the unknown-key question by
  # construction: `t:`, `rec:`, `id:` and whatever a tool nobody has
  # heard of writes are read, reported and never rewritten, so nothing
  # here can drop them. Before #281 that was true for a *stronger* and
  # worse reason — they were not parsed at all, and `due` was the only
  # key with a name. A todo.txt library that reads one key of a
  # first-class format feature is under-reading its own input, so
  # `#pairs` reports the lot and `#value_of` reaches one by name.
  #
  # `due` keeps its own field regardless, because it is the key with
  # semantics: `#due_date`, sorting and "due this week" all go through
  # it, and a caller should not have to spell `value_of("due")` to ask
  # the one question the format has an answer for. It is derived from
  # the same lexer as `pairs`, so the two cannot disagree.
  #
  # The lexer is the specification's and not a looser one, which is a
  # change of behaviour rather than a tightening of prose: `due:a:b`
  # used to parse as a due date of `a:b` and does not now, because two
  # colons is not a key/value pair. One consequence worth knowing
  # rather than special-casing: `http://example.com` *is* one by that
  # rule — key `http`, value `//example.com`, one colon between them —
  # so it appears in `#pairs`. It costs nothing, since a pair is an
  # index and nothing is lifted out of the sentence, and the only keys
  # anything acts on are `due` and `pri`.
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
    pairs : Array(Pair) = [] of Pair,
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
    # `priority_at` names which of the two completed-task spellings to
    # write (#281). It is a parameter rather than a fixed choice
    # because the two have different readers and neither is *the*
    # answer: `AfterDates` is `x 2026-08-23 (A) Call Mom`, which topydo
    # and simpletask read and which burl has written since #175, and
    # `KeyValue` is `x 2026-08-23 Call Mom pri:A`, which is what
    # `todo.sh` -- the reference implementation -- writes. Defaulting
    # to `AfterDates` keeps this method's output what it has always
    # been, so #281 is a widening rather than a change of behaviour.
    #
    # `Leading` raises, and that is the whole reason this method exists
    # rather than a `copy_with`: a completed line has no leading slot,
    # so writing one produces `x (A) 2026-08-23 Call Mom`, where a
    # reader looking for a date directly after the `x` finds none and
    # swallows the rest as task text.
    def completed(on : String,
                  priority_at : Placement = Placement::AfterDates) : TodoLine
      return self if done
      if priority && priority_at.leading?
        raise ArgumentError.new(
          "a completed task has no leading priority slot: the completion " \
          "date goes directly after the `x`.  Use Placement::AfterDates " \
          "or Placement::KeyValue.")
      end
      done_line = copy_with(
        done: true,
        completion_date: on,
        layout: priority ? layout.copy_with(priority_at: priority_at) : layout,
      )
      # The `pri:` spelling has to put the token in the sentence as
      # well as record the placement, because that placement is exactly
      # the claim that the sentence carries it -- `#to_line` writes no
      # `(A)` for it. `#with_text` rebuilds `pairs` from the result, so
      # the record and its text agree without either being trusted.
      if (pri = priority) && priority_at.key_value?
        done_line = done_line.with_text(
          Todotxt.append_tag(done_line.text, "pri:#{pri}"))
      end
      done_line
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
      line = self
      # The `pri:` token has to come *out* of the sentence, for the
      # mirror of the reason `#completed` puts it in: an open task's
      # priority belongs in the leading slot, and leaving `pri:A`
      # behind would either duplicate it (with the `(A)` written below)
      # or, if the placement were kept, hide it from the one slot the
      # format has. Every `pri:` token goes, not the first: a line
      # carrying two is a line where "the first one" is not a fact
      # about the task.
      line = line.with_text(Todotxt.remove_matching(line.text, PRI_KEY)) if layout.priority_at.key_value?
      line.copy_with(
        done: false,
        completion_date: nil,
        layout: line.layout.copy_with(priority_at: Placement::Leading),
      )
    end

    def to_line : String
      parts = [] of {String, String}
      parts << {"x", layout.after_marker} if done
      if (pri = priority) && layout.priority_at.leading?
        parts << {"(#{pri})", layout.after_priority}
      end
      if done && (completed = completion_date)
        parts << {completed, layout.after_completion_date}
      end
      if created = creation_date
        parts << {created, layout.after_creation_date}
      end
      if (pri = priority) && layout.priority_at.after_dates?
        parts << {"(#{pri})", layout.after_priority}
      end
      # `Placement::KeyValue` emits nothing here on purpose: the `pri:A`
      # token is inside `text`, a few lines below, and writing `(A)` as
      # well would put the priority on the line twice.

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
      upcased = priority.try(&.upcase)
      # The `pri:` spelling keeps the priority in the sentence, so
      # setting the field alone would leave the record disagreeing with
      # its own text -- `#to_line` writes no `(A)` for this placement,
      # so the change would simply not appear in the line.
      return with_pair("pri", upcased.try(&.to_s)).copy_with(priority: upcased) if layout.priority_at.key_value?
      copy_with(priority: upcased)
    end

    # This line's first value for `key`, or nil when it carries none.
    #
    # First, because `#pairs` keeps duplicates and this is the accessor
    # for the ordinary question -- see `Pair` for why the record does
    # not collapse them on the reader's behalf.
    def value_of(key : String) : String?
      pairs.find { |pair| pair.key == key }.try(&.value)
    end

    # This line with `key:value` set, or with its first such pair
    # removed when `value` is nil (ticket #281).
    #
    # `#with_due`'s generalisation, and it lands the same way: in place
    # when the line already had a pair with that key -- the token stays
    # in the sentence where the file put it -- and appended to the end
    # of `text` when it did not, which is where the format says
    # key/value pairs go.
    #
    # Refuses a key or value the format cannot express, rather than
    # writing a token `.parse_line` would not read back. That is a
    # sharper reaction than `#with_priority`'s silent upcasing next
    # door, and the difference is that a lowercase priority has an
    # obvious intended meaning while `due:a:b` has none: it is neither
    # a pair with a colon in its value nor two pairs, and every answer
    # to "what did the caller mean" is a guess that ends with the
    # record and its text disagreeing.
    def with_pair(key : String, value : String?) : TodoLine
      Todotxt.check_pair_token(key, "key")
      value.try { |v| Todotxt.check_pair_token(v, "value") }
      with_text(Todotxt.rewrite_token(
        text, Todotxt.key_pattern(key), value.try { |v| "#{key}:#{v}" }))
    end

    # This line with **every** pair whose key is `key` taken out,
    # wherever they sit (ticket #281).
    #
    # Every one, not the first, on exactly the terms
    # `#with_project_removed` is every one and `#with_project(nil)` is
    # the first -- the set edit and the positional edit are different
    # gestures and the noun carries the difference.
    def with_pair_removed(key : String) : TodoLine
      return self if pairs.none? { |pair| pair.key == key }
      with_text(Todotxt.remove_matching(text, Todotxt.key_pattern(key)))
    end

    # This line with `due:value`, or with its due token removed when
    # `value` is nil.
    #
    # `#with_pair("due", …)` under a name, since #281 — the one key with
    # semantics, so the one key with a method. Everything below is that
    # method's behaviour, restated here because this is the spelling
    # callers reach for.
    #
    # The value is written **verbatim** and is not required to be a
    # date, for the same reason `due` is a `String?` in the first
    # place: `due:tomorrow` is in files people keep, and a setter that
    # accepted only a `Time` could not express half of what the reader
    # already reads. What it will not take is a value the *format*
    # cannot express — whitespace, or a colon — because writing one
    # produces a token `.parse_line` does not read back. Every caller
    # in burl hands this a `CalendarDate#to_s` or nil, so the refusal
    # is a guard on a library's public surface rather than a path the
    # app can reach.
    #
    # Where it lands: in place when the line already had one — which is
    # the whole point of the index representation, the token stays in
    # the sentence where the file put it — and appended to the end of
    # `text` when it did not, which is where the format says key/value
    # pairs go.
    def with_due(value : String?) : TodoLine
      with_pair("due", value)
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

    # --- the set edits (ticket #183) --------------------------------------
    #
    # The four above are *positional*: they act on the first token of a
    # kind, because the control behind them names one tag. #183's tag
    # editor acts on the **set** -- add this tag, take that one off --
    # and neither `#with_project` nor `#with_text` is the right
    # primitive for it. `#with_project` rewrites whichever token comes
    # first regardless of which tag the user pointed at, and
    # `#with_text` makes every caller reimplement the separator rules
    # that `.rewrite_token` documents at length (take the leading
    # whitespace out with the token, and the *trailing* one when the
    # token was at position 0, or a retagged line comes back with a
    # double space in it -- a formatting change to a line the user
    # only asked to retag).
    #
    # So: a new pair beside them, and **the names carry the difference
    # rather than leaving it to be inferred**. #183 warns against
    # `#add_project`/`#remove_project` next to a `#with_project` that
    # means "replace the first", and it is right: that pair reads as a
    # mutation/copy distinction, which is not the distinction. Every
    # method here returns a new record, so they all keep the `with_`
    # prefix and the set-ness goes in the noun -- `#with_project_added`
    # is about a *project*, `#with_project` is about *the* project.
    #
    # Both are idempotent, which is what makes them safe behind a
    # control that reads its own state back every frame: adding a tag
    # the line already carries is `self`, and removing one it does not
    # carry is `self`, so neither can retype the user's task at frame
    # rate or fill the undo stack with identical entries.

    # This line with `+name` added at the end of the sentence, or
    # unchanged if it is already on the line.
    #
    # At the end because that is the only place an *added* tag can go:
    # the existing tokens are indices into a sentence somebody wrote,
    # and there is no position inside it that a new tag belongs at more
    # than any other. `#with_project` appends on the same terms when
    # the line has no project at all.
    def with_project_added(name : String) : TodoLine
      return self if name.blank? || projects.includes?(name)
      with_text(Todotxt.append_tag(text, "+#{name}"))
    end

    # This line with every `+name` token taken out, wherever they sit.
    #
    # **Every one, not the first**, and that is the difference from
    # `#with_project(nil)`. `Todotxt.tags` deduplicates, so a line
    # reading `Ship it +burl +docs +burl` has two projects as far as
    # every reader in burl is concerned; a removal that took one `+burl`
    # out would leave the tag on the line, the editor would redraw the
    # chip the user just clicked, and the only visible effect would be
    # that the sentence lost a word.
    def with_project_removed(name : String) : TodoLine
      return self unless projects.includes?(name)
      with_text(Todotxt.remove_tag(text, PROJECT, name))
    end

    # `@context`, on exactly the terms above.
    def with_context_added(name : String) : TodoLine
      return self if name.blank? || contexts.includes?(name)
      with_text(Todotxt.append_tag(text, "@#{name}"))
    end

    def with_context_removed(name : String) : TodoLine
      return self unless contexts.includes?(name)
      with_text(Todotxt.remove_tag(text, CONTEXT, name))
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
      # `priority_at` is rebuilt too, and only ever downgraded. A
      # `KeyValue` placement is a claim that `text` carries a `pri:`
      # token, and an edit that takes the token out -- `#with_pair_
      # removed("pri")`, or a rename -- would otherwise leave a record
      # whose `priority` is `'A'` and whose `#to_line` writes no
      # priority anywhere. `AfterDates` is the right landing place
      # rather than `Leading`, because a record in this state is a done
      # line and a done line has no leading slot.
      placement = layout.priority_at
      placement = Placement::AfterDates if placement.key_value? && !new_text.matches?(PRI_KEY)
      copy_with(
        text: new_text,
        due: new_text.match(DUE).try(&.[1]),
        projects: Todotxt.tags(new_text, PROJECT),
        contexts: Todotxt.tags(new_text, CONTEXT),
        pairs: Todotxt.pairs(new_text),
        layout: layout.copy_with(priority_at: placement))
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

  # A `key:value` pair, exactly as the format's "Additional File Format
  # Definitions" section defines one: key and value both non-empty,
  # neither containing whitespace or a colon, with one colon between
  # them.
  #
  # `[^\s:]+` on both halves is what enforces "no colons", and the
  # trailing `(?=\s|\z)` is what enforces "one". Without the lookahead
  # `a:b:c` would match its `a:b` prefix and report a pair the file does
  # not contain; with it, the match fails, and since the word-start
  # anchor needs whitespace before a key there is no later position to
  # retry from. A lookahead rather than a consumed `\s` so that
  # `.rewrite_token` still sees only the separator *before* the token in
  # `match[0]` — two adjacent pairs must not eat each other's gap.
  #
  # Same word-start anchoring as the tags, so `overdue:soon` is a word
  # with a colon in it and not a `due` of `soon`.
  KEY_VALUE = /(?:\A|\s)([^\s:]+):([^\s:]+)(?=\s|\z)/

  # The one key/value pair with a field of its own, on the lexer above
  # rather than a looser one of its own (#281): `due:a:b` is not a due
  # date of `a:b`, because it is not a pair.
  DUE = /(?:\A|\s)due:([^\s:]+)(?=\s|\z)/

  # `pri:A`, `todo.sh`'s spelling of a completed task's priority. The
  # value is one uppercase letter and not `[^\s:]+`, because that is
  # what a priority *is* — `pri:urgent` is a perfectly good key/value
  # pair that this parser reports in `#pairs` and does not mistake for
  # a priority.
  PRI_KEY = /(?:\A|\s)pri:([A-Z])(?=\s|\z)/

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
    priority_at = Placement::Leading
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

    # A completed line may carry its priority somewhere other than the
    # front. The format says a completed task's priority is optional
    # and then says nothing about where it goes, so tools disagree:
    # todo.sh rewrites it to a `pri:A` key/value pair, others leave
    # `x 2026-08-10 (A) …` in place, and some write
    # `x (A) 2026-08-10 …`. All three are accepted, instead of silently
    # leaving "(A)" or "pri:A" glued to the front of `text` for files
    # another tool wrote.
    #
    # Only on a done line, and only if a priority was not already
    # found: `(A) 2026-08-01 (B) thing` is one A-priority task about
    # "(B) thing", not a re-prioritised one.
    #
    # Which of the three it was is recorded in `priority_at`, because
    # the writer has to put it back where the file had it -- and, for
    # the `pri:` arm, has to *not* put it anywhere, since that token is
    # part of the sentence and is already being written.
    if done && priority.nil? && (match = rest.match(PRIORITY))
      priority = match[1][0]
      after_priority = match[2]
      priority_at = Placement::AfterDates
      rest = rest[match[0].size..]
    end

    text = rest

    # The `pri:` arm, and it runs on `text` rather than on a prefix of
    # it because that is where the token lives: `todo.sh` appends it,
    # so it can sit anywhere in the sentence and there is no position
    # to peel it off from. Nothing is consumed -- `text` keeps the
    # token, `#pairs` reports it, and `#to_line` writes it back as part
    # of the sentence it was always part of.
    if done && priority.nil? && (match = text.match(PRI_KEY))
      priority = match[1][0]
      priority_at = Placement::KeyValue
    end

    TodoLine.new(
      done: done,
      priority: priority,
      completion_date: completion_date,
      creation_date: creation_date,
      due: text.match(DUE).try(&.[1]),
      text: text,
      projects: tags(text, PROJECT),
      contexts: tags(text, CONTEXT),
      pairs: pairs(text),
      layout: Layout.new(
        indent: indent,
        after_marker: after_marker,
        after_priority: after_priority,
        after_completion_date: after_completion_date,
        after_creation_date: after_creation_date,
        trailing: trailing,
        priority_at: priority_at,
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

  # Put `token` at the end of `text`, which is where a tag that was not
  # on the line already goes (ticket #183).
  #
  # The empty-line case is the whole reason this is not a `"#{text}
  # #{token}"` at the call site: a `TodoLine` with no text at all is a
  # real record -- `.parse_line("")` produces one -- and joining with a
  # space would give it a leading one, which `#to_line` would then
  # write out as a line that starts with whitespace nobody typed.
  # `.rewrite_token` makes the same allowance for the same case.
  def self.append_tag(text : String, token : String) : String
    return token if text.empty?
    "#{text} #{token}"
  end

  # Take **every** `pattern` token whose name is `name` out of `text`
  # (ticket #183), with the separator that belongs to it.
  #
  # A name filter over `.remove_matching` since #281, which is where
  # the separator rule and the back-to-front cut now live. It used to
  # hold a copy of `.rewrite_token`'s rule, argued at the time on the
  # grounds that the two scan for different things -- true, and not a
  # reason for two copies of the part they share.
  def self.remove_tag(text : String, pattern : Regex, name : String) : String
    remove_matching(text, pattern) { |match| match[1] == name }
  end

  # Take **every** match of `pattern` out of `text`, with the separator
  # that belongs to it -- or every match the block accepts, when one is
  # given (ticket #281).
  #
  # `.remove_tag`'s body, generalised the moment a second caller wanted
  # it: `#with_pair_removed` takes out every token of a *key*, and the
  # key is already baked into the pattern there, so its filter is "all
  # of them" rather than a comparison against `match[1]` -- which for a
  # pair is the value, not the name. One cut algorithm rather than two
  # copies of the separator rule, which is a rule with a bug in it in
  # every implementation that has ever been written twice.
  #
  # The separator rule, since this is now where it lives: `match[0]`
  # carries the word-start anchor's whitespace as well as the token, so
  # removing the whole match takes one space with it and never leaves
  # `Call Mom  @phone` behind -- and a token at position 0 had no
  # leading separator to take, so its trailing one is the one that
  # would be orphaned instead.
  #
  # Cut back to front, so that an earlier cut's indices are still the
  # indices of the string being cut. Scanning is non-overlapping and
  # each match's anchor consumes only the whitespace before its own
  # token, so `+a +b` yields two matches and neither eats the other's
  # separator.
  def self.remove_matching(text : String, pattern : Regex,
                           & : Regex::MatchData -> Bool) : String
    cuts = [] of Tuple(Int32, Int32)
    text.scan(pattern) do |match|
      cuts << {match.begin(0), match.end(0)} if yield match
    end
    return text if cuts.empty?
    result = text
    cuts.reverse_each do |(start, finish)|
      whole = result[start...finish]
      lead = whole[0, whole.size - whole.lstrip.size]
      rest = result[finish..]
      rest = rest.lstrip if lead.empty?
      result = "#{result[0...start]}#{rest}"
    end
    result
  end

  # :ditto:
  def self.remove_matching(text : String, pattern : Regex) : String
    remove_matching(text, pattern) { true }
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

  # Every `key:value` pair in `text`, in first-appearance order and
  # **not** deduplicated (ticket #281).
  #
  # The asymmetry with `.tags` next door is deliberate and is argued at
  # `Pair`: `+home +home` is one project named twice, `id:1 id:2` is
  # two ids. A reader that wants "the value for this key" asks
  # `TodoLine#value_of`, which takes the first, and a reader that wants
  # to know the line said it twice can see that here.
  def self.pairs(text : String) : Array(Pair)
    found = [] of Pair
    text.scan(KEY_VALUE) do |match|
      found << Pair.new(key: match[1], value: match[2])
    end
    found
  end

  # `KEY_VALUE` narrowed to one key -- the pattern the pair edits scan
  # for (ticket #281).
  #
  # `Regex.escape`, because a key is a caller's string and `.` or `+`
  # in one would otherwise match tokens it does not name. A key with
  # whitespace or a colon in it cannot appear in a line at all, and is
  # refused by `TodoLine#with_pair` rather than quietly compiled into a
  # pattern that can never match.
  def self.key_pattern(key : String) : Regex
    /(?:\A|\s)#{Regex.escape(key)}:([^\s:]+)(?=\s|\z)/
  end

  # Refuse a key or value the format cannot express (ticket #281).
  #
  # Non-empty, no whitespace, no colon -- the specification's rule, and
  # therefore exactly what `KEY_VALUE` matches. A token that fails this
  # would be written into `text` by `TodoLine#with_pair` and then not
  # read back by `.parse_line`, so the record would report a pair its
  # own line does not contain. Raising is the only answer that does not
  # end in that state; `which` names the half at fault so the message
  # is about the caller's argument rather than about a regex.
  def self.check_pair_token(token : String, which : String) : Nil
    return if !token.empty? && !token.matches?(/[\s:]/)
    raise ArgumentError.new(
      "#{which} #{token.inspect} is not a todo.txt key/value #{which}: " \
      "it must be non-empty and contain no whitespace and no colon")
  end
end
