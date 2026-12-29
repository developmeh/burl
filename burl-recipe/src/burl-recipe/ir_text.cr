module BurlRecipe
  # The same two forms as `IrWrite`, for a person to read.
  module IrText
    def self.parsed(io : IO, mod : NoteModule) : Nil
      mod.blocks.each do |block|
        io << block.kind.to_s.downcase
        io << ' ' << block.head.inspect unless block.head.empty?
        io << '\n'
        written = block.lines
        written.each { |line| line(io, line) }
      end
      mod.problems.each do |problem|
        io << "line " << problem.line << ':' << problem.start << ' ' << problem.message << '\n'
      end
    end

    private def self.line(io : IO, line : Line) : Nil
      case line
      in Step
        io << "  " << line.line << "  "
        said(io, line.tokens)
        io << "  -> " << line.names.map(&.text).join(" and ") unless line.names.empty?
        io << '\n'
      in Meta
        io << "  " << line.line << "  " << line.key << ": " << line.value << '\n'
      in Sample
        io << "  " << line.line << "  Sample " << line.target.try(&.text) << '\n'
      in RunLine
        io << "  " << line.line << "  Run"
        line.call.try do |call|
          io << ' '
          said(io, call.tokens)
        end
        io << '\n'
      in Expect
        io << "  " << line.line << "  Expect "
        said(io, line.tokens)
        io << '\n'
      end
    end

    # A step's words, with each link, quote and JSON value between < and >.
    private def self.said(io : IO, tokens : Array(Token)) : Nil
      tokens.each_with_index do |token, i|
        io << ' ' if i > 0
        case token.kind
        in TokenKind::Word                                     then io << token.text
        in TokenKind::Link, TokenKind::Quoted, TokenKind::Json then io << '<' << IrWrite.written(token) << '>'
        in TokenKind::Block                                    then io << "<text>"
        end
      end
    end

    def self.resolved(io : IO, nodes : Array(Run::Plan::Node), conditions : Array(Run::Checked),
                      refs : IrWrite::Refs) : Nil
      conditions.each do |checked|
        io << checked.condition.line << "  condition " << (checked.stops? ? "stops the run" : "lets it run") << '\n'
      end
      nodes.each { |node| node(io, node, refs, "") }
    end

    private def self.node(io : IO, node : Run::Plan::Node, refs : IrWrite::Refs, pad : String) : Nil
      case node
      in Run::Plan::Write
        head(io, node.step, pad)
        io << "    "
        if why = node.skipped
          io << why
        elsif node.changes.empty?
          io << "nothing to do"
        else
          io << node.changes.map { |change| changed(change, refs) }.join("; ")
        end
        node.binds.try { |name| io << " -> " << name }
        io << '\n'
      in Run::Plan::Read
        head(io, node.step, pad)
        io << "    reads " << amount(node.value)
        bound(io, node.step)
        io << '\n'
      in Run::Plan::Call
        head(io, node.step, pad)
        node.step.verb_note.try { |note| io << "    note " << refs.title.call(note).to_s.inspect }
        io << '\n'
        node.plan.each { |inner| node(io, inner, refs, pad + "     ") }
      in Run::Plan::Unrolled
        step = node.call.step
        head(io, step, pad)
        count = node.passes.size
        io << "    " << count << ' ' << (node.passes.first?.try(&.word) || node.call.word) << (count == 1 ? "" : "s")
        step.verb_note.try { |note| io << ", note " << refs.title.call(note).to_s.inspect }
        io << '\n'
        node.passes.each do |pass|
          io << pad << "     " << pass.label << '\n'
          writes(io, IrWrite.own(pass), refs, pad + "       ")
        end
        writes(io, node.done.plan, refs, pad + "     ") if node.done.empty
      in Run::Plan::Deferred
        head(io, node.step, pad)
        io << "    known once line " << node.waits_on << " has run"
        io << " (needs " << node.name << ')' if node.waits_on == 0
        bound(io, node.step)
        io << '\n'
      in Run::Plan::Refused
        head(io, node.step, pad)
        io << "    " << node.reason << '\n'
      end
    end

    # What a list's item writes, one note a line, calls gone into.
    private def self.writes(io : IO, nodes : Array(Run::Plan::Node), refs : IrWrite::Refs, pad : String) : Nil
      nodes.each do |node|
        case node
        in Run::Plan::Write    then node.changes.each { |change| io << pad << changed(change, refs) << '\n' }
        in Run::Plan::Call     then writes(io, node.plan, refs, pad)
        in Run::Plan::Unrolled then writes(io, node.call.plan, refs, pad)
        in Run::Plan::Read
        in Run::Plan::Deferred then io << pad << "known once line " << node.waits_on << " has run\n"
        in Run::Plan::Refused  then io << pad << node.reason << '\n'
        end
      end
    end

    # A call is written as the step reads; burl's own step as its name, then
    # what stands from its first value to its last.
    private def self.head(io : IO, step : Run::Step, pad : String) : Nil
      io << pad << step.line << "  "
      if step.verb_note
        given = step.slots.to_h { |slot, token| {slot.name, IrWrite.written(token)} }
        io << step.signature.elements.map { |element| element.is_a?(String) ? element : given[element.name]? || element.name }.join(' ')
      else
        io << step.signature.name
        IrWrite.said(step).each do |token|
          io << ' ' << (token.kind.block? ? "<text>" : IrWrite.written(token))
        end
      end
    end

    private def self.bound(io : IO, step : Run::Step) : Nil
      names = step.bind.try { |name| [name] } || step.split
      io << " -> " << names.join(" and ") unless names.empty?
    end

    private def self.changed(change : Change, refs : IrWrite::Refs) : String
      added, removed = change.differing
      parts = removed.map { |line| "- #{line}" } + added.map { |line| "+ #{line}" }
      "#{refs.title.call(change.note_id)}: #{parts.join(' ')}"
    end

    private def self.amount(value : Run::Value) : String
      case value
      in String                                                           then value.inspect
      in Int64, Run::Attached, Task, Row, HeadingItem, LineItem, CodeItem then "one"
      in Attachments, Notes, Tasks, Rows, Headings, Lines, Codes
        count = value.items.size
        "#{count} #{value.item_word}#{count == 1 ? "" : "s"}"
      end
    end
  end
end
