require "json"

module BurlRecipe
  # Running a recipe (plan 430, slice 3; in the library since RL3c2). A
  # run is a sequence of recorded states: for each step, the values it was
  # given, what it did and what the bindings were after it (Paul,
  # 2026-10-15: "every value a step produces is bound to a name in the
  # recipe text, and a run is a sequence of states you can step, pause and
  # inspect").
  #
  # A real run writes as it goes; step-through is a real run paused
  # between steps (review 1483 item 10). A run that fails or is stopped
  # keeps what it wrote, and `#undo!` takes all of it back as one undo
  # (item 11). A preview writes nothing: it asks each step's verb for its
  # preview, in order.
  #
  # **A step can call a verb note** (slice 4a). The call runs the verb
  # note's own steps in a frame of their own, whose bindings are the
  # verb's slots and the date words; `#step!` runs a call whole, and
  # `#step_into!` / `#step_out!` walk it (Paul, REVIEW 1528 item 3:
  # "when we hit a verb we should have step and step into if we step
  # into we also get a step out"). Frames are in `run_frames.cr`.
  #
  # Every verb call, every note it reads and every undo goes through a
  # `Host`, which the backend implements over its verbs and notes; a spec
  # implements it with no notebook at all. The run lives in memory and is
  # gone when the app quits.
  class Run
    # An attachment a step named `as x`: its file name, and the note the
    # file is on after the step (plan 430 backlog (e); Paul, REVIEW 2139:
    # "the binding carries its note").
    record Attached, note : Int64, filename : String

    # A value a name holds: a note's id, text (a date, a file name), an
    # attachment with its note, a note's attachments (RL8 unit 5), the
    # notes under a note (RL8 unit 5c), a task or tasks (plan 430, RL5), or a
    # heading, a line or a code block of a note and lists of them (RECIPES 2).
    alias Value = Int64 | String | Attached | Attachments | Notes | Task | Tasks | Row | Rows |
                  HeadingItem | LineItem | CodeItem | Headings | Lines | Codes

    # What a run asks of the notebook it runs in. `verb` is a built-in's
    # registry name. `preview` and `run` raise `Refused` for a step that
    # cannot run; `check!` raises it when a note a run wrote has changed
    # since. `atomically` runs its block in one write window.
    abstract class Host
      abstract def verb?(verb : String) : Bool
      abstract def preview(verb : String, args : JSON::Any) : Preview
      abstract def run(verb : String, args : JSON::Any) : Done
      abstract def undo(verb : String, undo : JSON::Any) : Nil
      abstract def check!(wrote : JSON::Any) : Nil
      abstract def atomically(& : ->) : Nil
      # The slot a built-in names as what `as x` binds, or nil.
      abstract def result_slot(verb : String) : String?
      abstract def resolve(ref : BurlMd::WikiLinks::Ref) : Int64?
      abstract def title(note : Int64) : String?
      # The child of `parent` (top level when nil) titled `title`, matched
      # as wiki links match, ignoring case; nil when there is none.
      abstract def child(parent : Int64?, title : String) : Int64?
      # For a built-in that takes an attachment: the slot naming the note
      # the file is on before it runs, and the slot naming the note it is
      # on after; nil for one that takes none.
      abstract def attachment_slots(verb : String) : {String, String}?

      # Every task of todo.txt note `note`, done or not, at every depth, in
      # the order the note lists them, for the steps that read tasks (plan
      # 430, RL5). `kind` is the set asked for: `Kind::Tasks`, or RL4's
      # rows. Raises `Refused` for a note that holds no such set; a host
      # that reads no sets refuses every one.
      def collection(note : Int64, kind : Kind) : Value
        raise Refused.new("#{title(note) || "note #{note}"} cannot be read as #{Linter.a(kind)} here")
      end

      # The rows of the table under note `note`'s heading that
      # `table` names, as a step wrote it (RL9a): its name, or its name and
      # the heading's line id after `::`. Raises `Refused` with the reason
      # when it finds no table; a host that reads no tables refuses every one.
      def table_rows(note : Int64, table : String) : Value
        raise Refused.new("this notebook cannot name a table")
      end

      # The tasks of `tasks` that `query` matches, read in task search's
      # language; `today` is the run's day (RL8 unit 6; REVIEW 2774 Q1).
      # Raises `Refused` for a query that is no search. A host that cannot
      # search refuses every query.
      def matching(tasks : Tasks, query : String, today : String) : Tasks
        raise Refused.new("this notebook cannot search tasks")
      end

      # Field `name` of `value`, for one the value does not carry itself: a
      # note's, a heading's `text`, an attachment's `type` and `added`
      # (`Fields.read`). Raises `Refused` when there is nothing to read it
      # from; a host that holds no notes refuses every one.
      def field(value : Value, name : String) : Value
        raise Refused.new("this notebook cannot read #{name}")
      end

      # What `ask` finds in its note, in the note's order; empty when it
      # finds nothing (SPEC 2, *Finding things in a note*). Raises `Refused`
      # for a query the note's format does not read.
      def find(ask : Ask) : Array(Spot)
        raise Refused.new("this notebook cannot find things in a note")
      end

      # What `Find` gives for `ask` in each of `notes`, by note, as a list; a
      # note that holds none of it is left out. All of `notes` are one read,
      # since a list may be every page under a note.
      def things(notes : Array(Int64), ask : Ask) : Hash(Int64, Value)
        raise Refused.new("this notebook cannot find things in a note")
      end

      # Where a value a name holds is now. Raises `Refused` when it is gone.
      def spot(value : Value) : Spot
        raise Refused.new("this notebook cannot find things in a note")
      end

      # Read-only lookups a condition or an `Expect` line checks (slice
      # RL6). Each has a body, so a host that runs no conditions need not
      # answer them; it reads as a notebook with nothing in it.
      #
      # A note's format and body, or nil when there is no such note.
      def note_text(note : Int64) : {String, String}?
        nil
      end

      # How many of a note's tasks are open, and how many done, as the
      # notebook's task lists count them; nil when it has no tasks to read.
      def task_counts(note : Int64) : {Int32, Int32}?
        nil
      end

      # How many child notes a note has.
      def child_count(note : Int64) : Int32?
        nil
      end

      # A throwaway notebook holding exactly `samples`, and a host over it
      # (ADR-0064, section 8). `name` says which example it is for: a
      # second call with the same name replaces the first's notebook, so
      # an example's output stays until that example runs again. Nothing
      # it writes reaches this host's notebook.
      abstract def scratch(name : String, samples : Array(SampleNote)) : Host
    end

    enum Status
      Ready
      Paused
      Done
      Failed
      Stopped
      # A condition stopped the run before its first step, and nothing
      # was written (slice RL6).
      Skipped
    end

    # `Read` is a step that read a set and bound it, writing nothing.
    # `NotKept` is a step of a list call that wrote, before a later item
    # failed: the call writes all of its items or none (REVIEW 2468 item 4),
    # so what it wrote was taken back (SPEC 6, *What a run records*).
    enum Outcome
      Pending
      Read
      Written
      AlreadyDone
      Failed
      NotKept
    end

    # One step as written: its note line, the verb or clause the linter
    # chose for it and the tokens filling its slots, and the name it
    # binds, or the names it splits what it gives into (`split`, when it
    # names several; RL8). A step that calls a verb note carries that
    # note's id and title and the note's own steps, planned the same way
    # (`inner`); a built-in's step has none. A call to the note's own verb
    # carries the note's id, and the verb's line as `local_line`. A call
    # to a clause for a list carries both of its clauses as `list`, and the
    # call on the rest is `rest` (RL8). A call `MAX_DEPTH` calls deep, or
    # past `PLANNED_STEPS`, has no steps planned: `cut` says why, and it
    # stops the run.
    record Step, line : Int32, signature : Signature, slots : Array({Slot, Token}), bind : String?,
      verb_note : Int64? = nil, verb_title : String = "", inner : Array(Step) = [] of Step,
      local_line : Int32? = nil, split : Array(String) = [] of String,
      list : ListCall? = nil, rest : Bool = false, cut : String? = nil

    # What one step did: its outcome, the reason when it failed, the
    # changes its preview named, what it could not predict, the
    # bindings after it, and the verb's record of how to take it back. A
    # call to a verb note keeps a record per step of the note's
    # (`children`), and its own changes are theirs, in order.
    #
    # `node` is the step's node in the plan the run follows, and a call's
    # children are made from its node's plan when the run compiles it
    # (`compile.cr`), not from the step's text.
    class Record
      getter step : Step
      property children = [] of Record
      property node : Plan::Node? = nil
      property outcome : Outcome = Outcome::Pending
      property reason : String? = nil
      property changes = [] of Change
      property unpredicted = [] of String
      property bindings = {} of String => Value
      # Each binding's kind as its slot or its step declares it: a verb
      # note's slots, the date words and an `as x` (plan 430 backlog (v)).
      # A name with no entry has no declared kind.
      property kinds = {} of String => Kind
      property done : Done? = nil
      # A set step's items, in order, each with its own changes and Done
      # (`changes` and `unpredicted` are theirs, together). A step that
      # failed keeps the items before the one it failed at, none kept, and
      # `failed_item` is that one, counted from 1.
      property items = [] of Item
      property failed_item : Int32? = nil

      def initialize(@step)
      end

      def call? : Bool
        !@step.verb_note.nil?
      end

      # The records that run a built-in, this one's or those under it, in
      # the order they run. (A list, not a yielding walk: Crystal inlines
      # a block, so a recursive yield cannot compile.)
      def leaves : Array(Record)
        found = [] of Record
        each_under { |record| found << record unless record.call? }
        found
      end

      # This record and each under it, in the order they run, by a list of
      # what is left: a list call's records are as deep as its list is long.
      def each_under(& : Record ->) : Nil
        waiting = [self] of Record
        while record = waiting.pop?
          yield record
          record.children.reverse_each { |child| waiting << child }
        end
      end

      # After an undo: each record that wrote, this one or one under it,
      # back to not run. The rest keep what they say, as before slice 4a
      # (burl-support2's break pass): a failed step stays failed, with
      # its reason, and a step that was already done stays so.
      def reset_written! : Nil
        each_under do |record|
          next unless record.outcome.written?
          record.outcome = Outcome::Pending
          record.done = nil
          record.items = [] of Item
        end
      end

      # What an undo takes back for this record, in the order it was
      # written: a set step's Done per item, or its one Done.
      def dones : Array(Done)
        return @items.compact_map(&.done) unless @items.empty?
        (done = @done) ? [done] : [] of Done
      end
    end

    # One item of a set step (ADR-0064, ruling 8): its place in the set,
    # counted from 1, its label (a row's first cell), what its run changed
    # or its preview would, what that cannot predict, and its Done, nil
    # when nothing was written for it or nothing from the step was kept.
    record Item, index : Int32, label : String, changes : Array(Change),
      unpredicted : Array(String), done : Done? = nil

    # A call to a verb's clause for a list that has a clause for an empty
    # list beside it (RL8): the list slot's name, the names the clause gives
    # the rest of its list, and the planned steps of both clauses. The
    # compile pass picks one by the list's count when it reaches the call
    # (`Run#compile_call`). The call on the rest is planned no deeper: it
    # takes the same clauses, so a list of any length plans in one pass.
    class ListCall
      getter slot : String
      getter rests : Array(String)
      getter line : Int32
      property inner = [] of Step
      property empty = [] of Step

      def initialize(@line, @slot, @rests)
      end
    end

    # Steps from `reads`, each call planned with the steps it runs under
    # it: a private verb's from its own block in the note (`all`, whose
    # text is `body`), a verb note's from the clause the linter chose. The
    # linter refuses a cycle and a chain deeper than `MAX_DEPTH`, so a
    # recipe that may run ends here. Planning stops a level past that limit
    # as well, leaving the deepest call's steps unplanned, so a call that
    # loops cannot plan forever if a mark is ever missed. `list` is the
    # call to a clause for a list whose steps these are, if any: in it, the
    # call on the rest plans no deeper (`ListCall`). `made` counts the
    # steps, and past `PLANNED_STEPS` no call is planned further.
    def self.planned(reads : Array(StepRead), all : Array(StepRead), vocabulary : Vocabulary,
                     own : Int64?, depth : Int32 = 0, body : String? = nil, list : ListCall? = nil,
                     made : Planning = Planning.new) : Array(Step)
      reads.map do |read|
        made.count
        sig = read.signature
        names = read.names.map(&.text)
        # Destructure always names cells or parts, even one.
        cells = sig.origin.built_in? && TaskSets::DESTRUCTURES.includes?(sig.name)
        bind = names.size == 1 && !cells ? names[0] : nil
        split = names.size > 1 || cells ? names : [] of String
        case sig.origin
        in .local?
          note = own || 0_i64
          callee = {all, body, note}
          planned_call(read, sig, bind, split, note, sig.label, callee, vocabulary, depth, list, sig.line, made)
        in .notebook?
          id = sig.note_id || 0_i64
          title = vocabulary.verb_notes[id]?.try(&.title) || sig.name
          text = vocabulary.body(id)
          reads_of = made.reads(id, text, vocabulary)
          planned_call(read, sig, bind, split, id, title, {reads_of, text, id}, vocabulary, depth, list, nil, made)
        in .built_in?
          Step.new(read.line, sig, read.slots, bind, split: split)
        end
      end
    end

    # A call to a verb, planned with the steps of the clause it calls.
    # `callee` is that verb's note: its steps as read, its text and its id.
    private def self.planned_call(read : StepRead, sig : Signature, bind : String?, split : Array(String),
                                  note : Int64, title : String, callee : {Array(StepRead), String?, Int64},
                                  vocabulary : Vocabulary, depth : Int32, list : ListCall?, local : Int32?,
                                  made : Planning) : Step
      all, text, id = callee
      if list && sig.line == list.line && on_the_rest?(read, list)
        return Step.new(read.line, sig, read.slots, bind, note, title, local_line: local, split: split, list: list, rest: true)
      end
      if depth >= MAX_DEPTH || made.over?
        cut = made.over? ? TOO_MANY_STEPS : "Verbs nest more than #{MAX_DEPTH} deep here; the limit is #{MAX_DEPTH}."
        return Step.new(read.line, sig, read.slots, bind, note, title, local_line: local, split: split, cut: cut)
      end
      at = sig.line
      clause_reads = all.select(&.block.== at)
      found = text.try { |t| EmptyClause.list_clause(Parser.note(t).blocks, at) }
      unless found
        inner = planned(clause_reads, all, vocabulary, id, depth + 1, text, made: made)
        return Step.new(read.line, sig, read.slots, bind, note, title, inner, local_line: local, split: split)
      end
      empty_at, slot, rests = found
      call = ListCall.new(at, slot, rests)
      call.inner = planned(clause_reads, all, vocabulary, id, depth + 1, text, call, made)
      call.empty = planned(all.select(&.block.== empty_at), all, vocabulary, id, depth + 1, text, made: made)
      Step.new(read.line, sig, read.slots, bind, note, title, call.inner, local_line: local, split: split, list: call)
    end

    # Whether `read`, in a clause for a list, gives that clause the rest of
    # its own list.
    private def self.on_the_rest?(read : StepRead, list : ListCall) : Bool
      read.slots.any? { |slot, token| slot.name == list.slot && token.kind.word? && list.rests.includes?(token.text) }
    end

    # Verb note `id`'s steps: those of the clause written at `block`, or
    # of its first block, each call planned with its own steps under it.
    def self.verb_steps(vocabulary : Vocabulary, id : Int64, block : Int32? = nil, depth : Int32 = 0) : Array(Step)
      body = vocabulary.body(id) || return [] of Step
      reads = Calls.step_reads(body, vocabulary, id)
      at = block || Parser.note(body).export.try(&.line) || 0
      planned(reads.select(&.block.== at), reads, vocabulary, id, depth, body)
    end

    getter records : Array(Record)
    getter status : Status = Status::Ready
    getter today : Time

    def initialize(@host : Host, steps : Array(Step), @today : Time)
      @records = steps.map { |step| Record.new(step) }
      @bindings = {} of String => Value
      date_words.each { |word, value| @bindings[word] = value }
      @kinds = date_kinds
      @patterns = {} of String => Filled
      @frames = [Frame.new(@records, @bindings, nil, @kinds)]
    end

    # Each binding in scope's declared kind, beside `#bindings`.
    def kinds : Hash(String, Kind)
      @kinds
    end

    # The date words, each a date.
    private def date_kinds : Hash(String, Kind)
      date_words.keys.to_h { |word| {word, Kind::Date} }
    end

    # The date words and their values on this run's day, which are
    # bindings every step can read.
    def date_words : Hash(String, String)
      {"today" => day(0), "yesterday" => day(-1), "tomorrow" => day(1)}
    end

    private def day(offset : Int32) : String
      (@today + offset.days).to_s("%Y-%m-%d")
    end

    # The bindings in scope now: the recipe's, or, inside a verb note's
    # frame, that verb's.
    def bindings : Hash(String, Value)
      @bindings
    end

    # What a preview says of one step: what it would change, what it
    # cannot predict, and, when it cannot be previewed, why.
    #
    # A set step's foresight lists each item's changes under it (`items`),
    # and one that would fail names the item it fails at (`failed_item`).
    # A `Tasks of` whose matching query held a date word carries the query
    # as it runs (`query`), which the preview shows under the step (frame
    # rl6-match-01). `adds` is what a step that waits will add to a note not
    # made yet, which the preview shows in place of `reason`.
    record Foresight, step : Step, changes : Array(Change), unpredicted : Array(String),
      reason : String? = nil, binds : String? = nil, bound : Value? = nil,
      items : Array(Item) = [] of Item, failed_item : Int32? = nil,
      passes : Array(Pass) = [] of Pass, list_call : Bool = false, query : String? = nil,
      adds : Adds? = nil

    # One item a list call goes through, as its preview shows it (RL8,
    # frame rl8-06): the item's label and what it is (`word`: "task",
    # "row"), what the steps before the call on the rest would change, and
    # what the steps after it would, which run once the rest is done, from
    # the last item back (REVIEW 2468 item 3). Each change is said with the
    # built-in that would make it, so a preview can word it as that step.
    record Pass, label : String, word : String, before : Array(Said), after : Array(Said)

    # What one built-in step would change: its registry name and changes.
    record Said, verb : String, changes : Array(Change)

    # Every step's preview, in order, writing nothing (item 9: "Nothing is
    # written until run it"): the plan a compile makes now, drawn. A value
    # an earlier step binds, or a note an earlier step writes, is not known
    # until that step runs, so a step that reads one says which line it
    # waits on rather than guessing. A call to a verb note previews the
    # note's own steps, in its own scope, and says all they would do. The
    # records keep the plan, though a run compiles its own when it starts.
    def preview : Array(Foresight)
      plan = compile
      attach(@records, plan)
      plan.map { |node| sight(node) }
    end

    # The previews of a verb note's steps run on their own, its slots
    # given `values` (REVIEW 1528 item 5): in the scope a call would give
    # them -- the date words and its slots -- writing nothing. A step that
    # reads a slot with no value says so, as one that reads a value an
    # earlier step binds waits on it.
    def preview_given(slots : Array(Slot), values : Hash(String, Value)) : Array(Foresight)
      unset = [] of String
      slots.each do |slot|
        if value = values[slot.name]?
          @bindings[slot.name] = value
          @kinds[slot.name] = slot.kind
        else
          unset << slot.name
        end
      end
      compile_plan(@records.map(&.step), unset).map { |node| sight(node) }
    end

    # A name `step` reads that an earlier step binds and this preview
    # cannot know yet: a bare name in a slot, or a `{name}` inside a
    # quoted value (burl-support P1).
    private def waited_name(step : Step, waiting : Hash(String, Int32)) : String?
      step.slots.each do |slot, token|
        words_read(slot, token).each do |word|
          names = [word, Fields.ref(word).try(&.name)].compact
          names.each { |n| return n if waiting.has_key?(n) && !@bindings.has_key?(n) }
        end
      end
      nil
    end

    # The words `token` reads as names: itself, or those in its braces. A
    # fence and a literal read none.
    private def words_read(slot : Slot, token : Token) : Array(String)
      return [token.text] if bare?(token)
      return [] of String if slot.literal || token.block.try(&.fence)
      (token.block ? Braces.of_block(token.text) : Braces.of(token.text)).map(&.word)
    end

    # A token read as a name.
    private def bare?(token : Token) : Bool
      token.kind.word?
    end

    # Whether `step` is one of the steps that read tasks, which the
    # language runs itself rather than asking the host's verbs.
    private def reader?(step : Step) : Bool
      step.signature.origin.built_in? && TaskSets.reader?(step.signature.name)
    end

    # What a reading step gives: a note's rows or files, or the tasks of
    # `Tasks of` (ADR-0064, rulings 6 and 7; RL8 unit 5c).
    private def read_set(step : Step) : Value
      return read_find(step) if step.signature.name == Find::FIND
      return read_cut(step) if Find::CUTS.has_key?(step.signature.name)
      if Made.step?(step.signature.name)
        return Made.value(step.signature.name, step.slots.map { |slot, token| slot_value(slot, token) })
      end
      return read_rows_from(step) if step.signature.name == RowsFrom::NAME
      values = {} of String => Value
      patterns = {} of String => Filled
      step.slots.each do |slot, token|
        if TaskSets.pattern?(step.signature.name, slot.name)
          patterns[slot.name] = filled(slot, token)
        else
          values[slot.name] = slot_value(slot, token)
        end
      end
      # Decompose and Destructure give what they are given: the names in
      # their `as` split it (`#split`).
      return values["x"] if TaskSets::DECOMPOSE.values.includes?(step.signature.name)
      case step.signature.name
      when TaskSets::DESTRUCTURE
        values["r"]
      when TaskSets::DESTRUCTURE_TASK
        values["t"]
      when TaskSets::NOTES
        notes_filtered(values, patterns)
      when TaskSets::ROWS
        rows_of_note(values["n"])
      when TaskSets::FIND_TABLE
        rows_of_table(values["n"], values["tb"].as?(String) || "")
      when TaskSets::ATTACHMENTS
        attachments_of(values["n"])
      else
        tasks_filtered(values, patterns)
      end
    end

    # The matching query a `Tasks of` step runs with, when a date word in it
    # was made a date; nil for any other step or query.
    def dated_query(step : Step) : String?
      return nil unless step.signature.name == TaskSets::TASKS
      slot, token = step.slots.find { |s, _| s.name == "m" } || return nil
      written = slot_value(slot, token).as?(String) || return nil
      dated = TaskSets.dated(written, date_words)
      dated == written ? nil : dated
    end

    # `Tasks of`: a note's top-level tasks, open and done, or the list it
    # is given, then each filter the step wrote, every one holding.
    private def tasks_filtered(values : Hash(String, Value), patterns : Hash(String, Filled)) : Tasks
      x = values["x"]
      tasks = x.is_a?(Int64) ? TaskSets.top(tasks_of(x)) : given_tasks(x)
      values["s"]?.try { |s| tasks = TaskSets.with_status(tasks, s.as?(String) || "") }
      values["p"]?.try { |p| tasks = TaskSets.with_project(tasks, p.as?(String) || "") }
      if note = values["n"]?
        tasks = tasks_not_in(tasks, note, values["c"]?.try(&.as?(String)), values.has_key?("c"))
      end
      patterns["m"]?.try { |m| tasks = matching(tasks, m) }
      values["xs"]?.try { |s| tasks = TaskSets.without(tasks, TaskSets.with_status(tasks, s.as?(String) || "")) }
      values["xp"]?.try { |p| tasks = TaskSets.without(tasks, TaskSets.with_project(tasks, p.as?(String) || "")) }
      tasks
    end

    # `Notes of`: a note's children, archived ones included, or the list it
    # is given, then each filter the step wrote, every one holding.
    private def notes_filtered(values : Hash(String, Value), patterns : Hash(String, Filled)) : Notes
      x = values["x"]
      notes = x.is_a?(Int64) ? notes_of(x) : (x.as?(Notes) || raise PathMissing.new("notes are needed here"))
      values["s"]?.try { |s| notes = TaskSets.notes_with_status(notes, s.as?(String) || "") }
      values["t"]?.try { |t| notes = TaskSets.notes_with_title(notes, t.as?(String) || "") }
      patterns["l"]?.try { |l| notes = TaskSets.notes_with_title_like(notes, l) }
      patterns["r"]?.try { |r| notes = TaskSets.notes_with_title_matching(notes, r) }
      values["xs"]?.try { |s| notes = TaskSets.without(notes, TaskSets.notes_with_status(notes, s.as?(String) || "")) }
      values["xt"]?.try { |t| notes = TaskSets.without(notes, TaskSets.notes_with_title(notes, t.as?(String) || "")) }
      patterns["xl"]?.try { |l| notes = TaskSets.without(notes, TaskSets.notes_with_title_like(notes, l)) }
      patterns["xr"]?.try { |r| notes = TaskSets.without(notes, TaskSets.notes_with_title_matching(notes, r)) }
      notes
    end

    # The notes directly under note `id`, in tree order, by the host.
    private def notes_of(id : Int64) : Notes
      @host.collection(id, Kind::Notes).as?(Notes) ||
        raise Refused.new("#{@host.title(id) || "note #{id}"} has no notes to read")
    end

    # The tasks `note` has not got: the first column of its table, or the
    # column `column` when `by` named one, or its tasks when it has no table.
    # A markdown note can have both, and there its table is read, as it was
    # before its checkboxes were tasks.
    private def tasks_not_in(tasks : Tasks, note : Value, column : String?, by : Bool) : Tasks
      return rows_not_in(tasks, note, column) if by
      begin
        rows_not_in(tasks, note, nil)
      rescue ex : Refused
        other = begin
          tasks_of(note)
        rescue Refused
          raise ex
        end
        TaskSets.not_in(tasks, other)
      end
    end

    # The tasks of `tasks` that table note `note` has not got in `column`,
    # or in its first column.
    private def rows_not_in(tasks : Tasks, note : Value, column : String?) : Tasks
      id = note.as?(Int64) || raise PathMissing.new("a note is needed here")
      TaskSets.not_in(tasks, rows_of_note(id), column, @host.title(id) || "note #{id}")
    end

    # A table note's rows: its first table's, by the host.
    private def rows_of_note(note : Value) : Rows
      id = note.as?(Int64) || raise PathMissing.new("a note is needed here")
      @host.collection(id, Kind::Rows).as?(Rows) ||
        raise Refused.new("#{@host.title(id) || "note #{id}"} has no table")
    end

    # The rows of the table a heading names in a note, by the
    # host, as written in the step: a name, or a name and the heading's
    # line id (RL9a).
    private def rows_of_table(note : Value, table : String) : Rows
      id = note.as?(Int64) || raise PathMissing.new("a note is needed here")
      @host.table_rows(id, table).as?(Rows) ||
        raise Refused.new("#{@host.title(id) || "note #{id}"} has no table named #{table}")
    end

    # A note's attached files, in the order the host lists them.
    private def attachments_of(note : Value) : Attachments
      id = note.as?(Int64) || raise PathMissing.new("a note is needed here")
      @host.collection(id, Kind::Attachments).as?(Attachments) ||
        raise Refused.new("#{@host.title(id) || "note #{id}"} has no attachments to read")
    end

    private def tasks_of(note : Value) : Tasks
      id = note.as?(Int64) || raise PathMissing.new("a note is needed here")
      @host.collection(id, Kind::Tasks).as?(Tasks) ||
        raise Refused.new("#{@host.title(id) || "note #{id}"} has no tasks to read")
    end

    private def given_tasks(value : Value) : Tasks
      value.as?(Tasks) || raise PathMissing.new("tasks are needed here")
    end

    # The built-in a step runs, by its registry name, or nil.
    private def verb_of(step : Step) : String?
      sig = step.signature
      sig.name if sig.origin.built_in? && @host.verb?(sig.name)
    end

    # What `as x` binds after `step`: the slot its verb names as its
    # result (`Spec#result_slot`: attachment.rename's new name), else the
    # note its run returned, else -- a step already done, which ran nothing
    # -- the note its own note slot named (burl-support F1, F2). Nil when
    # none can be read.
    private def result_value(step : Step, args : JSON::Any, note : Int64?) : Value?
      verb = verb_of(step)
      if slot = verb.try { |v| @host.result_slot(v) }
        file = args[slot]?.try(&.as_s?) || return nil
        after = verb.try { |v| @host.attachment_slots(v) }.try { |slots| args[slots[1]]?.try(&.as_i64?) }
        return after ? Attached.new(after, file) : file
      end
      return note if note
      own = step.signature.slots.find(&.kind.note?) || return nil
      args[own.name]?.try(&.as_i64?)
    end

    # The name `step` binds and its value before it runs. A value is known
    # only when the verb names the slot it returns (`Spec#result_slot`, so
    # the argument as given, date words filled in). `result_value`'s other
    # readings -- the note a run returned, the step's first note slot --
    # are for after a run: before it, a verb that creates a note would be
    # given the note it was made under. Frame vn-verb-preview draws the
    # known case as "shot = 2026-08-23.png"; a later step that reads the
    # name still waits (`compile_steps`).
    private def binding_of(step : Step, args : JSON::Any) : {String?, Value?}
      name = step.bind
      return {nil, nil} unless name && step.signature.result
      slot = verb_of(step).try { |verb| @host.result_slot(verb) }
      {name, slot.try { |s| args[s]?.try(&.as_s?) }}
    end

    # A note path, as a quoted note slot writes one, that no note has.
    class PathMissing < Exception
    end

    # The verb's arguments for `step` with the bindings in scope.
    #
    # Every call also carries `_run_today`, this run's own day, so one run
    # fills one day (plan 430 backlog (r)). A verb that dates what it
    # writes (note.from_template's `{today}`) would otherwise read the
    # clock at each step, and a step-through paused across midnight -- or
    # slice 6's late run of a missed occurrence -- would write two days.
    # It is a hidden context argument agreed with burl-tables: no slot can
    # spell it (`Verbs.slots` refuses a name starting with `_`), and a
    # verb that does not read it ignores it.
    private def arguments(step : Step) : JSON::Any?
      hash = {"_run_today" => JSON::Any.new(@today.to_s("%Y-%m-%d"))}
      step.slots.each do |slot, token|
        # A list reaches a call as the caller holds it (`#frame_bindings`).
        # A built-in is given rows alone, all of them at once: `Replace
        # rows` writes a table in one go (epic RECIPES 2).
        if slot.kind.set?
          hash[slot.name] = all_rows(slot, token) if slot.kind.rows? && step.signature.origin.built_in?
          next
        end
        if part = slot.part
          # A place goes as the one thing it finds, once for all its parts.
          hash[part.slot] = spot(step, part.slot).to_json_any unless hash.has_key?(part.slot)
        elsif slot.each
          list = hash[slot.name]?.try(&.as_a) || [] of JSON::Any
          hash[slot.name] = JSON::Any.new(list + [value(slot, token)])
        else
          hash[slot.name] = value(slot, token)
          # A fence goes twice: what is in it, and the fence whole. A name
          # with a dot is no slot's, so it can hide none.
          token.block.try { |under| hash["#{slot.name}.fence"] = JSON::Any.new(under.written) if under.fence }
          read_from(slot, token).try do |note, line|
            hash["#{slot.name}.note"] = JSON::Any.new(note)
            hash["#{slot.name}.line"] = JSON::Any.new(line)
          end
        end
      end
      check_attached!(step, hash)
      JSON::Any.new(hash)
    end

    # Every row of the list `token` gives, as a verb is given one. The rows
    # typed under a step are filled once, where they are read (`#rows_of`).
    private def all_rows(slot : Slot, token : Token) : JSON::Any
      rows = token.kind.json? ? rows_of(token) : slot_value(slot, token).as?(Rows)
      raise PathMissing.new("rows are needed here") unless rows
      JSON::Any.new(rows.items.map(&.to_json_any))
    end

    # The note and the line the row a name holds was read from, for a step
    # that writes to it. Nil for any other value, and for a row that was
    # typed or declared.
    private def read_from(slot : Slot, token : Token) : {Int64, String}?
      return nil unless slot.kind.row? && bare?(token)
      row = named(token.text).as?(Row) || return nil
      note, line = row.note, row.id
      note && line ? {note, line} : nil
    end

    # A step that names an attachment binding on a note it is not on fails
    # before its verb runs, saying where the file is (REVIEW 2139): "shot is
    # on Inbox, not Pictures".
    private def check_attached!(step : Step, args : Hash(String, JSON::Any)) : Nil
      slots = verb_of(step).try { |verb| @host.attachment_slots(verb) } || return
      given = args[slots[0]]?.try(&.as_i64?) || return
      step.slots.each do |slot, token|
        next unless slot.kind.attachment? && bare?(token)
        attached = @bindings[token.text]?.as?(Attached) || next
        next if attached.note == given
        raise PathMissing.new("#{token.text} is on #{@host.title(attached.note) || "note #{attached.note}"}, not #{@host.title(given) || "note #{given}"}")
      end
    end

    private def value(slot : Slot, token : Token) : JSON::Any
      if token.kind.json?
        # A row slot: the one row, each cell filled as a quote is.
        row = rows_of(token).items.first? || raise PathMissing.new("this has no row")
        return JSON::Any.new(row.cells.transform_values { |cell| JSON::Any.new(cell) })
      end
      case bound = slot_value(slot, token)
      in Int64       then JSON::Any.new(bound)
      in String      then JSON::Any.new(bound)
      in Attached    then JSON::Any.new(bound.filename)
      in Attachments then JSON::Any.new(bound.items.map { |file| JSON::Any.new(file.filename) })
      in Notes       then JSON::Any.new(bound.items.map { |note| JSON::Any.new(note.id) })
      in Task        then bound.to_json_any
      in Tasks       then JSON::Any.new(bound.items.map(&.to_json_any))
      in HeadingItem, LineItem, CodeItem
        JSON::Any.new({"note" => JSON::Any.new(bound.note.to_s), "line" => JSON::Any.new(bound.line)} of String => JSON::Any)
      in Headings, Lines, Codes
        JSON::Any.new(bound.item_labels.map { |label| JSON::Any.new(label) })
        # A cell is text by now: one written under a step was filled when the
        # step was read (`#rows_of`), and one read from a note never is.
      in Row  then bound.to_json_any
      in Rows then JSON::Any.new(bound.items.map { |item| JSON::Any.new(item.cells.transform_values { |cell| JSON::Any.new(cell) }) })
      end
    end

    # The value `token` gives `slot`, with the bindings in scope: a link's
    # note, a bound name's value, or a quote with its words filled in.
    private def slot_value(slot : Slot, token : Token) : Value
      case token.kind
      in TokenKind::Link
        token.ref.try { |ref| @host.resolve(ref) } ||
          raise PathMissing.new("there is no note #{token.text}")
      in TokenKind::Word
        named(token.text) || raise PathMissing.new("#{token.text} has no value")
      in TokenKind::Json
        # A table written under the step, given to a slot for rows: burl's
        # own Make note ... with {rows: rows} (RL8 unit 4b1; RL4's table).
        raise PathMissing.new("rows are given here, not a value a name holds") unless slot.kind.rows?
        rows_of(token)
      in TokenKind::Quoted
        return resolve_path(token.text) if slot.note?
        slot.literal ? token.text : expand(token.text)
      in TokenKind::Block
        raise PathMissing.new("a text block is text, not #{Linter.a(slot.kind)}") unless slot.kind.text?
        block_text(slot, token)
      end
    end

    # The note "A > B > C" names: A a top-level note, B a child of A
    # titled so, and so on. Titles match as wiki links do, ignoring case.
    # The path is split before its words in braces are filled, so a title
    # that holds a > is still one title.
    def resolve_path(path : String) : Int64
      parent = nil.as(Int64?)
      titles = path.split('>').map { |title| expand(title.strip) }
      titles.each do |title|
        match = @host.child(parent, title)
        raise PathMissing.new("there is no note #{titles.join(" > ")}") unless match
        parent = match
      end
      parent || raise PathMissing.new("there is no note #{path}")
    end
  end
end

require "./adds"
require "./compile"
require "./compile_writes"
require "./planning"
require "./run_frames"
require "./run_room"
require "./run_sets"
require "./run_values"
require "./run_find"
require "./run_rows"
require "./run_gate"
require "./run_split"
