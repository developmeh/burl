require "burl-backend/burl"

module Burl
  module UI
    # What the top-level task list *says*, as a function of the tasks
    # `Burl::Tasks` handed back (ticket #180). Drawing it is
    # `app_tasks.cr`'s job (`App#draw_tasks_panel`); deciding it is here.
    #
    # Its own raylib-free module, like `find.cr`/`footer.cr`/`settings.cr`
    # before it, and for the same concrete reason: `checks.burl-ui-spec`
    # runs `crystal spec` with no raylib-cr vendored, no GPU and no
    # display, so the grouping, the tag vocabulary and the
    # token-is-a-tag test below are covered by ordinary specs rather than
    # only by a photograph of a window.
    #
    # ## The tag vocabulary is derived, never stored
    #
    # There is no `projects` table, no `contexts` table, and
    # deliberately no listing method on `Burl::Tasks` either -- the
    # vocabulary of `+project`/`@context` tags is a *fact about the
    # tasks*, recomputed from them every time the panel opens. Tags are
    # an open set that changes as people type: a stored list would have
    # to be invalidated by every keystroke in every todotxt note, and the
    # first time it was wrong it would be offering a filter for a tag
    # nobody has any more.
    #
    # That is the same reason the aggregate itself is not a note (see
    # `app_tasks.cr`): both are views, and a view that gets written down
    # acquires the ability to disagree with what it is a view of.
    #
    # ## ASCII only, deliberately
    #
    # The constraint `footer.cr` and `find.cr` both document at length:
    # the atlas bakes only `Fonts::CODEPOINTS`. `·` is in it now, and
    # still becomes ` - ` here exactly as it does there, for that file's
    # reason.
    module TaskList
      # `·` in the two surfaces that already made this substitution. A
      # third copy of the string rather than a reach into `Find` or
      # `Footer`: these are three surfaces that happen to spell a
      # separator the same way, not one string shared between them.
      SEPARATOR = " - "

      # Which sigil a tag is written with. Two kinds rather than one
      # string carrying its `+`/`@`, because the two are *separate
      # filters* on `Burl::Tasks#all` (`project:` and `context:`) and
      # `+home` and `@home` are two different tags that name themselves
      # the same -- `app_todotxt.cr` already draws them in two colours
      # for exactly that reason.
      enum Kind
        Project
        Context
      end

      # One tag in the file's vocabulary: its kind, and its name **with
      # no sigil**.
      #
      # The bare name is what `Burl::Tasks#all(project:)` takes and what
      # `TodoLine#projects` holds, so a `Tag` round-trips through the
      # reader without anything having to add or strip a character.
      # `#label` is the only place the sigil comes back, and it is for
      # people to read.
      #
      # Matching is exact, including case, because the reader's is --
      # see `Burl::Tasks#all`, which explains why it refuses to fold case
      # on every caller's behalf. This is the filter UI that could make
      # that decision for itself, and it declines too: two chips reading
      # `+Home` and `+home` are the honest picture of a file that
      # contains both, and a UI that merged them would be answering a
      # question about the file with a claim about itself.
      record Tag, kind : Kind, name : String do
        def label : String
          "#{kind.project? ? '+' : '@'}#{name}"
        end
      end

      # One drawable line of the list. A note header has a `note_id` and
      # no `task_index`; a task row has both. Flattened into one array
      # for the reason `Find::Row` is: the row grid, the scroll offset
      # and the click hit test are then written once instead of once per
      # section.
      #
      # `task_index` indexes the *filtered* task array the rows were
      # built from, which is what the selection is an index into too --
      # so Up/Down walk the list the way it looks on screen.
      record Row, text : String, note_id : Int64?, task_index : Int32?

      # `all`, the chip that filters nothing. A string rather than a
      # fourth `Kind` member: "no filter" is the absence of a tag, and
      # `Tag?` says that in the type instead of in a case somebody has
      # to remember to handle.
      ALL_LABEL = "all"

      # `esc  enter`, the same hint `find.cr` puts in its header and
      # ASCII for the same reason.
      HINT = "esc  enter"

      # `TASKS - 12`, the column header where OUTLINE normally is.
      def self.header(count : Int32) : String
        "TASKS#{SEPARATOR}#{count}"
      end

      # The CONTEXT column's heading for the same word (#293) --
      # `TASKS (7)`. The `(n)` rather than this module's own `SEPARATOR`
      # is the whole point of it being a second method.
      #
      # `#header` above is a *panel* title, where ` - ` is the house
      # spelling. This one sits under BACKLINKS, ATTACHMENTS and LINKS
      # OUT, every one of which writes its count as `LABEL (n)`, and a
      # section heading spelling the same fact a fourth way would read
      # as a different kind of thing. Both live here because both are
      # the word TASKS with a number after it, and the two surfaces
      # disagreeing about the word is the failure worth making
      # impossible.
      def self.context_header(count : Int32) : String
        "TASKS (#{count})"
      end

      # The row under that heading: `3 open - 4 done`.
      #
      # `SEPARATOR`, so it reads in the same voice as the panel title it
      # names, and ASCII for the reason at the top of this file (a `·`
      # and an en dash are both in the atlas now; the string stays ASCII
      # for `footer.cr`'s reason).
      #
      # Both numbers always, including the zeroes. `0 open - 4 done` is
      # the answer somebody looked at the column for ("is there anything
      # left"), and dropping a zero half would make "all done" and
      # "nothing done yet" two shapes of row instead of one.
      def self.context_counts(open : Int32, done : Int32) : String
        "#{context_open(open)}#{SEPARATOR}#{done} done"
      end

      # The row's first half, `N open`, alone: the click target that goes
      # to the first open task (TASKCARET), measured from this same string
      # so the target is exactly the words drawn.
      def self.context_open(open : Int32) : String
        "#{open} open"
      end

      # The label on #296's filter button, under that count row.
      #
      # **It names the verb, not the state.** `hidden` is what the note
      # is doing *now*, and the button says what a click would do about
      # it -- so a note showing its finished tasks offers `Hide done`
      # and a note hiding them offers `Show done`. The alternative, a
      # label naming the current state, reads as a checkbox with no box:
      # `Hide done` on a note that is already hiding them is either a
      # statement or an instruction depending on which the reader
      # assumed, and there is nothing on screen to settle it.
      #
      # `done` rather than `completed`, because the row directly above
      # it says `3 open - 1 done` and the same set of tasks should not
      # have two names two rows apart. It is also what fits: this column
      # is 170px wide and the button is drawn at 12px chrome, which
      # `Show completed` would overrun.
      #
      # ASCII, like everything else in this file, for the reason at the
      # top of it.
      def self.filter_label(hidden : Bool) : String
        hidden ? "Show done" : "Hide done"
      end

      def self.chip_label(tag : Tag?) : String
        tag ? tag.label : ALL_LABEL
      end

      # Every `+project` and `@context` present in `tasks`, projects
      # first and each group sorted.
      #
      # Projects before contexts because that is the order todo.txt
      # itself names them and the order `TodoLine` carries them, not
      # because one matters more. Within a group, an ordinary
      # case-sensitive sort: it is the same ordering the exact-match
      # filter implies, so two chips that sort apart are two tags that
      # filter apart.
      #
      # Derived from the **unfiltered** task list by every caller, and
      # that is not an implementation detail: a vocabulary computed from
      # the filtered tasks would shrink to whatever the current chip
      # matches, and there would be no chip left to press to get back
      # out of it.
      def self.tags(tasks : Array(Burl::Tasks::Task)) : Array(Tag)
        projects = Set(String).new
        contexts = Set(String).new
        tasks.each do |task|
          # A markdown task (#273) contributes nothing here: `+tags` are
          # todotxt vocabulary, and the reader's filters deliberately
          # never match a markdown task, so a chip minted from one would
          # filter to an empty list every time.
          next unless todo = task.todo
          todo.projects.each { |name| projects << name }
          todo.contexts.each { |name| contexts << name }
        end
        projects.to_a.sort!.map { |name| Tag.new(Kind::Project, name) } +
          contexts.to_a.sort!.map { |name| Tag.new(Kind::Context, name) }
      end

      # The chip row: `all`, then every tag.
      #
      # `Array(Tag?)` rather than two things the caller has to join,
      # because the chips are one control with one selected member and
      # the "no filter" chip is a member of it.
      def self.filters(tags : Array(Tag)) : Array(Tag?)
        filters = [nil] of Tag?
        tags.each { |tag| filters << tag }
        filters
      end

      # Cycles to the next chip, wrapping -- the shape every stepping
      # action in this app has (`find-scope-next`, `wrap-at-next`),
      # because `App#build_actions` holds only zero-argument entries and
      # a `"tasks-filter"` that took a tag would need a second dispatch
      # mechanism for one caller.
      #
      # Wrapping, unlike the *list* selection, for `find.cr`'s reason:
      # a cycling chip has no ends. `delta` is +1 or -1 so Shift+Tab can
      # walk back out of a long vocabulary without going all the way
      # round it.
      def self.step_filter(current : Tag?, tags : Array(Tag), delta : Int32) : Tag?
        all = filters(tags)
        index = all.index(current) || 0
        all[(index + delta) % all.size]
      end

      # A tag that is no longer in the file, dropped.
      #
      # Called after every rescan rather than trusted: a note can be
      # edited (by the user, or by `burl-mcp` under ADR-0015) while this
      # panel is up, and a filter naming a tag the file no longer has
      # would leave a chip lit over an empty list with nothing on screen
      # explaining why. Falls back to `all`, which is the one filter that
      # cannot go stale.
      def self.surviving_filter(current : Tag?, tags : Array(Tag)) : Tag?
        return nil unless tag = current
        tags.includes?(tag) ? tag : nil
      end

      # Whether `token` -- one whitespace-separated word of
      # `TodoLine#text` -- is one of this task's tags, and which.
      #
      # **Membership, not a leading `+`/`@`.** `TodoLine#text` keeps its
      # tag tokens in place and the parsed arrays are the authority on
      # which of them count, which is what keeps `C++` out of the project
      # set and an email address out of the context set for free. The
      # parser already decided this; asking it again here is what stops a
      # second, worse answer existing.
      #
      # Two callers by design: `App#todo_spans` colours a token with it,
      # and `App#tasks_tag_at` resolves a *click* on that same token to
      # the filter it names. Those two must agree about which words are
      # tags or the aggregate would highlight one word and filter on
      # another.
      def self.tag_of_token(todo : Todotxt::TodoLine, token : String) : Tag?
        return nil if token.size < 2
        name = token[1..]
        case token[0]
        when '+' then todo.projects.includes?(name) ? Tag.new(Kind::Project, name) : nil
        when '@' then todo.contexts.includes?(name) ? Tag.new(Kind::Context, name) : nil
        end
      end

      # The rows, grouped under the title of the note each task lives in.
      #
      # `Burl::Tasks#all` returns tasks in `notes.id` order and then in
      # line order, so a note's tasks arrive together and one pass is
      # enough -- no map, no second sort. That ordering is documented as
      # deliberate and stable on the reader itself; this method is the
      # first thing that depends on it.
      #
      # A header per note rather than a flat list with the note named on
      # every row: the note title is the one piece of context a task
      # taken out of its file loses, and repeating it forty times in a
      # 372px column would spend the width the task text needs on saying
      # the same thing forty times.
      def self.build(tasks : Array(Burl::Tasks::Task)) : Array(Row)
        rows = [] of Row
        current = nil.as(Int64?)
        tasks.each_with_index do |task, index|
          if task.note_id != current
            rows << Row.new(text: task.note_title, note_id: task.note_id, task_index: nil)
            current = task.note_id
          end
          rows << Row.new(text: task.text, note_id: task.note_id, task_index: index)
        end
        rows
      end

      # What the *list* says when it has nothing to list.
      #
      # Two outcomes rather than one, because they are two different
      # situations: a file with no todo.txt notes in it at all has
      # nothing to aggregate, and a filter that matches nothing is an
      # answer about a tag that does exist. Collapsing them would leave
      # someone who pressed Tab once staring at "no tasks" and concluding
      # the panel was broken.
      def self.empty_text(filter : Tag?) : String
        return "no tasks" unless tag = filter
        "no tasks tagged #{tag.label}"
      end
    end
  end
end
