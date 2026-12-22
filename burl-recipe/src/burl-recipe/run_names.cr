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

    # Every name the recipe's own steps bind, in order, after the date
    # words, read from a fresh plan. It writes nothing. A verb's names are
    # its own, so a call's steps give none here.
    def known_names : Array(Known)
      known = date_words.map { |word, value| Known.new(word, 0, value) }
      compile.each { |node| known.concat(names_of(node)) }
      known.map do |name|
        value = name.value
        value ? name.copy_with(fields: Known.fields_of(value, @host)) : name
      end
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
