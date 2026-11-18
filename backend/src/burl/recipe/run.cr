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
      # its slots, and the name it binds.
      record Step, line : Int32, phrase : Phrase, slots : Array({Verbs::Slot, Token}), bind : String?

      # What one step did: its outcome, the reason when it failed, the
      # changes its preview named, what it could not predict, the
      # bindings after it, and the verb's record of how to take it back.
      class Record
        getter step : Step
        property outcome : Outcome = Outcome::Pending
        property reason : String? = nil
        property changes = [] of Verbs::Change
        property unpredicted = [] of String
        property bindings = {} of String => Value
        property done : Verbs::Done? = nil

        def initialize(@step)
        end
      end

      getter records : Array(Record)
      getter status : Status = Status::Ready
      getter today : Time

      # The steps of `body` (read as `format`), or a reason the recipe
      # cannot run at all. A recipe with any lint mark runs nothing:
      # preview, step-through and run are all off (item 8).
      def self.plan(body : String, format : String, vocabulary : Vocabulary, note_id : Int64?) : Array(Step) | String
        issues = Recipe.lint(body, format, vocabulary, note_id)
        return problems(issues.size) unless issues.empty?
        docs = format == FORMAT ? [Document.new(body.split('\n'))] : Recipe.fences(body)
        return "A verb note runs when a recipe calls it, from slice 4." if docs.any?(&.head.verb?)
        steps = [] of Step
        docs.each do |doc|
          doc.body_lines.each do |i|
            tokens, name = Vocabulary.split_binding(doc.text(i))
            next if tokens.empty? || tokens[0].text == "When"
            phrase, slots = vocabulary.best(tokens).first
            if verb = phrase.note_id.try { |id| vocabulary.verb_notes[id]? }
              return "Line #{doc.number(i)} calls the verb note #{verb.title}, which runs from slice 4."
            end
            steps << Step.new(doc.number(i), phrase, slots, name.try(&.text))
          end
        end
        steps
      end

      def self.problems(count : Int32) : String
        count == 1 ? "1 problem" : "#{count} problems"
      end

      def initialize(@notes : Notes, steps : Array(Step), @vocabulary : Vocabulary, @today : Time)
        @records = steps.map { |step| Record.new(step) }
        @bindings = {} of String => Value
        date_words.each { |word, value| @bindings[word] = value }
      end

      # The date words and their values on this run's day, which are
      # bindings every step can read.
      def date_words : Hash(String, String)
        {"today" => day(0), "yesterday" => day(-1), "tomorrow" => day(1)}
      end

      private def day(offset : Int32) : String
        (@today + offset.days).to_s("%Y-%m-%d")
      end

      def bindings : Hash(String, Value)
        @bindings
      end

      # What a preview says of one step: what it would change, what it
      # cannot predict, and, when it cannot be previewed, why.
      record Foresight, step : Step, changes : Array(Verbs::Change), unpredicted : Array(String),
        reason : String? = nil

      # Every step's preview, in order, writing nothing (item 9: "Nothing is
      # written until run it"). A value an earlier step binds is not known
      # until that step runs, so a step that reads one says which line it
      # waits on rather than guessing.
      def preview : Array(Foresight)
        waiting = {} of String => Int32
        @records.map do |record|
          step = record.step
          if name = step.bind
            waiting[name] = step.line
          end
          foresee(step, waiting)
        end
      end

      private def foresee(step : Step, waiting : Hash(String, Int32)) : Foresight
        none = [] of Verbs::Change
        if name = waited_name(step, waiting)
          return Foresight.new(step, none, [] of String, "known once line #{waiting[name]} has run")
        end
        verb = verb_of(step) || return Foresight.new(step, none, [] of String, "no verb runs this step")
        args = arguments(step) || return Foresight.new(step, none, [] of String, "a value cannot be read")
        preview = verb.preview(@notes, Verbs::Args.new(args))
        Foresight.new(step, preview.changes, preview.unpredicted)
      rescue ex : Verbs::Refused | PathMissing
        Foresight.new(step, [] of Verbs::Change, [] of String, "would fail: #{ex.message}")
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

      # The index of the next step to run, or nil when none is left.
      def next_index : Int32?
        @records.index(&.outcome.pending?)
      end

      def finished? : Bool
        @status.done? || @status.failed? || @status.stopped?
      end

      # Runs the next step for real, and pauses after it. False when there
      # was nothing to run.
      def step! : Bool
        return false if finished?
        index = next_index || (@status = Status::Done; return false)
        record = @records[index]
        execute(record)
        if record.outcome.failed?
          @status = Status::Failed
        else
          @status = next_index ? Status::Paused : Status::Done
        end
        true
      end

      # Runs every remaining step, stopping at the first that fails.
      def run! : Nil
        while step!
          break if finished?
        end
      end

      # Stop: the steps run so far keep what they wrote (item 11).
      def stop! : Nil
        @status = Status::Stopped unless finished?
      end

      # Whether any step wrote, which is when `#undo!` has work.
      def wrote? : Bool
        @records.any?(&.outcome.written?)
      end

      # Takes back every written step, last first, through each verb's
      # undo, all or nothing: before undoing any, each note the run wrote
      # is checked against the hash the LAST step to write it recorded
      # (burl-tables' rule: checking every step's own hash up front fails
      # when two steps wrote one note). A note changed since refuses the
      # whole undo, naming it, and nothing is written. Each step's own
      # check then holds as its turn comes, since every undo restores its
      # notes byte for byte, archive's included (only the collapsed history
      # archiving dropped stays gone, which no note's hash covers).
      def undo! : Nil
        latest = {} of String => JSON::Any
        @records.each do |record|
          next unless record.outcome.written?
          record.done.try(&.undo["wrote"]?).try(&.as_h?).try(&.each { |id, hash| latest[id] = hash })
        end
        Verbs.check!(@notes, JSON::Any.new({"wrote" => JSON::Any.new(latest)}))
        # One window around every step's undo: a verb's undo can still
        # refuse for a reason the hashes do not cover (archive's parent gone
        # since, say), and then every step already undone in this loop rolls
        # back with it, so "nothing was undone" stays true (burl-support F3).
        # Each verb's own window joins this one (`WriteTransaction.open`
        # yields a connection it is given).
        @notes.atomically do
          @records.reverse_each do |record|
            next unless record.outcome.written? && (done = record.done)
            verb = verb_of(record.step) || next
            begin
              verb.undo(@notes, done.undo)
            rescue ex : Verbs::Refused
              raise Verbs::Refused.new("Line #{record.step.line} could not be undone, so nothing was: #{ex.message}")
            end
          end
        end
        @records.each do |record|
          next unless record.outcome.written?
          record.outcome = Outcome::Pending
          record.done = nil
        end
        @status = Status::Stopped
      end

      private def verb_of(step : Step) : Verbs::VerbForward?
        step.phrase.spec.try { |spec| Verbs.find(spec.name) }
      end

      private def execute(record : Record) : Nil
        step = record.step
        verb = verb_of(step) || return fail(record, "no verb runs this step")
        args = arguments(step) || return
        preview = verb.preview(@notes, Verbs::Args.new(args))
        record.changes = preview.changes
        record.unpredicted = preview.unpredicted
        if preview.changes.empty?
          record.outcome = Outcome::AlreadyDone
          bind(record, step, args, nil)
          return
        end
        done = verb.run(@notes, Verbs::Args.new(args))
        record.done = done
        record.outcome = Outcome::Written
        bind(record, step, args, done.note)
      rescue ex : Verbs::Refused | PathMissing
        fail(record, ex.message || "refused")
      end

      private def fail(record : Record, reason : String) : Nil
        record.outcome = Outcome::Failed
        record.reason = reason
        record.bindings = @bindings.dup
      end

      private def bind(record : Record, step : Step, args : JSON::Any, note : Int64?) : Nil
        if (name = step.bind) && step.phrase.result
          value = result_value(step, args, note)
          @bindings[name] = value if value
        end
        record.bindings = @bindings.dup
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

      # A note path, as a quoted note slot writes one, that no note has.
      class PathMissing < Exception
      end

      # The verb's arguments for `step` with this run's bindings, or nil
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
