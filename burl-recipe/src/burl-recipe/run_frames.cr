module BurlRecipe
  class Run
    # One scope a run is stepping through: the recipe's own steps, or the
    # steps of a verb note one of them called (`call`), with the bindings
    # in force there. A verb note's frame starts from the date words and
    # its slots' values, and sees nothing of its caller's names: a verb
    # reads only what it was given, wherever it is called from.
    class Frame
      getter records : Array(Record)
      getter bindings : Hash(String, Value)
      getter call : Record?
      getter kinds : Hash(String, Kind)
      # What the call typed and what a value filled in, for each slot of
      # text (`Run#frame_patterns`).
      getter patterns : Hash(String, Filled)

      def initialize(@records, @bindings, @call, @kinds = {} of String => Kind, @patterns = {} of String => Filled)
      end

      def next_record : Record?
        @records.find(&.outcome.pending?)
      end
    end

    # The frames being stepped through, the recipe's first. More than one
    # only after `#step_into!`.
    getter frames : Array(Frame)

    # The list call, or burl's own step, step into is showing, read-only,
    # before it runs (frame rl8-10): nothing of it is written until the
    # next step, continue or step into. Nil at any other time.
    getter looking : Record? = nil

    # The index of the recipe's next step to run, or nil when none is
    # left.
    def next_index : Int32?
      @records.index(&.outcome.pending?)
    end

    def finished? : Bool
      @status.done? || @status.failed? || @status.stopped? || @status.skipped?
    end

    # Runs the next step for real, and pauses after it. A call to a verb
    # note runs whole, as one step (REVIEW 1528 item 3's "step"). False
    # when there was nothing to run.
    def step! : Bool
      return false if finished?
      return false unless gate!
      @looking = nil
      record = @frames.last.next_record || (settle!; return false)
      execute(record)
      settle!
      true
    end

    # Like `#step!`, but a call to a verb note is entered rather than run:
    # the run pauses before the verb note's first step, in its frame
    # (item 3's "step into"). On a step that calls no verb note, it is
    # `#step!`.
    def step_into! : Bool
      return false if finished?
      return false unless gate!
      record = @frames.last.next_record || return step!
      # A list call is one write, so nothing pauses per item (REVIEW 2468
      # items 4 and 10). Step into pauses at it instead, writing nothing,
      # while the panel shows its list clause and each item read-only;
      # the step, continue or step into after that runs it whole (frame
      # rl8-10, RL8 unit 3b2).
      # burl's own step that is no list (`Move open tasks of`, RL8 unit
      # 4b2) is looked at the same way: its text ships with burl, so it is
      # shown, not entered.
      if list_call?(record) || Stdlib.own_step?(record.step.verb_note)
        return step! if @looking.same?(record)
        plan_looked_at(record)
        @looking = record
        settle!
        return true
      end
      return step! unless record.call?
      enter(record)
      settle!
      true
    end

    # The panel shows a list call's items from its plan, which a run that
    # was going straight through has not made. One that cannot be made says
    # why when the step runs.
    private def plan_looked_at(record : Record) : Nil
      compile_entered(record)
    rescue Refused | PathMissing
    end

    # Runs the rest of the verb note being stepped through and pauses
    # after its call (item 3's "step out"). In the recipe's own frame, it
    # is `#step!`.
    def step_out! : Bool
      return step! if @frames.size == 1
      return false if finished?
      run_frame
      settle!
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
      @looking = nil
      @status = Status::Stopped unless finished?
    end

    # A step raised part way, as a write another process's lock refuses
    # does: the run pauses before the step it stopped at, inside a verb
    # note's frame when it was in one, and `#step!` or `#run!` goes on.
    def interrupted! : Nil
      @status = Status::Paused unless finished?
    end

    # Whether any step wrote, a verb note's included, which is when
    # `#undo!` has work.
    def wrote? : Bool
      !written_leaves.empty?
    end

    # Takes back every written step, last first, through each verb's
    # undo, all or nothing: before undoing any, each note the run wrote
    # is checked against the hash the LAST step to change it recorded
    # (burl-tables' rule: checking every step's own hash up front fails
    # when two steps wrote one note). A later step changes it without
    # writing it when it writes a note under it, or makes a note it links:
    # `Done#touched` says so, and counts here only for a note the run
    # wrote, since any other is not the run's to check. An edit somebody
    # made before such a step is in the hash it recorded, so it passes
    # here, and the check of the step that wrote the note finds it, with
    # everything rolled back. A note changed since refuses the
    # whole undo, naming it, and nothing is written. Each step's own
    # check then holds as its turn comes, since every undo restores its
    # notes byte for byte, archive's included (only the collapsed history
    # archiving dropped stays gone, which no note's hash covers). A verb
    # note's steps are steps like any other here.
    def undo! : Nil
      Run.take_back(@host, taken)
      @records.each(&.reset_written!)
      top = @frames.first
      @frames = [top]
      @bindings = top.bindings
      @kinds = top.kinds
      @patterns = top.patterns
      @status = Status::Stopped
    end

    # One written step as taking it back needs it, which a run's records
    # give and which can be kept apart from them. `line` is the recipe's
    # own line that ran it, with the verb it calls: "Line 3 (Clear all)". A
    # verb note's steps have line numbers of their own, in a note that is
    # not the one open.
    record Taken, line : String, verb : String?, dones : Array(Done)

    # The written steps, in the order they ran.
    def taken : Array(Taken)
      @records.flat_map do |record|
        line = "Line #{record.step.line} (#{record.step.signature.label})"
        record.leaves.select(&.outcome.written?).map { |leaf| Taken.new(line, verb_of(leaf.step), leaf.dones) }
      end
    end

    # `#undo!`'s work, on steps that may have outlived their run.
    def self.take_back(host : Host, taken : Array(Taken)) : Nil
      latest = {} of String => JSON::Any
      taken.each do |step|
        step.dones.each do |done|
          done.undo["wrote"]?.try(&.as_h?).try(&.each { |id, hash| latest[id] = hash })
          done.touched.each { |id, hash| latest[id.to_s] = JSON::Any.new(hash) if latest.has_key?(id.to_s) }
        end
      end
      host.check!(JSON::Any.new({"wrote" => JSON::Any.new(latest)}))
      # One window around every step's undo: a verb's undo can still
      # refuse for a reason the hashes do not cover (archive's parent gone
      # since, say), and then every step already undone in this loop rolls
      # back with it, so "nothing was undone" stays true (burl-support F3).
      # Each verb's own window joins this one (`Host#atomically`: the
      # backend's nests).
      host.atomically do
        taken.reverse_each do |step|
          verb = step.verb || next
          # A set step's items too go last first (ADR-0064, ruling 8).
          step.dones.reverse_each do |done|
            begin
              host.undo(verb, done.undo)
            rescue ex : Refused
              raise Refused.new("#{step.line} could not be undone, so nothing was: #{ex.message}")
            end
          end
        end
      end
    end

    private def written_leaves : Array(Record)
      @records.flat_map(&.leaves).select(&.outcome.written?)
    end

    # Closes every frame whose steps have all run, or one of which
    # failed, completing its call; then says where the run stands.
    private def settle! : Nil
      while @frames.size > 1
        frame = @frames.last
        break unless frame.records.any?(&.outcome.failed?) || frame.next_record.nil?
        leave
      end
      @status = if @records.any?(&.outcome.failed?)
                  Status::Failed
                elsif @frames.size > 1 || next_index
                  Status::Paused
                else
                  Status::Done
                end
    end

    private def execute(record : Record) : Nil
      if list_call?(record)
        execute_list(record)
      elsif record.call?
        run_call(record)
      else
        execute_leaf(record)
      end
    end

    # Runs a call whole: a frame inside the one it is made from.
    private def run_call(record : Record) : Nil
      enter(record) && (run_frame; leave)
    end

    # Whether `record` is a call that starts going through a list, and not
    # the call on the rest inside one.
    private def list_call?(record : Record) : Bool
      step = record.step
      !step.list.nil? && !step.rest
    end

    # Raised inside a list call's write window when an item failed, so
    # the window takes back everything the call wrote.
    class ListFailed < Exception
    end

    # A call going through a list writes all of its items or none (Paul,
    # REVIEW 2468 item 4: "A list call writes all or none, everywhere"): it
    # runs whole in one write window, and when any item fails, what the
    # items before it wrote is taken back and their steps read not kept.
    # Its record keeps the item's failure, as any call does.
    # One that runs out of memory is stopped by the outermost list call.
    private def execute_list(record : Record) : Nil
      depth = @frames.size
      @items_done = 0 if @listing == 0
      @listing += 1
      begin
        @host.listed do
          run_call(record)
          raise ListFailed.new if record.outcome.failed?
        end
      rescue ListFailed
        not_kept!(record)
      rescue ex : OutOfRoom
        raise ex if @listing > 1
        return ran_out!(record, depth)
      rescue ex : ListStopped
        raise ex if @listing > 1
        return unwind!(record, depth)
      ensure
        @listing -= 1
      end
      own_items!(record)
    end

    # Every step under `record` that wrote, now taken back.
    private def not_kept!(record : Record) : Nil
      record.each_under do |one|
        next unless one.outcome.written?
        one.outcome = Outcome::NotKept
        one.done = nil
        one.items = one.items.map(&.copy_with(done: nil))
      end
    end

    # Runs the rest of the innermost frame, stopping at a failure. A step
    # that calls the clause again on the rest of its list opens its frame
    # here and goes round, so the frames that wait for the rest are in
    # `@frames` and not on the program's stack, and a list of any length
    # runs at one depth (`#compile_clause` says why). A frame whose steps
    # are done, or one of which failed, closes, and the one above goes on.
    private def run_frame : Nil
      first = @frames.size
      failed = false
      loop do
        record = failed ? nil : @frames.last.next_record
        if record.nil?
          break if @frames.size == first
          call = @frames.last.call
          leave
          failed = call.nil? || call.outcome.failed?
        elsif record.step.rest
          check_room!
          item_done!
          failed = !enter(record)
        else
          execute(record)
          failed = record.outcome.failed?
        end
      end
    end

    # Opens `record`'s verb note as a frame, compiling its steps first when
    # the run's start could not. False, after failing the call, when a
    # value it is given cannot be read.
    private def enter(record : Record) : Bool
      scope = frame_bindings(record.step)
      kinds = frame_kinds(record.step)
      patterns = frame_patterns(record.step)
      compile_entered(record)
      @bindings = scope
      @frames << Frame.new(record.children, scope, record, kinds, patterns)
      @kinds = kinds
      @patterns = patterns
      true
    rescue ex : Refused | PathMissing
      fail(record, ex.message || "refused")
      false
    end

    # Closes the innermost frame, completing its call from its steps: it
    # failed if one of them did, naming the verb note's line, wrote if
    # any wrote, and was already done otherwise; its changes are theirs.
    private def leave : Nil
      frame = @frames.pop
      @bindings = @frames.last.bindings
      @kinds = @frames.last.kinds
      @patterns = @frames.last.patterns
      call = frame.call || return
      # A call on the rest leaves its changes to the list call, which has
      # them all: kept at each item, they would grow as the list squared.
      unless call.step.rest
        under = call.leaves
        call.changes = under.flat_map(&.changes)
        call.unpredicted = under.flat_map(&.unpredicted)
      end
      call.bindings = @bindings.dup
      call.kinds = @kinds.dup
      if failed = frame.records.find(&.outcome.failed?)
        call.outcome = Outcome::Failed
        call.reason = inside(call.step, failed.step, failed.reason || "")
      elsif frame.records.any?(&.outcome.written?)
        call.outcome = Outcome::Written
      elsif skipped = frame.records.find(&.outcome.skipped?)
        call.outcome = Outcome::Skipped
        call.reason = skipped.reason
      else
        call.outcome = Outcome::AlreadyDone
      end
    end

    # The bindings a verb note's frame starts with: the date words, and
    # each of its slots with the value the call gives it. The run's own
    # context arguments (`_run_today`; a slot cannot start with `_`) are
    # not slots, so they are not names in the frame.
    private def frame_bindings(step : Step) : Hash(String, Value)
      scope = {} of String => Value
      date_words.each { |word, value| scope[word] = value }
      arguments(step) || return scope
      # A slot takes its value as the caller holds it, so tasks reach the
      # verb note as tasks (plan 430, RL5). An attachment arrives with the
      # note it is on, so a step in the verb that names another note fails
      # as it would written in the recipe (plan 430, RL3 backlog; it
      # arrived as its bare file name, which no step could check).
      step.slots.each do |slot, token|
        # A table under the step reaches a slot for rows as rows (RL8 unit
        # 4b1: burl's own Make note ... with {rows: rows}).
        next if token.kind.json? && !slot.kind.rows?
        scope[slot.name] = slot_value(slot, token)
      end
      scope
    end

    # What each slot of text is given, told apart into what the call typed
    # and what a value filled in, for a step of the verb that reads the slot
    # as a query or a glob (SPEC 2, *A value never changes what a step
    # means*). A name given alone is a value, unless it is the calling
    # verb's own slot, handed on.
    private def frame_patterns(step : Step) : Hash(String, Filled)
      given = {} of String => Filled
      step.slots.each do |slot, token|
        next if !slot.kind.text? || token.kind.json?
        given[slot.name] = if token.kind.word?
                             @patterns[token.text]? || Filled.new([{written(slot_value(slot, token)) || "", true}])
                           else
                             filled(slot, token)
                           end
      end
      given
    end

    # The kinds a verb note's frame starts with: the date words, and each
    # slot as the verb declares it, so a `{day: date}` given "2026-11-28"
    # is a date there and not text (plan 430 backlog (v)).
    private def frame_kinds(step : Step) : Hash(String, Kind)
      kinds = date_kinds
      step.slots.each { |slot, _| kinds[slot.name] = slot.kind }
      kinds
    end

    private def execute_leaf(record : Record) : Nil
      step = record.step
      return read_leaf(record) if reader?(step)
      verb = verb_of(step) || return fail(record, "no verb runs this step")
      args = arguments(step) || return
      preview = @host.preview(verb, args)
      record.changes = preview.changes
      record.unpredicted = preview.unpredicted
      if preview.changes.empty?
        record.outcome = Outcome::AlreadyDone
        bind(record, step, args, preview.existing)
        return
      end
      done = @host.run(verb, args)
      # Under a list call, the item this write was for: what a scheduled
      # run's record lists as its items (ADR-0064 ruling 9; RL8 unit 4b1).
      done = done.copy_with(item: list_item) if done.item.nil?
      record.done = done
      record.outcome = Outcome::Written
      bind(record, step, args, done.note)
    rescue ex : NotThere
      record.step.skip ? skip(record, ex) : fail(record, ex.message || "refused")
    rescue ex : Refused | PathMissing
      fail(record, ex.message || "refused")
    end

    private def skip(record : Record, ex : NotThere) : Nil
      record.outcome = Outcome::Skipped
      record.reason = BurlMd::WikiLinks.as_read("skipped: #{ex.said}")
      record.bindings = @bindings.dup
      record.kinds = @kinds.dup
    end

    # What the names would hold before `record` if the read steps ahead of
    # it in its frame ran again now. Nothing is written and the run stays as
    # it is. A read that fails leaves its names without a value.
    def reread(record : Record) : Hash(String, Value)
      found = @bindings.dup
      kept, @bindings = @bindings, found
      @frames.last.records.take_while { |before| !before.same?(record) }.each do |before|
        next unless reader?(before.step)
        read_again(before.step)
      end
      found
    ensure
      @bindings = kept if kept
    end

    private def read_again(step : Step) : Nil
      value = read_set(step)
      parts = step.split.empty? ? [] of Part : split(step, value)
      step.bind.try { |name| @bindings[name] = value }
      parts.each { |part| @bindings[part.name] = part.value }
    rescue ex : Refused | PathMissing
      step.bind.try { |name| @bindings.delete(name) }
    end

    # A step that reads tasks: it binds what it read, or splits it into
    # the names it gives (`#split`), and writes nothing.
    # A read the run's plan made binds the value read when the run
    # started. One that waited on an earlier step reads now, which is when
    # it is compiled.
    private def read_leaf(record : Record) : Nil
      step = record.step
      node = record.node
      if node.is_a?(Plan::Read)
        value, record.passed = node.value, node.passed
      else
        @passed = nil
        value = read_set(step)
        record.passed = @passed
      end
      parts = step.split.empty? ? [] of Part : split(step, value)
      record.read = value
      record.outcome = Outcome::Read
      if name = step.bind
        @bindings[name] = value
        step.signature.result.try { |kind| @kinds[name] = kind }
      end
      parts.each do |part|
        @bindings[part.name] = part.value
        @kinds[part.name] = part.kind
      end
      record.bindings = @bindings.dup
      record.kinds = @kinds.dup
    rescue ex : Refused | PathMissing
      fail(record, ex.message || "refused")
    end

    private def fail(record : Record, reason : String) : Nil
      record.outcome = Outcome::Failed
      # The panel and the run history show a reason as it is.
      record.reason = BurlMd::WikiLinks.as_read(reason)
      record.bindings = @bindings.dup
      record.kinds = @kinds.dup
    end

    private def bind(record : Record, step : Step, args : JSON::Any, note : Int64?) : Nil
      if (name = step.bind) && (kind = step.signature.result)
        value = result_value(step, args, note)
        if value
          @bindings[name] = value
          @kinds[name] = kind
        end
      end
      record.bindings = @bindings.dup
      record.kinds = @kinds.dup
    end
  end
end

module BurlRecipe
  class Run
    # The label of the item the innermost list call being run is on, or nil
    # outside one: each pass of a list call is a call whose compiled node
    # names its first item (`Plan::Call#label`); the call itself holds the
    # first pass (`Plan::Unrolled#call`).
    private def list_item : String?
      @frames.reverse_each do |frame|
        label = case node = frame.call.try(&.node)
                when Plan::Call     then node.label
                when Plan::Unrolled then node.call.label
                end
        return label if label
      end
      nil
    end
  end
end

module BurlRecipe
  class Run
    # burl's own list steps keep the look rl4 and rl5 gave them (Paul,
    # REVIEW 2727, (a)): each item with its own changes, and the item a
    # failure stopped at. A list call runs as passes, each a call whose
    # steps are the item's and then the call on the rest; this reads them
    # back as `Record#items` and `#failed_item`, and the call's reason as
    # the item's own, as a set step said it. A person's own list verbs
    # keep the group look, so theirs are left as they ran.
    private def own_items!(record : Record) : Nil
      return unless record.step.signature.burl_own?
      items = [] of Item
      at = record
      while at
        own = at.children.reject(&.step.rest)
        break if own.empty?
        leaves = own.flat_map(&.leaves)
        if failed = leaves.find(&.outcome.failed?)
          record.failed_item = items.size + 1
          record.reason = failed.reason
          break
        end
        items << Item.new(items.size + 1, pass_label(at.node), leaves.flat_map(&.changes),
          leaves.flat_map(&.unpredicted).uniq!, leaves.compact_map(&.done).first?)
        at = at.children.find(&.step.rest)
      end
      record.items = items
    end

    private def pass_label(node : Plan::Node?) : String
      case node
      when Plan::Call     then node.label || ""
      when Plan::Unrolled then node.call.label || ""
      else                     ""
      end
    end

    # The same, as a preview says it: each pass's changes before and after
    # its call on the rest, and the pass that would fail, with its reason.
    private def own_sight(node : Plan::Unrolled, sight : Foresight) : Foresight
      return sight unless node.call.step.signature.burl_own?
      items = [] of Item
      node.passes.each do |pass|
        own = pass.plan.reject { |inner| inner.is_a?(Plan::Call) && inner.step.rest }
        own.each do |inner|
          next unless inner.is_a?(Plan::Refused)
          return sight.copy_with(items: items, failed_item: items.size + 1, reason: inner.reason)
        end
        sights = own.map { |inner| sight(inner) }
        items << Item.new(items.size + 1, pass.label || "", sights.flat_map(&.changes), sights.flat_map(&.unpredicted).uniq!)
      end
      sight.copy_with(items: items)
    end
  end
end
