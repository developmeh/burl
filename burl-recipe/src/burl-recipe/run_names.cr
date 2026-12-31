module BurlRecipe
  class Run
    # What a preview knows of one name before a run (plan 430, slice
    # NAMES): the line that binds it, 0 for a date word, and one of three
    # things: its value, the line that has to run before it has one
    # (`waits_on`), or why the step that binds it would fail (`reason`).
    # `fields` are the value's own when it is one item.
    record Known, name : String, line : Int32, value : Value? = nil,
      waits_on : Int32? = nil, reason : String? = nil, fields = [] of {String, String} do
      # `value`'s fields as a card shows them, in the order `Fields::OF`
      # lists them, or a row's columns. A field that is a note gives its
      # title. One that cannot be read, as the parent of a note at the top
      # level, is empty.
      def self.fields_of(value : Value, host : Host? = nil) : Array({String, String})
        return value.cells.to_a if value.is_a?(Row)
        kind = kind_of(value) || return [] of {String, String}
        Fields::OF[kind].map do |field, of|
          read = begin
            Fields.read(value, field, host)
          rescue Refused
            nil
          end
          read = host.try(&.title(read)) if of.note? && read.is_a?(Int64)
          {field, read.to_s}
        end
      end

      private def self.kind_of(value : Value) : Kind?
        case value
        when Int64       then Kind::Note
        when Task        then Kind::Task
        when Attached    then Kind::Attachment
        when HeadingItem then Kind::Heading
        when LineItem    then Kind::Line
        when CodeItem    then Kind::Code
        end
      end
    end

    # Raised by `before_step` to leave a compile that is no longer wanted.
    # No step rescues it, so it reaches whoever asked for the compile.
    class GaveWay < Exception
    end

    # Asked before each step a compile reads, a list call's steps for each
    # item among them. A background pass waits here for work a person
    # asked for, or raises `GaveWay`.
    property before_step : Proc(Nil)? = nil

    # Whether this compile skips every call to a verb, and the line of the
    # last call it skipped.
    @skips_calls = false
    @skipped_call : Int32? = nil

    # The verbs a `#background_first_calls` compile has gone into, each by
    # its note and the line of the clause it was called by; nil otherwise.
    @entered : Set({Int64, Int32})? = nil

    # The line of each Find that `#known_names` read an empty list for, and
    # whether the step gives several names. One that waits on a line is not
    # here, since what it finds is not known yet.
    getter nothing_found = [] of {Int32, Bool}

    # Every name the recipe's own steps bind, in order, after the date
    # words, read from a fresh plan. It writes nothing.
    #
    # It goes into no verb (burl-coordinator, 2026-12-22). A verb's names
    # are its own, so none is lost, and a list calls its verb for each of
    # its items: with thousands of them that takes too long for a pass that
    # runs while a person types. What a verb writes is then not known, so a
    # read of a note after a call waits on the call.
    def known_names : Array(Known)
      known = date_words.map { |word, value| Known.new(word, 0, value) }
      @skips_calls, @skipped_call = true, nil
      @nothing_found.clear
      begin
        compile.each { |node| known.concat(names_of(node)) }
      ensure
        @skips_calls = false
        @skipped_call = nil
      end
      known.map do |name|
        value = name.value
        value ? name.copy_with(fields: Known.fields_of(value, @host)) : name
      end
    end

    # Asked before the split, which an empty list fails.
    private def note_nothing(step : Step, value : Value) : Nil
      return unless @skips_calls && step.signature.name == Find::FIND
      @nothing_found << {step.line, step.split.size > 1} if value.as?(SetValue).try(&.count.zero?)
    end

    private def skip_call(step : Step) : Plan::Node
      @skipped_call = step.line
      Plan::Deferred.new(step, step.line)
    end

    # The line of the call `step` waits on, when one was skipped. A step
    # that only splits, cuts or counts a value, or makes a row of values,
    # reads no note, so it waits on none.
    private def skipped_line(step : Step) : Int32?
      line = @skipped_call || return nil
      sig = step.signature
      no_note = Made.step?(sig.name) || TaskSets::DECOMPOSE.values.includes?(sig.name) || TaskSets::DESTRUCTURES.includes?(sig.name) || Find::CUTS.has_key?(sig.name)
      line unless sig.origin.built_in? && no_note
    end

    private def names_of(node : Plan::Node) : Array(Known)
      case node
      in Plan::Read
        read_names(node)
      in Plan::Write
        value = node.bound
        bound_names(node.step) { |name, line| Known.new(name, line, value, value ? nil : line) }
      in Plan::Call
        bound_names(node.step) { |name, line| Known.new(name, line, waits_on: line) }
      in Plan::Unrolled
        bound_names(node.call.step) { |name, line| Known.new(name, line, waits_on: line) }
      in Plan::Deferred
        # A read is known once the line it waits on has run; any other
        # step, once it has itself (`#bind_compiled`).
        bound_names(node.step) { |name, line| Known.new(name, line, waits_on: reader?(node.step) ? node.waits_on : line) }
      in Plan::Refused
        bound_names(node.step) { |name, line| Known.new(name, line, reason: node.reason) }
      end
    end

    private def read_names(node : Plan::Read) : Array(Known)
      step = node.step
      return split(step, node.value).map { |part| Known.new(part.name, step.line, part.value) } unless step.split.empty?
      bound_names(step) { |name, line| Known.new(name, line, node.value) }
    end

    private def bound_names(step : Step, & : String, Int32 -> Known) : Array(Known)
      names = step.bind.try { |name| [name] } || step.split
      names.map { |name| yield name, step.line }
    end
  end
end
