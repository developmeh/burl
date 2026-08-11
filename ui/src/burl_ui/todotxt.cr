module Burl
  module UI
    # A parser for one line of [todo.txt](https://github.com/todotxt/todo.txt),
    # the plain-text task format.
    #
    # Hand-rolled, with no dependency at all — the deliberate exception to
    # this project's "use the real library" rule that `markdown.cr` next
    # door follows to the letter. The justification is the grammar itself:
    # todo.txt is one flat line format with four optional, order-fixed
    # prefixes and two kinds of whitespace-delimited tag token. It has no
    # nesting, no recursion, no escaping, and no ambiguity — the whole
    # specification fits on one page. There is also no Crystal shard for
    # it to vendor. Reimplementing CommonMark would be a lapse;
    # reimplementing this is fifty lines.
    #
    # Raylib-free and pure Crystal on purpose, same as `markdown.cr`: a
    # renderer consumes `TodoLine` values, it does not live in here.
    module Todotxt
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
      record TodoLine,
        done : Bool,
        priority : Char?,
        text : String,
        projects : Array(String),
        contexts : Array(String)

      # `x` followed by a space, at the very start of the line, and only
      # there. Per the format, "xylophone lesson" is an ordinary task and a
      # bare "x" with nothing after it is too — the space is load-bearing.
      DONE_MARKER = /\Ax\s+/

      # A single uppercase letter in parentheses, followed by whitespace.
      # Uppercase only: the format is explicit that "(a)" is not a
      # priority, and treating it as one would silently eat a real word.
      PRIORITY = /\A\(([A-Z])\)\s+/

      # A leading `YYYY-MM-DD`. Dates are positional, not labelled: a done
      # line carries completion-then-creation, an open line carries at most
      # creation. Both are stripped from `text` as structural prefix
      # rather than being surfaced — nothing in burl reads them yet, and
      # inventing a Time-typed field no caller wants would be guessing.
      LEADING_DATE = /\A\d{4}-\d{2}-\d{2}(\s+|\z)/

      # A whitespace-delimited token whose first character is `+` (project)
      # or `@` (context) and which has at least one more character after
      # it. Anchored on a word start so an email address (`a@b.com`) or a
      # `C++` do not register as tags — the format's own rule.
      PROJECT = /(?:\A|\s)\+(\S+)/
      CONTEXT = /(?:\A|\s)@(\S+)/

      # Parses one line. Never raises and never returns nil: every string
      # is a valid todo.txt line, including an empty one, which is simply a
      # task with no text.
      def self.parse_line(line : String) : TodoLine
        rest = line.strip

        done = false
        if match = rest.match(DONE_MARKER)
          done = true
          rest = rest[match[0].size..]
        end

        priority = nil
        if match = rest.match(PRIORITY)
          priority = match[1][0]
          rest = rest[match[0].size..]
        end

        # At most two: completion and creation on a done line, creation
        # alone on an open one. A third leading date would be part of the
        # task text, so stop rather than eat it.
        (done ? 2 : 1).times do
          break unless match = rest.match(LEADING_DATE)
          rest = rest[match[0].size..]
        end

        # A completed line may carry its priority *after* the completion
        # date rather than before it. The format says a completed task's
        # priority is optional and tools disagree on where to keep it
        # (todo.sh moves it to a `pri:A` key/value pair, others leave
        # `x 2026-08-10 (A) ...` in place), so accept both positions
        # instead of silently leaving "(A)" glued to the front of `text`
        # for files another tool wrote. Only on a done line, and only if a
        # priority was not already found: `(A) 2026-08-01 (B) thing` is one
        # A-priority task about "(B) thing", not a re-prioritised one.
        if done && priority.nil? && (match = rest.match(PRIORITY))
          priority = match[1][0]
          rest = rest[match[0].size..]
        end

        text = rest.strip
        TodoLine.new(
          done: done,
          priority: priority,
          text: text,
          projects: tags(text, PROJECT),
          contexts: tags(text, CONTEXT),
        )
      end

      # Every line of `source`, blank lines dropped — a whole todo.txt note
      # body. Blank lines carry no task and a renderer showing an empty row
      # for each one would be showing noise.
      def self.parse(source : String) : Array(TodoLine)
        source.lines.reject(&.blank?).map { |line| parse_line(line) }
      end

      # Deduplicated, in first-appearance order: "+home +home" is one
      # project, and a renderer listing the line's projects should not show
      # it twice.
      private def self.tags(text : String, pattern : Regex) : Array(String)
        found = [] of String
        text.scan(pattern) do |match|
          tag = match[1]
          found << tag unless found.includes?(tag)
        end
        found
      end
    end
  end
end
