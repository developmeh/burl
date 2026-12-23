require "compiler/crystal/syntax"
require "./trap_reader"

# The control for the AST tables (plan 2459, slice 3): a second walk of
# each file, which shares nothing with the extractor's but the parser,
# and a comparison of what it sees with the TRAP the extractor wrote.
#
# The extractor's walk is generated from each class's instance variables.
# This one is the compiler's own `Crystal::Visitor`, whose `accept_children`
# methods are written by hand in the compiler, one per class. The parser
# here keeps its defaults; the extractor's also keeps doc comments.
module AstControl
  # One node as the database should hold it: its class without the
  # namespace, its location row, and the row's origin (0 start and end
  # from the parser, 1 start only, 2 taken from the nearest ancestor).
  alias Span = {Int32, Int32, Int32, Int32}
  record Seen, klass : String, span : Span, origin : Int32

  class Walker < Crystal::Visitor
    getter nodes = [] of Seen
    getter deepest = 0
    @open = [] of Span

    def visit(node : Crystal::ASTNode) : Bool
      span, origin = located(node)
      @nodes << Seen.new(node.class.name.lchop("Crystal::"), span, origin)
      @open << span
      @deepest = @open.size if @open.size > @deepest
      # The compiler's Visitor does not descend into these seven fields,
      # and each holds nodes like any other: the name of six kinds of
      # definition, a Path, and the annotations written on a parameter.
      # Without a line here the extractor writes more nodes than this
      # walk sees: 1,140 more Path nodes over backend/src (2026-12-12).
      case node
      when Crystal::ClassDef      then node.name.accept(self)
      when Crystal::ModuleDef     then node.name.accept(self)
      when Crystal::EnumDef       then node.name.accept(self)
      when Crystal::LibDef        then node.name.accept(self)
      when Crystal::AnnotationDef then node.name.accept(self)
      when Crystal::Alias         then node.name.accept(self)
      when Crystal::Arg           then node.parsed_annotations.try &.each &.accept(self)
      end
      true
    end

    def end_visit(node : Crystal::ASTNode)
      @open.pop
    end

    private def located(node : Crystal::ASTNode) : {Span, Int32}
      start = node.location
      unless start
        return {@open.last? || {0, 0, 0, 0}, 2}
      end
      if fin = node.end_location
        { {start.line_number, start.column_number, fin.line_number, fin.column_number}, 0 }
      else
        { {start.line_number, start.column_number, start.line_number, start.column_number}, 1 }
      end
    end
  end

  # What one file's TRAP says about its AST.
  class Written
    getter nodes = [] of Seen
    getter problems = [] of String
    getter diagnostics = 0
    # Nodes of code the extractor read from the branches of `{% if %}`
    # blocks (origin 5, 6 or 7). This walk has no such nodes: it sees a
    # branch as text, as the parser gives it. They are checked like any
    # node (one _def row, a location, a parent, a path to the root) and
    # counted here, not compared.
    getter in_branches = 0

    # `tables` maps a `_def` table to its class, as the extractor names it.
    def initialize(trap : String, tables : Hash(String, String))
      defined = {} of String => String
      spans = {} of String => Span
      located = {} of String => {String, Int32}
      parents = {} of String => String
      slots = Set({String, Int64}).new
      TrapReader.each(trap) do |table, args|
        if klass = tables[table]?
          id = ref(args[0])
          @problems << "#{id} has two _def rows" if defined.has_key?(id)
          defined[id] = klass
        elsif table == "locations_default"
          spans[ref(args[0])] = {number(args[2]), number(args[3]), number(args[4]), number(args[5])}
        elsif table == "crystal_ast_node_location"
          id = ref(args[0])
          @problems << "#{id} has two location rows" if located.has_key?(id)
          located[id] = {ref(args[1]), number(args[2])}
        elsif table == "crystal_ast_node_parent"
          id = ref(args[0])
          @problems << "#{id} has two parents" if parents.has_key?(id)
          parents[id] = ref(args[1])
          slot = {ref(args[1]), args[2].as(Int64)}
          @problems << "two children of #{slot[0]} have index #{slot[1]}" unless slots.add?(slot)
        elsif table == "diagnostics"
          @diagnostics += 1
        end
      end
      defined.each do |id, klass|
        if row = located[id]?
          if span = spans[row[0]]?
            case row[1]
            when 5, 6, 7
              @in_branches += 1
            when 8, 9
              # A read of a local that the parser gave as a call, and that
              # this walk still sees as that call.
              @problems << "#{id} (#{klass}) has origin #{row[1]}, which only a Var takes" unless klass == "Var"
              @nodes << Seen.new("Call", span, row[1] - 8)
            else
              @nodes << Seen.new(klass, span, row[1])
            end
          else
            @problems << "the location row of #{id} (#{klass}) names #{row[0]}, which no locations_default row defines"
          end
        else
          @problems << "#{id} (#{klass}) has no location row"
        end
      end
      (located.keys - defined.keys).each { |id| @problems << "#{id} has a location row and no _def row" }
      tree(defined, parents)
    end

    # Every node but one reaches that one by following parents.
    private def tree(defined : Hash(String, String), parents : Hash(String, String)) : Nil
      roots = defined.keys.reject { |id| parents.has_key?(id) }
      if defined.size > 0 && roots.size != 1
        @problems << "#{roots.size} nodes have no parent, and a file has one root"
      end
      parents.each do |id, parent|
        @problems << "#{id} has a parent row and no _def row" unless defined.has_key?(id)
        @problems << "the parent of #{id} is #{parent}, which has no _def row" unless defined.has_key?(parent)
      end
      reached = Set(String).new(roots)
      defined.each_key do |id|
        path = [] of String
        at = id
        until reached.includes?(at)
          path << at
          up = parents[at]?
          if up.nil? || path.includes?(up)
            @problems << "#{id} does not reach the root by following parents"
            break
          end
          at = up
        end
        reached.concat(path) if reached.includes?(at)
      end
    end

    private def ref(value : TrapReader::Value) : String
      value.as(TrapReader::Ref).name
    end

    private def number(value : TrapReader::Value) : Int32
      value.as(Int64).to_i
    end
  end

  # Per class, how many nodes over every file compared so far.
  class Tally
    getter counts = Hash(String, Int32).new(0)
    getter origins = Hash(Int32, Int32).new(0)
    getter files = 0
    getter unparsed = 0
    property deepest = 0
    property in_branches = 0

    def add(nodes : Array(Seen)) : Nil
      @files += 1
      nodes.each do |node|
        @counts[node.klass] += 1
        @origins[node.origin] += 1
      end
    end

    def unparsed! : Nil
      @files += 1
      @unparsed += 1
    end
  end

  # Compares one file's TRAP with the control walk of its source and
  # returns every difference, each naming `path`. An empty array means
  # the same classes, the same number of nodes of each, and the same
  # location row and origin for each node.
  def self.compare(path : String, source : String, trap : String,
                   tables : Hash(String, String), tally : Tally) : Array(String)
    problems = [] of String
    problems << "#{path}: the TRAP is not valid UTF-8" unless trap.valid_encoding?
    written = Written.new(trap, tables)
    written.problems.each { |p| problems << "#{path}: #{p}" }
    begin
      parser = Crystal::Parser.new(source)
      parser.filename = path
      root = parser.parse
    rescue Crystal::SyntaxException
      # A file that does not parse has one diagnostic and no AST.
      problems << "#{path}: does not parse, and its TRAP holds #{written.nodes.size} AST nodes" unless written.nodes.empty?
      problems << "#{path}: does not parse, and its TRAP holds #{written.diagnostics} diagnostics" unless written.diagnostics == 1
      tally.unparsed!
      return problems
    end
    walker = Walker.new
    root.accept(walker)
    tally.add(walker.nodes)
    tally.in_branches += written.in_branches
    tally.deepest = walker.deepest if walker.deepest > tally.deepest

    want = walker.nodes.group_by(&.klass)
    got = written.nodes.group_by(&.klass)
    (want.keys | got.keys).sort.each do |klass|
      a = want[klass]? || [] of Seen
      b = got[klass]? || [] of Seen
      if a.size != b.size
        problems << "#{path}: #{klass}: the control walker saw #{a.size} nodes, and the extractor wrote #{b.size}"
        next
      end
      key = ->(n : Seen) { {n.span, n.origin} }
      a = a.sort_by(&key)
      b = b.sort_by(&key)
      if i = (0...a.size).find { |n| a[n] != b[n] }
        problems << "#{path}: #{klass}: the control walker has a node at #{a[i].span.join(":")} origin #{a[i].origin}, " \
                    "and the extractor wrote #{b[i].span.join(":")} origin #{b[i].origin}"
      end
    end
    problems
  end
end
