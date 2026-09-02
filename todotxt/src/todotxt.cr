# A parser and writer for [todo.txt](https://github.com/todotxt/todo.txt),
# the plain-text task format.
#
# ```
# line = Todotxt.parse_line("(A) 2026-08-01 Call Mom @phone +Family due:2026-09-01")
#
# line.priority      # => 'A'
# line.creation_date # => "2026-08-01"
# line.contexts      # => ["phone"]
# line.projects      # => ["Family"]
# line.due           # => "2026-09-01"
# line.text          # => "Call Mom @phone +Family due:2026-09-01"
# ```
#
# ## Losslessness
#
# `TodoLine#to_line` is not a pretty-printer. A line this library did
# not change comes back byte-identical:
#
# ```
# s = "x 2026-08-10 (A) Pay rent +Home"
# Todotxt.parse_line(s).to_line == s # => true
# ```
#
# Whitespace runs are captured in `Layout` rather than normalised, and
# `projects`, `contexts`, `pairs` and `due` are indices into `text`
# rather than fields lifted out of it — so an unknown `key:value` pair
# cannot be dropped, because nothing takes it out of the sentence.
#
# ```
# messy = "x\t2026-08-10\t2026-08-01  Pay rent rec:1m due:2026-08-01  "
# Todotxt.parse_line(messy).to_line == messy # => true
# ```
#
# ## Reading is lenient; transitions are not
#
# Values the format does not allow are preserved rather than rejected,
# because files contain them:
#
# ```
# Todotxt.parse_line("Book flights due:tomorrow").due # => "tomorrow"
# Todotxt.parse_line("2026-13-45 nope").creation_date # => "2026-13-45"
# Todotxt.parse_date("2026-13-45")                    # => nil
# ```
#
# Only `TodoLine#completed` and `TodoLine#reopened` emit conforming
# output, moving tokens where the format requires them.
#
# See `CONFORMANCE.md` for a rule-by-rule table of what this library
# does with each part of the specification.
module Todotxt
  # Where a line keeps its priority.
  #
  # The format fixes the position on an open task and says nothing about
  # a completed one, so tools differ. All three are read; a writer picks
  # one.
  enum Placement
    # `(A) Call Mom` — the format's own slot, and the only one an open
    # task may use.
    Leading

    # `x 2026-08-22 (A) Email the list` — after the dates on a completed
    # task.
    AfterDates

    # `x 2026-08-22 pri:A Email the list` — as a `key:value` pair, the
    # form `todo.sh` writes.
    #
    # The token is part of `text`, so `TodoLine#to_line` emits no
    # parenthesised priority for this placement.
    KeyValue
  end

  # Where the whitespace went, and where the priority was.
  #
  # Presentation only: two lines differing only in their `Layout`
  # describe the same task. Each `after_*` is the whitespace run that
  # followed that token, keyed by which token it followed so that
  # inserting one does not shift the rest.
  #
  # The defaults are what a hand-built line wants — single spaces, no
  # indent, priority in front — so constructing a `TodoLine` from
  # scratch never has to mention it.
  record Layout,
    indent : String = "",
    after_marker : String = " ",
    after_priority : String = " ",
    after_completion_date : String = " ",
    after_creation_date : String = " ",
    trailing : String = "",
    priority_at : Placement = Placement::Leading

  # One parsed line.
  #
  # `text` keeps its `+project`, `@context` and `key:value` tokens in
  # place; `projects`, `contexts`, `pairs` and `due` index into it
  # rather than partition it.
  #
  # ```
  # line = Todotxt.parse_line("(A) Call Mom @Phone +Family")
  # line.projects # => ["Family"]
  # line.text     # => "Call Mom @Phone +Family"
  # ```
  #
  # `pairs` holds one value per key, the first when a key repeats:
  #
  # ```
  # Todotxt.parse_line("Renew passport t:2026-09-01 id:7").pairs
  # # => {"t" => "2026-09-01", "id" => "7"}
  # ```
  #
  # `due` has a field of its own because it is the key with semantics;
  # it is `pairs["due"]?` under a name, so the two agree.
  #
  # The three date fields are `String?` rather than `Time`, because a
  # date-shaped token need not be a date. `Todotxt.parse_date` is the
  # only place with an opinion about that.
  #
  # `completion_date` is meaningful only on a done line, and `#to_line`
  # will not write one without the `x ` marker that makes it readable
  # back.
  record TodoLine,
    done : Bool,
    priority : Char?,
    completion_date : String?,
    creation_date : String?,
    due : String?,
    text : String,
    projects : Array(String),
    contexts : Array(String),
    pairs : Hash(String, String) = {} of String => String,
    layout : Layout = Layout.new do
    # This task, marked done on *on* (a `YYYY-MM-DD` string).
    #
    # ```
    # line = Todotxt.parse_line("(A) 2026-08-01 Call Mom")
    # line.completed("2026-08-23").to_line
    # # => "x 2026-08-23 2026-08-01 (A) Call Mom"
    # ```
    #
    # The completion date goes directly after the `x`, as the format
    # requires, which means a priority that sat in front has to move.
    # *priority_at* chooses where to:
    #
    # ```
    # line.completed("2026-08-23", Todotxt::Placement::KeyValue).to_line
    # # => "x 2026-08-23 2026-08-01 Call Mom pri:A"
    # ```
    #
    # Raises `ArgumentError` for `Placement::Leading`, which a completed
    # line has no slot for. A task that is already done is returned
    # unchanged, so completing twice does not restamp the date.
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
      if (pri = priority) && priority_at.key_value?
        done_line = done_line.with_text(
          Todotxt.append_tag(done_line.text, "pri:#{pri}"))
      end
      done_line
    end

    # This task, reopened.
    #
    # ```
    # Todotxt.parse_line("x 2026-08-22 2026-08-01 (B) Deep clean").reopened.to_line
    # # => "(B) 2026-08-01 Deep clean"
    # ```
    #
    # The marker and the completion date are cleared together — a
    # completion date on an open line reads back as its creation date —
    # and the priority returns to the leading slot, including out of a
    # `pri:` pair:
    #
    # ```
    # Todotxt.parse_line("x 2026-08-22 pri:A Email the list").reopened.to_line
    # # => "(A) Email the list"
    # ```
    #
    # A task that is already open is returned unchanged.
    def reopened : TodoLine
      return self unless done
      line = self
      line = line.with_text(Todotxt.remove_matching(line.text, PRI_KEY)) if layout.priority_at.key_value?
      line.copy_with(
        done: false,
        completion_date: nil,
        layout: line.layout.copy_with(priority_at: Placement::Leading),
      )
    end

    # This line as it would appear in a file — byte-identical to the
    # string it was parsed from if nothing has changed since.
    #
    # ```
    # Todotxt.parse_line("  (A) 2026-08-01 indented  ").to_line
    # # => "  (A) 2026-08-01 indented  "
    # ```
    #
    # Structural tokens are emitted in the format's fixed order, each
    # followed by the whitespace that followed it in the original. The
    # last gap is dropped when there is no `text` to separate from, and
    # forced to a single space when there is.
    #
    # `Placement::KeyValue` emits no parenthesised priority: the `pri:`
    # token is already inside `text`.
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

    # This line with *priority* set, or cleared with `nil`.
    #
    # ```
    # line = Todotxt.parse_line("(A) Call Mom")
    # line.with_priority('c').to_line # => "(C) Call Mom"
    # line.with_priority(nil).to_line # => "Call Mom"
    # ```
    #
    # Upcased, because the format reads only `(A)`–`(Z)`. On a line
    # whose priority is a `pri:` pair, the pair is rewritten instead of
    # a `(A)` being added.
    def with_priority(priority : Char?) : TodoLine
      upcased = priority.try(&.upcase)
      return with_pair("pri", upcased.try(&.to_s)).copy_with(priority: upcased) if layout.priority_at.key_value?
      copy_with(priority: upcased)
    end

    # This line with `key:value` set, or with every `key:` pair removed
    # when *value* is `nil`.
    #
    # Replaced in place when the line already has that key, and appended
    # otherwise. A key this has written is single on the line: a later
    # duplicate of it is taken out.
    #
    # ```
    # line = Todotxt.parse_line("Pay rent due:2026-08-01 +Home")
    # line.with_pair("due", "2026-09-01").to_line # => "Pay rent due:2026-09-01 +Home"
    # line.with_pair("rec", "1m").to_line         # => "Pay rent due:2026-08-01 +Home rec:1m"
    # line.with_pair("due", nil).to_line          # => "Pay rent +Home"
    #
    # Todotxt.parse_line("Sync id:1 and id:2 now").with_pair("id", "3").to_line
    # # => "Sync id:3 and now"
    # Todotxt.parse_line("Sync id:1 and id:2 now").with_pair("id", nil).to_line
    # # => "Sync and now"
    # ```
    #
    # A value is one token. The format permits a comma in it, so a list
    # is a caller's convention — `tags:a,b` — that this neither imposes
    # nor splits.
    #
    # Raises `ArgumentError` for a key or value the format cannot
    # express — empty, or containing whitespace or a colon — since
    # writing one would produce a token `.parse_line` does not read
    # back.
    def with_pair(key : String, value : String?) : TodoLine
      Todotxt.check_pair_token(key, "key")
      pattern = Todotxt.key_pattern(key)
      return with_text(Todotxt.remove_matching(text, pattern)) if value.nil?
      Todotxt.check_pair_token(value, "value")
      with_text(Todotxt.remove_repeats(
        Todotxt.rewrite_token(text, pattern, "#{key}:#{value}"), pattern))
    end

    # This line with *value* as its creation date, or with the creation
    # date removed when *value* is `nil`.
    #
    # ```
    # Todotxt.parse_line("Buy milk @errands").with_creation_date("2026-09-02").to_line
    # # => "2026-09-02 Buy milk @errands"
    # ```
    #
    # A structural field rather than a token of the sentence, so unlike
    # `#with_due` this is a `copy_with` and not a rewrite of `text` —
    # `#to_line` already knows the slot the format gives it, after a
    # leading priority and after a completion date, whichever the line
    # has:
    #
    # ```
    # Todotxt.parse_line("(A) Call Mom").with_creation_date("2026-09-02").to_line
    # # => "(A) 2026-09-02 Call Mom"
    # ```
    #
    # The value goes in **verbatim**, as `#with_due`'s does and for the
    # same reason: `.parse_line` accepts `2026-13-45` because files
    # contain it, and a setter that refused what the reader takes would
    # leave this library unable to write a line it can read.
    #
    # **Nothing here decides that a line should have one.** The format
    # makes the creation date optional (see `CONFORMANCE.md`, "Where the
    # spec contradicts itself"), `#completed` adds nothing a line did
    # not already carry, and this is a setter a caller reaches for
    # because it knows something — burl stamps one when *it* creates a
    # task, and that is burl's policy rather than the format's rule.
    def with_creation_date(value : String?) : TodoLine
      copy_with(creation_date: value)
    end

    # This line with `due:value`, or with its due token removed when
    # *value* is `nil`.
    #
    # ```
    # Todotxt.parse_line("Turn off the oven").with_due("2026-09-01").to_line
    # # => "Turn off the oven due:2026-09-01"
    # ```
    #
    # `#with_pair("due", value)` under a name. The value need not be a
    # date — `due:tomorrow` is in files people keep — but must be
    # something the format can express.
    def with_due(value : String?) : TodoLine
      with_pair("due", value)
    end

    # This line's **first** `+project` replaced, or removed with `nil`.
    #
    # ```
    # line = Todotxt.parse_line("Call Mom +Family +Weekend")
    # line.with_project("Home").to_line # => "Call Mom +Home +Weekend"
    # ```
    #
    # The first, not all: this is the setter behind a control that names
    # one tag. Use `#with_project_added` / `#with_project_removed` to
    # edit the set.
    def with_project(name : String?) : TodoLine
      with_text(Todotxt.rewrite_token(text, PROJECT, name.try { |n| "+#{n}" }))
    end

    # This line's first `@context`, on exactly the terms above.
    def with_context(name : String?) : TodoLine
      with_text(Todotxt.rewrite_token(text, CONTEXT, name.try { |n| "@#{n}" }))
    end

    # This line with `+name` added at the end of the sentence.
    #
    # ```
    # Todotxt.parse_line("Ship it").with_project_added("burl").to_line
    # # => "Ship it +burl"
    # ```
    #
    # At the end because there is no position inside somebody's sentence
    # that a new tag belongs at more than any other. A no-op for a tag
    # the line already carries, and for a blank name.
    def with_project_added(name : String) : TodoLine
      return self if name.blank? || projects.includes?(name)
      with_text(Todotxt.append_tag(text, "+#{name}"))
    end

    # This line with every `+name` token taken out, wherever they sit.
    #
    # ```
    # Todotxt.parse_line("Ship it +burl +docs +burl").with_project_removed("burl").to_line
    # # => "Ship it +docs"
    # ```
    #
    # Every one, because readers deduplicate: removing a single
    # occurrence would leave the tag on the line and only cost the
    # sentence a word.
    def with_project_removed(name : String) : TodoLine
      return self unless projects.includes?(name)
      with_text(Todotxt.remove_tag(text, PROJECT, name))
    end

    # This line with `@name` added, on `#with_project_added`'s terms.
    def with_context_added(name : String) : TodoLine
      return self if name.blank? || contexts.includes?(name)
      with_text(Todotxt.append_tag(text, "@#{name}"))
    end

    # This line with every `@name` removed, on `#with_project_removed`'s
    # terms.
    def with_context_removed(name : String) : TodoLine
      return self unless contexts.includes?(name)
      with_text(Todotxt.remove_tag(text, CONTEXT, name))
    end

    # This line with a different sentence, and every index into it
    # rebuilt from that sentence.
    #
    # ```
    # line = Todotxt.parse_line("(A) Call Mom +Family")
    # line.with_text("Email the list +burl").projects # => ["burl"]
    # ```
    #
    # The single write path the token edits share, so `text` and its
    # indices cannot disagree. A `Placement::KeyValue` line whose `pri:`
    # token the new text no longer carries steps down to
    # `Placement::AfterDates`, so the priority stays writable.
    def with_text(new_text : String) : TodoLine
      placement = layout.priority_at
      placement = Placement::AfterDates if placement.key_value? && !new_text.matches?(PRI_KEY)
      found = Todotxt.pairs(new_text)
      copy_with(
        text: new_text,
        due: found["due"]?,
        projects: Todotxt.tags(new_text, PROJECT),
        contexts: Todotxt.tags(new_text, CONTEXT),
        pairs: found,
        layout: layout.copy_with(priority_at: placement))
    end
  end

  # `x` followed by whitespace, at the very start of the line and only
  # there. "xylophone lesson" is an ordinary task, and so is a bare "x".
  DONE_MARKER = /\Ax(\s+)/

  # A single uppercase letter in parentheses, followed by whitespace.
  # `(a)` is not a priority.
  PRIORITY = /\A\(([A-Z])\)(\s+)/

  # A leading `YYYY-MM-DD`. Shape only: this matches `2026-13-45`, which
  # is a date token that is not a date. `Todotxt.parse_date` decides
  # that question.
  LEADING_DATE = /\A(\d{4}-\d{2}-\d{2})(\s+|\z)/

  # A whitespace-delimited token starting `+` (project) or `@`
  # (context). Anchored on a word start, so `a@b.com` and `C++` are not
  # tags.
  PROJECT = /(?:\A|\s)\+(\S+)/
  CONTEXT = /(?:\A|\s)@(\S+)/

  # A `key:value` pair: both halves non-empty with no whitespace and no
  # colon, and exactly one colon between them.
  #
  # `[^\s:]+` enforces "no colons" and the `(?=\s|\z)` lookahead
  # enforces "one", so `due:a:b` matches nothing. The lookahead rather
  # than a consumed `\s` keeps `match[0]` carrying only the separator
  # *before* the token, so two adjacent pairs do not eat each other's
  # gap.
  KEY_VALUE = /(?:\A|\s)([^\s:]+):([^\s:]+)(?=\s|\z)/

  # `pri:A`, `todo.sh`'s spelling of a completed task's priority. One
  # uppercase letter, so `pri:urgent` stays an ordinary pair.
  PRI_KEY = /(?:\A|\s)pri:([A-Z])(?=\s|\z)/

  # Parses one line. Never raises and never returns `nil`: every string
  # is a valid todo.txt line, including an empty one.
  #
  # ```
  # Todotxt.parse_line("x 2026-08-10 2026-08-01 Renew passport").completion_date
  # # => "2026-08-10"
  # ```
  #
  # Dates are positional — a done line carries completion then creation,
  # an open line at most creation — and a third leading date is task
  # text. A completed task's priority is accepted in all three
  # `Placement`s.
  def self.parse_line(line : String) : TodoLine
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

    # A completed task's priority may follow the dates. Only on a done
    # line, and only if one was not already found: `(A) 2026-08-01 (B)
    # thing` is an A-priority task about "(B) thing".
    if done && priority.nil? && (match = rest.match(PRIORITY))
      priority = match[1][0]
      after_priority = match[2]
      priority_at = Placement::AfterDates
      rest = rest[match[0].size..]
    end

    text = rest

    # ...or be a `pri:` pair anywhere in the sentence, which is where
    # `todo.sh` appends it. Nothing is consumed: the token stays in
    # `text` and `#to_line` writes it back as part of it.
    if done && priority.nil? && (match = text.match(PRI_KEY))
      priority = match[1][0]
      priority_at = Placement::KeyValue
    end

    found = pairs(text)
    TodoLine.new(
      done: done,
      priority: priority,
      completion_date: completion_date,
      creation_date: creation_date,
      due: found["due"]?,
      text: text,
      projects: tags(text, PROJECT),
      contexts: tags(text, CONTEXT),
      pairs: found,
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

  # Every line of *source*, blank lines dropped.
  #
  # ```
  # Todotxt.parse("Buy milk\n\nx 2026-08-10 Call Mom\n").size # => 2
  # ```
  #
  # Not the lossless half: this forgets which lines were blank, so
  # rebuilding a file from it is not the round trip `TodoLine#to_line`
  # promises. Edit the line you mean and leave the rest of the string
  # alone.
  def self.parse(source : String) : Array(TodoLine)
    source.lines.reject(&.blank?).map { |line| parse_line(line) }
  end

  # A `YYYY-MM-DD` field as a `Time`, or `nil` if the value is not one.
  #
  # ```
  # Todotxt.parse_date("2026-08-01") # => 2026-08-01 00:00:00Z
  # Todotxt.parse_date("2026-13-45") # => nil
  # Todotxt.parse_date("tomorrow")   # => nil
  # ```
  #
  # The single place in this library with an opinion about whether a
  # date token is a date.
  def self.parse_date(value : String?) : Time?
    return nil unless value
    return nil unless match = value.match(/\A(\d{4})-(\d{2})-(\d{2})\z/)
    Time.utc(match[1].to_i, match[2].to_i, match[3].to_i)
  rescue ArgumentError
    # The calendar check the regex cannot be: month 13 and February 30th
    # both reach here and neither is a day.
    nil
  end

  # Replace the first token *pattern* matches in *text* with
  # *replacement*, remove it when that is `nil`, or append it when the
  # line has no such token.
  #
  # Every tag pattern opens with the same `(?:\A|\s)` word-start anchor,
  # which is what makes removal safe: `match[0]` carries the separator
  # as well as the token, so taking the whole match out never leaves a
  # double gap where a tag used to be.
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
      # so its trailing one is the one that would be orphaned.
      rest = rest.lstrip if lead.empty?
      "#{text[0...start]}#{rest}"
    end
  end

  # Put *token* at the end of *text*.
  #
  # An empty `text` gets the token alone, so a `TodoLine` with no
  # sentence does not acquire a leading space.
  def self.append_tag(text : String, token : String) : String
    return token if text.empty?
    "#{text} #{token}"
  end

  # Take every *pattern* token whose name is *name* out of *text*, with
  # the separator that belongs to it.
  def self.remove_tag(text : String, pattern : Regex, name : String) : String
    remove_matching(text, pattern) { |match| match[1] == name }
  end

  # Take every match of *pattern* out of *text* — or every match the
  # block accepts — with the separator that belongs to it.
  #
  # Cuts run back to front, so an earlier cut's indices are still the
  # indices of the string being cut. Scanning is non-overlapping and
  # each anchor consumes only the whitespace before its own token, so
  # `+a +b` yields two matches and neither eats the other's separator.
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

  # Take every match of *pattern* but the first out of *text*.
  #
  # ```
  # Todotxt.remove_repeats("a +x b +x c +x", Todotxt::PROJECT) # => "a +x b c"
  # ```
  def self.remove_repeats(text : String, pattern : Regex) : String
    index = -1
    remove_matching(text, pattern) { (index += 1) > 0 }
  end

  # Every *pattern* tag in *text*, deduplicated, in first-appearance
  # order.
  #
  # ```
  # Todotxt.tags("Tidy +home again +home", Todotxt::PROJECT) # => ["home"]
  # ```
  #
  # `+home +home` is one project named twice.
  def self.tags(text : String, pattern : Regex) : Array(String)
    found = [] of String
    text.scan(pattern) do |match|
      tag = match[1]
      found << tag unless found.includes?(tag)
    end
    found
  end

  # Every `key:value` pair in *text*, keyed in first-appearance order,
  # the first value winning for a key that repeats.
  #
  # ```
  # Todotxt.pairs("Sync id:1 id:2 t:2026-09-01") # => {"id" => "1", "t" => "2026-09-01"}
  # ```
  #
  # One value per key, as `.tags` reports one project per name. The
  # repeat stays in *text*; only the index collapses it.
  def self.pairs(text : String) : Hash(String, String)
    found = {} of String => String
    text.scan(KEY_VALUE) do |match|
      found[match[1]] = match[2] unless found.has_key?(match[1])
    end
    found
  end

  # `KEY_VALUE` narrowed to one key.
  #
  # `Regex.escape`, because a key is a caller's string and a `.` or `+`
  # in one would otherwise match tokens it does not name.
  def self.key_pattern(key : String) : Regex
    /(?:\A|\s)#{Regex.escape(key)}:([^\s:]+)(?=\s|\z)/
  end

  # Raise unless *token* is something a `key:value` pair may contain:
  # non-empty, no whitespace, no colon.
  #
  # *which* names the half at fault, so the message is about the
  # caller's argument rather than about a regex.
  def self.check_pair_token(token : String, which : String) : Nil
    return if !token.empty? && !token.matches?(/[\s:]/)
    raise ArgumentError.new(
      "#{which} #{token.inspect} is not a todo.txt key/value #{which}: " \
      "it must be non-empty and contain no whitespace and no colon")
  end
end
