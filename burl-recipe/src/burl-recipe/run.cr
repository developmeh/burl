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

    # A value a name holds: a note's id, text (a date, a file name), or an
    # attachment with its note.
    alias Value = Int64 | String | Attached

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
    end

    enum Status
      Ready
      Paused
      Done
      Failed
      Stopped
    end

    enum Outcome
      Pending
      Written
      AlreadyDone
      Failed
    end

    # One step as written: its note line, the verb or clause the linter
    # chose for it and the tokens filling its slots, and the name it
    # binds. A step that calls a verb note carries that note's id and
    # title and the note's own steps, planned the same way (`inner`); a
    # built-in's step has none. A call to the note's own verb carries the
    # note's id, and the verb's line as `local_line`.
    record Step, line : Int32, signature : Signature, slots : Array({Slot, Token}), bind : String?,
      verb_note : Int64? = nil, verb_title : String = "", inner : Array(Step) = [] of Step,
      local_line : Int32? = nil

    # What one step did: its outcome, the reason when it failed, the
    # changes its preview named, what it could not predict, the
    # bindings after it, and the verb's record of how to take it back. A
    # call to a verb note keeps a record per step of the note's
    # (`children`), and its own changes are theirs, in order.
    class Record
      getter step : Step
      getter children : Array(Record)
      property outcome : Outcome = Outcome::Pending
      property reason : String? = nil
      property changes = [] of Change
      property unpredicted = [] of String
      property bindings = {} of String => Value
      property done : Done? = nil
      # A set step's items, in order, each with its own changes and Done
      # (`changes` and `unpredicted` are theirs, together). A step that
      # failed keeps the items before the one it failed at, none kept, and
      # `failed_item` is that one, counted from 1.
      property items = [] of Item
      property failed_item : Int32? = nil

      def initialize(@step)
        @children = [] of Record
        @step.inner.each { |inner| @children << Record.new(inner) }
      end

      def call? : Bool
        !@step.verb_note.nil?
      end

      # The records that run a built-in, this one's or those under it, in
      # the order they run. (A list, not a yielding walk: Crystal inlines
      # a block, so a recursive yield cannot compile.)
      def leaves : Array(Record)
        return [self] of Record unless call?
        @children.flat_map(&.leaves)
      end

      # After an undo: each record that wrote, this one or one under it,
      # back to not run. The rest keep what they say, as before slice 4a
      # (burl-support2's break pass): a failed step stays failed, with
      # its reason, and a step that was already done stays so.
      def reset_written! : Nil
        @children.each(&.reset_written!)
        return unless @outcome.written?
        @outcome = Outcome::Pending
        @done = nil
        @items = [] of Item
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

    # Steps from `reads`, each call planned with the steps it runs under
    # it: a private verb's from its own block in the note (`all`), a verb
    # note's from the clause the linter chose. The linter has already
    # refused a cycle and a chain deeper than `MAX_DEPTH`, so this ends.
    def self.planned(reads : Array(StepRead), all : Array(StepRead), vocabulary : Vocabulary,
                     own : Int64?) : Array(Step)
      reads.map do |read|
        sig = read.signature
        bind = read.binding.try(&.text)
        case sig.origin
        in .local?
          inner = planned(all.select(&.block.== sig.line), all, vocabulary, own)
          Step.new(read.line, sig, read.slots, bind, own || 0_i64, sig.label, inner, local_line: sig.line)
        in .notebook?
          id = sig.note_id || 0_i64
          title = vocabulary.verb_notes[id]?.try(&.title) || sig.name
          Step.new(read.line, sig, read.slots, bind, id, title, verb_steps(vocabulary, id, sig.line))
        in .built_in?
          Step.new(read.line, sig, read.slots, bind)
        end
      end
    end

    # Verb note `id`'s steps: those of the clause written at `block`, or
    # of its first block, each call planned with its own steps under it.
    def self.verb_steps(vocabulary : Vocabulary, id : Int64, block : Int32? = nil) : Array(Step)
      body = vocabulary.body(id) || return [] of Step
      reads = Calls.step_reads(body, vocabulary, id)
      at = block || Parser.note(body).export.try(&.line) || 0
      planned(reads.select(&.block.== at), reads, vocabulary, id)
    end

    getter records : Array(Record)
    getter status : Status = Status::Ready
    getter today : Time

    def initialize(@host : Host, steps : Array(Step), @today : Time)
      @records = steps.map { |step| Record.new(step) }
      @bindings = {} of String => Value
      date_words.each { |word, value| @bindings[word] = value }
      @frames = [Frame.new(@records, @bindings, nil)]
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
    record Foresight, step : Step, changes : Array(Change), unpredicted : Array(String),
      reason : String? = nil, binds : String? = nil, bound : Value? = nil,
      items : Array(Item) = [] of Item, failed_item : Int32? = nil

    # Every step's preview, in order, writing nothing (item 9: "Nothing is
    # written until run it"). A value an earlier step binds is not known
    # until that step runs, so a step that reads one says which line it
    # waits on rather than guessing. A call to a verb note previews the
    # note's own steps, in its own scope, and says all they would do.
    def preview : Array(Foresight)
      foresee_all(@records.map(&.step))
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
        else
          unset << slot.name
        end
      end
      foresee_all(@records.map(&.step), unset)
    end

    # Each step's foresight, in order. `unset` names slots no value was
    # given for: a step that reads one waits on it. Line 0 in `waiting`
    # stands for "a value you give", never a line of the note.
    private def foresee_all(steps : Array(Step), unset : Array(String) = [] of String) : Array(Foresight)
      waiting = {} of String => Int32
      unset.each { |name| waiting[name] = 0 }
      steps.map do |step|
        if name = step.bind
          waiting[name] = step.line
        end
        foresee(step, waiting)
      end
    end

    private def foresee(step : Step, waiting : Hash(String, Int32)) : Foresight
      none = [] of Change
      if name = waited_name(step, waiting)
        line = waiting[name]
        return Foresight.new(step, none, [] of String, "needs a value for #{name}") if line.zero?
        return Foresight.new(step, none, [] of String, "known once line #{line} has run")
      end
      return foresee_call(step) if step.verb_note
      verb = verb_of(step) || return Foresight.new(step, none, [] of String, "no verb runs this step")
      return foresee_set(step, verb) if set_token(step)
      args = arguments(step) || return Foresight.new(step, none, [] of String, "a value cannot be read")
      preview = @host.preview(verb, args)
      Foresight.new(step, preview.changes, preview.unpredicted, nil, *binding_of(step, args))
    rescue ex : Refused | PathMissing
      Foresight.new(step, [] of Change, [] of String, "would fail: #{ex.message}")
    end

    # A call's preview: the verb note's own steps, previewed in a scope
    # of its slots, their changes in order. The first of them that cannot
    # be previewed gives the call its reason, naming its line in the
    # verb note.
    private def foresee_call(step : Step) : Foresight
      scope = frame_bindings(step)
      outer = @bindings
      @bindings = scope
      inner = begin
        foresee_all(step.inner)
      ensure
        # The recipe's scope comes back however the verb's preview ends.
        @bindings = outer
      end
      changes = inner.flat_map(&.changes)
      unpredicted = inner.flat_map(&.unpredicted)
      reason = inner.find(&.reason).try { |sight| "line #{sight.step.line} of #{step.verb_title}: #{sight.reason}" }
      Foresight.new(step, changes, unpredicted, reason)
    end

    # A name `step` reads that an earlier step binds and this preview
    # cannot know yet: a bare name in a slot, or a `{name}` inside a
    # quoted value (burl-support P1).
    private def waited_name(step : Step, waiting : Hash(String, Int32)) : String?
      step.slots.each do |_, token|
        names = bare?(token) ? [token.text] : token.text.scan(/\{([^{}]*)\}/).map(&.[1])
        names.each { |n| return n if waiting.has_key?(n) && !@bindings.has_key?(n) }
      end
      nil
    end

    # A token read as a name.
    private def bare?(token : Token) : Bool
      token.kind.word?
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
    # name still waits (`foresee_all`).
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
        # A set is given one item at a time, as `_item` (`#item_args`).
        next if slot.kind.set?
        hash[slot.name] = value(slot, token)
      end
      check_attached!(step, hash)
      JSON::Any.new(hash)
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
      case token.kind
      in TokenKind::Link
        id = token.ref.try { |ref| @host.resolve(ref) } ||
             raise PathMissing.new("there is no note #{token.text}")
        JSON::Any.new(id)
      in TokenKind::Json
        # A row slot: the one row, each cell filled as a quote is.
        row = rows_of(token).items.first? || raise PathMissing.new("this has no row")
        JSON::Any.new(row.cells.transform_values { |cell| JSON::Any.new(expand(cell)) })
      in TokenKind::Word
        bound = @bindings[token.text]? || raise PathMissing.new("#{token.text} has no value")
        case bound
        in Int64    then JSON::Any.new(bound)
        in String   then JSON::Any.new(bound)
        in Attached then JSON::Any.new(bound.filename)
        end
      in TokenKind::Quoted
        text = expand(token.text)
        slot.kind.note? ? JSON::Any.new(resolve_path(text)) : JSON::Any.new(text)
      end
    end

    # "{today}" and the other date words, and any bound name, written
    # into a quoted value. A note binding writes the note's title.
    def expand(text : String) : String
      text.gsub(/\{([^{}]*)\}/) do |whole|
        case bound = @bindings[$~[1]]?
        when Int64    then @host.title(bound) || whole
        when String   then bound
        when Attached then bound.filename
        else               whole
        end
      end
    end

    # The note "A > B > C" names: A a top-level note, B a child of A
    # titled so, and so on. Titles match as wiki links do, ignoring case.
    def resolve_path(path : String) : Int64
      parent = nil.as(Int64?)
      path.split('>').map(&.strip).each do |title|
        match = @host.child(parent, title)
        raise PathMissing.new("there is no note #{path}") unless match
        parent = match
      end
      parent || raise PathMissing.new("there is no note #{path}")
    end
  end
end

require "./run_frames"
require "./run_sets"
