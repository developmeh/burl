module BurlRecipe
  # Where the names of a recipe stand (plan 430, slice NAMES): what the
  # name ink, the lit uses and the value card read.
  module Names
    # One place `name` stands on note line `line`, from column `start` to
    # `stop`, its braces included when it is in a quote. `field` is set when
    # it is a field, `task.due`, and `kind` is always the name's own kind.
    # `bound` is the line that sets the name, 0 for a date word, and `binds`
    # whether this is that place. `block` is the line of the block it is in,
    # since a verb does not see its caller's names. `slot` is true for a
    # verb's own slot, and `column` for a column of the rows a step is given,
    # which its quotes name and no step binds. `verb` is true in a verb's block,
    # in the recipe's note or a verb note: its names have no value until a
    # step calls it.
    record Place, name : String, line : Int32, start : Int32, stop : Int32, kind : Kind,
      bound : Int32, block : Int32, binds : Bool = false, slot : Bool = false, field : String? = nil,
      column : Bool = false, verb : Bool = false

    # Every place in a recipe note's text, or in a fence's, in order.
    # Arguments as `Calls.step_reads`. The steps of an `Example:` and a
    # `Background:` have none: they are read only as the example runs.
    def self.places(text : String, vocabulary : Vocabulary, note_id : Int64? = nil,
                    fence = false, first = 1) : Array(Place)
      linter = Linter.new(text, vocabulary, Graph.new(vocabulary), note_id, fence, first)
      linter.run
      linter.name_places
    end

    # The place at column `col` of line `line`. A caret may also stand just
    # after a name's last letter.
    def self.at(places : Array(Place), line : Int32, col : Int32, caret = false) : Place?
      on = places.select { |place| place.line == line && place.start <= col }
      on.find { |place| col < place.stop } || (caret ? on.find(&.stop.== col) : nil)
    end

    # Every place of the name at `place`, itself included.
    def self.uses(places : Array(Place), place : Place) : Array(Place)
      places.select { |other| {other.name, other.block, other.bound} == {place.name, place.block, place.bound} }
    end
  end

  class Linter
    # What each block binds, by the line of the block.
    @bound = {} of Int32 => Hash(String, Binding)

    # Every place a name stands, after a run.
    def name_places : Array(Names::Place)
      @parsed.blocks.reject { |block| block.kind.example? || block.kind.background? }
        .flat_map { |block| NameScan.new(self, block, @bound[block.line]? || {} of String => Binding).places }
        .sort_by! { |place| {place.line, place.start} }
    end
  end

  # Reads one block's places from its own text, since a table's cells and a
  # text block reach the linter without their columns.
  private class NameScan
    getter places = [] of Names::Place

    # The line of the step being read, which its table and text go with.
    @at = 0

    def initialize(@linter : Linter, @block : Block, @scope : Hash(String, Linter::Binding))
      # Its lines as a local: ameba reads `.lines.each` as String#lines.
      written = @block.lines
      head if @block.kind.verb?
      written.each do |line|
        case line
        when Meta then meta(line)
        when Step then step(line)
        end
      end
    end

    # A verb's slots, in its pattern: the word before the colon.
    private def head : Nil
      Braces.each_match(@block.head, /\{\s*([A-Za-z_][A-Za-z0-9_]*)/) do |_, to, m|
        stop = @block.head_at + to
        add(m[1], @block.line, stop - m[1].size, stop, binds: true)
      end
    end

    # A slot's own line under the pattern, `late: the tasks`.
    private def meta(meta : Meta) : Nil
      return unless @scope[meta.key]?.try(&.slot)
      add(meta.key, meta.line, meta.at, meta.at + meta.key.size)
    end

    private def step(step : Step) : Nil
      @at = step.line
      read = @linter.reads.find(&.line.== step.line)
      fields, fields_at = row_fields(step)
      step.tokens.each_with_index do |token, k|
        case token.kind
        when .word?
          # On a line no verb reads yet, any word but its first may be a
          # name: it keeps its ink while the line is typed.
          named = read ? read.slots.any? { |slot, value| value.start == token.start && !slot.part.try(&.role.field?) } : k > 0
          word(token, step.line) if named
        when .quoted?
          literal = read.try(&.slots.any? { |slot, value| value.start == token.start && slot.literal })
          braces(Braces.of(token.text), step.line, token.start + 1, fields, fields_at) unless literal
        when .json?
          braces(Braces.of(token.text), step.line, token.start)
        end
      end
      attached(step, read)
      step.names.each do |name|
        next unless @scope[name.text]?.try(&.line) == step.line
        add(name.text, step.line, name.start, name.stop, binds: true)
      end
    end

    # The fields a quote in `step` may name, and the line that writes them.
    private def row_fields(step : Step) : {Array(String), Int32}
      if table = step.attached.as?(DataTable)
        return {table.fields, table.line}
      end
      rows = step.tokens.find(&.kind.json?)
      rows && rows.closed ? {Sets.fields(rows.text), step.line} : {[] of String, step.line}
    end

    # A name standing as a value, or a field of one. Of a field the value
    # has not got, the name alone.
    private def word(token : Token, line : Int32) : Nil
      return add(token.text, line, token.start, token.stop) if in_scope(token.text)
      ref = Fields.ref(token.text) || return
      binding = in_scope(ref.name) || return
      field = ref.field if Fields.kind(binding.kind, ref.field)
      add(ref.name, line, token.start, field ? token.stop : token.start + ref.name.size, field: field)
    end

    private def braces(found : Array(Brace), line : Int32, offset : Int32, fields = [] of String, fields_at = 0) : Nil
      found.each do |brace|
        start, stop = offset + brace.start, offset + brace.stop
        if Linter::DATE_WORDS.includes?(brace.word)
          @places << Names::Place.new(brace.word, line, start, stop, Kind::Date, 0, @block.line, verb: @block.kind.verb?)
        elsif fields.includes?(brace.word)
          @places << Names::Place.new(brace.word, line, start, stop, Kind::Text, fields_at, @block.line, column: true)
        elsif in_scope(brace.word)
          add(brace.word, line, start, stop)
        elsif (ref = Fields.ref(brace.word)) && in_scope(ref.name).try { |b| Fields.kind(b.kind, ref.field) }
          add(ref.name, line, start, stop, field: ref.field)
        end
      end
    end

    # The table or text under a step, read from the note's own lines. A
    # code fence and a text written as typed have no names in them.
    private def attached(step : Step, read : StepRead?) : Nil
      case under = step.attached
      when DataTable
        (1..under.rows.size).each do |k|
          line = under.line + k
          braces(Braces.of(@linter.raw(line)), line, 0)
        end
      when DocString
        return if under.fence || read.try(&.slots.any? { |slot, value| value.block && slot.literal })
        fields, fields_at = row_fields(step)
        texts = under.text.split('\n')
        Braces.of_block(under.text).each do |brace|
          line = under.line + 1 + brace.line
          margin = @linter.raw(line).size - texts[brace.line].size
          braces([brace], line, margin, fields, fields_at)
        end
      end
    end

    # What `name` holds in the step being read: bound above it, or by the
    # block's head.
    private def in_scope(name : String) : Linter::Binding?
      @scope[name]?.try { |binding| binding if binding.line < @at }
    end

    private def add(name : String, line : Int32, start : Int32, stop : Int32, binds = false, field : String? = nil) : Nil
      binding = @scope[name]? || return
      @places << Names::Place.new(name, line, start, stop, binding.kind, binding.line, @block.line, binds, binding.slot, field, verb: @block.kind.verb?)
    end
  end
end
