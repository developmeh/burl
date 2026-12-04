require "json"

module Burl
  module Recipe
    # Running a recipe (plan 430, slice 3). A run is a sequence of
    # recorded states: for each step, the values it was given, what it
    # did and what the bindings were after it (Paul, 2026-10-15: "every
    # value a step produces is bound to a name in the recipe text, and a
    # run is a sequence of states you can step, pause and inspect").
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
    # The run lives in memory and is gone when the app quits; persisting
    # runs is slice 6's, where schedules need a run's identity
    # (burl-coordinator, 2026-11-18, D2).
    class Run
      # A value a name holds: a note's id, or text (a date, a filename).
      alias Value = Int64 | String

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

      # One step as written: its note line, its verb and the tokens filling
      # its slots, and the name it binds. A step that calls a verb note
      # carries that note's id and title and the note's own steps, planned
      # the same way (`inner`); a built-in's step has none.
      record Step, line : Int32, phrase : Phrase, slots : Array({Verbs::Slot, Token}), bind : String?,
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
        property changes = [] of Verbs::Change
        property unpredicted = [] of String
        property bindings = {} of String => Value
        property done : Verbs::Done? = nil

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
        end
      end

      getter records : Array(Record)
      getter status : Status = Status::Ready
      getter today : Time

      # The steps of `body` (read as `format`), or a reason the recipe
      # cannot run at all. A recipe with any lint mark runs nothing:
      # preview, step-through and run are all off (item 8). A verb note on
      # its own does not run: it runs when a recipe calls it.
      #
      # The steps come from burl-recipe's linter, which chose each step's
      # verb or clause, so the runner runs exactly what the marks read
      # (plan 430, RL2). The Step shape below is the runner's own until
      # RL3 moves the interpreter onto the IR.
      def self.plan(body : String, format : String, vocabulary : Vocabulary, note_id : Int64?) : Array(Step) | String
        issues = Recipe.lint(body, format, vocabulary, note_id)
        return problems(issues.size) unless issues.empty?
        reads = Recipe.step_reads(body, format, vocabulary, note_id)
        return planned(reads, reads, vocabulary, note_id) unless format == FORMAT
        export = BurlRecipe::Parser.note(body).export
        return "A verb note runs when a recipe calls it." if export.try(&.kind.verb?)
        top = export.try(&.line) || 0
        planned(reads.select(&.block.== top), reads, vocabulary, note_id)
      end

      # Verb note `id`'s steps: those of the clause written at `block`, or
      # of its first block, each call planned with its own steps under it.
      def self.verb_steps(vocabulary : Vocabulary, id : Int64, block : Int32? = nil) : Array(Step)
        verb = vocabulary.verb_notes[id]? || return [] of Step
        body = verb.doc.lines.join('\n')
        reads = Recipe.step_reads(body, FORMAT, vocabulary, id)
        at = block || BurlRecipe::Parser.note(body).export.try(&.line) || 0
        planned(reads.select(&.block.== at), reads, vocabulary, id)
      end

      # Steps from `reads`, each call planned with the steps it runs under
      # it: a private verb's from its own block in the note (`all`), a verb
      # note's from the clause the linter chose. The linter has already
      # refused a cycle and a chain deeper than `MAX_DEPTH`, so this ends.
      private def self.planned(reads : Array(StepRead), all : Array(StepRead), vocabulary : Vocabulary,
                               own : Int64?) : Array(Step)
        reads.map do |read|
          sig = read.signature
          phrase = runner_phrase(sig)
          slots = read.slots.map { |slot, token| {slot, runner_token(token)} }
          bind = read.binding.try(&.text)
          case sig.origin
          in .local?
            inner = planned(all.select(&.block.== sig.line), all, vocabulary, own)
            Step.new(read.line, phrase, slots, bind, own || 0_i64, sig.label, inner, local_line: sig.line)
          in .notebook?
            id = sig.note_id || 0_i64
            title = vocabulary.verb_notes[id]?.try(&.title) || sig.name
            Step.new(read.line, phrase, slots, bind, id, title, verb_steps(vocabulary, id, sig.line))
          in .built_in?
            Step.new(read.line, phrase, slots, bind)
          end
        end
      end

      # The runner's own view of a signature: a built-in carries its
      # registry spec, which finds the verb to call.
      private def self.runner_phrase(sig : BurlRecipe::Signature) : Phrase
        if sig.origin.built_in? && (verb = Verbs.find(sig.name))
          Phrase.built_in(verb.verb_spec)
        else
          Phrase.new(sig.pattern, sig.name, sig.result, Verbs::Source::Notebook, sig.note_id)
        end
      end

      # The runner's token for a library token. A JSON value never reaches
      # here: no slot takes one yet, so the linter marks it and nothing runs.
      private def self.runner_token(token : BurlRecipe::Token) : Token
        kind = case token.kind
               in BurlRecipe::TokenKind::Link   then TokenKind::Link
               in BurlRecipe::TokenKind::Quoted then TokenKind::Quoted
               in BurlRecipe::TokenKind::Word, BurlRecipe::TokenKind::Json
                 TokenKind::Word
               end
        Token.new(kind, token.text, token.start, token.stop, token.ref, token.closed)
      end

      def self.problems(count : Int32) : String
        count == 1 ? "1 problem" : "#{count} problems"
      end

      def initialize(@notes : Notes, steps : Array(Step), @vocabulary : Vocabulary, @today : Time)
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
      record Foresight, step : Step, changes : Array(Verbs::Change), unpredicted : Array(String),
        reason : String? = nil, binds : String? = nil, bound : Value? = nil

      # Every step's preview, in order, writing nothing (item 9: "Nothing is
      # written until run it"). A value an earlier step binds is not known
      # until that step runs, so a step that reads one says which line it
      # waits on rather than guessing. A call to a verb note previews the
      # note's own steps, in its own scope, and says all they would do.
      def preview : Array(Foresight)
        foresee_all(@records.map(&.step))
      end

      # A verb note previewed on its own, its slots given `values` (REVIEW
      # 1528 item 5, Paul: "(b) Preview it with values you give"). Its
      # steps are previewed in the scope a call would give them -- the date
      # words and its slots -- writing nothing. A step that reads a slot
      # with no value says so, as one that reads a value an earlier step
      # binds waits on it. There is no run: a verb note runs when a recipe
      # calls it, under that recipe's acceptance. A string, as `.plan`'s,
      # when it cannot be previewed at all.
      def self.preview_verb(notes : Notes, vocabulary : Vocabulary, verb_id : Int64,
                            values : Hash(String, Value), today : Time) : Array(Foresight) | String
        verb = vocabulary.verb_notes[verb_id]? || return "This note is not a verb note."
        count = vocabulary.verb_problems(verb_id)
        return problems(count) if count > 0
        slots = verb.phrase.try(&.slots) || [] of Verbs::Slot
        new(notes, verb_steps(vocabulary, verb_id), vocabulary, today).preview_given(slots, values)
      end

      protected def preview_given(slots : Array(Verbs::Slot), values : Hash(String, Value)) : Array(Foresight)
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
        none = [] of Verbs::Change
        if name = waited_name(step, waiting)
          line = waiting[name]
          return Foresight.new(step, none, [] of String, "needs a value for #{name}") if line.zero?
          return Foresight.new(step, none, [] of String, "known once line #{line} has run")
        end
        return foresee_call(step) if step.verb_note
        verb = verb_of(step) || return Foresight.new(step, none, [] of String, "no verb runs this step")
        args = arguments(step) || return Foresight.new(step, none, [] of String, "a value cannot be read")
        preview = verb.preview(@notes, Verbs::Args.new(args))
        Foresight.new(step, preview.changes, preview.unpredicted, nil, *binding_of(step, args))
      rescue ex : Verbs::Refused | PathMissing
        Foresight.new(step, [] of Verbs::Change, [] of String, "would fail: #{ex.message}")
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
          names = token.kind.word? ? [token.text] : token.text.scan(/\{([^{}]*)\}/).map(&.[1])
          names.each { |n| return n if waiting.has_key?(n) && !@bindings.has_key?(n) }
        end
        nil
      end

      private def verb_of(step : Step) : Verbs::VerbForward?
        step.phrase.spec.try { |spec| Verbs.find(spec.name) }
      end

      # What `as x` binds after `step`: the slot its verb names as its
      # result (`Spec#result_slot`: attachment.rename's new name), else the
      # note its run returned, else -- a step already done, which ran nothing
      # -- the note its own note slot named (burl-support F1, F2). Nil when
      # none can be read.
      private def result_value(step : Step, args : JSON::Any, note : Int64?) : Value?
        if slot = step.phrase.spec.try(&.result_slot)
          return args[slot]?.try(&.as_s?)
        end
        return note if note
        own = step.phrase.slots.find(&.kind.note?) || return nil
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
        return {nil, nil} unless name && step.phrase.result
        slot = step.phrase.spec.try(&.result_slot)
        {name, slot.try { |s| args[s]?.try(&.as_s?) }}
      end

      # A note path, as a quoted note slot writes one, that no note has.
      class PathMissing < Exception
      end

      # The verb's arguments for `step` with the bindings in scope, or nil
      # after failing the step when a value cannot be read.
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
          hash[slot.name] = value(slot, token)
        end
        JSON::Any.new(hash)
      end

      private def value(slot : Verbs::Slot, token : Token) : JSON::Any
        case token.kind
        in TokenKind::Link
          id = token.ref.try { |ref| @vocabulary.resolve.call(ref) } ||
               raise PathMissing.new("there is no note #{token.text}")
          JSON::Any.new(id)
        in TokenKind::Word
          bound = @bindings[token.text]? || raise PathMissing.new("#{token.text} has no value")
          bound.is_a?(Int64) ? JSON::Any.new(bound) : JSON::Any.new(bound)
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
          when Int64  then @notes.find(bound).try(&.title) || whole
          when String then bound
          else             whole
          end
        end
      end

      # The note "A > B > C" names: A a top-level note, B a child of A
      # titled so, and so on. Titles match as wiki links do, ignoring case.
      def resolve_path(path : String) : Int64
        parent = nil.as(Int64?)
        path.split('>').map(&.strip).each do |title|
          match = @notes.children(parent).find { |n| n.title.compare(title, case_insensitive: true) == 0 }
          raise PathMissing.new("there is no note #{path}") unless match
          parent = match.id
        end
        parent || raise PathMissing.new("there is no note #{path}")
      end
    end
  end
end

require "./run_frames"
