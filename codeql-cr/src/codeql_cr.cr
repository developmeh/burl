# codeql-cr-extractor: reads Crystal source with the compiler's own parser
# and writes TRAP for the CodeQL CLI to load (plan 2459).
#
#   codeql-cr-extractor extract --file-list LIST \
#     --source-archive-dir DIR --output-dir TRAPDIR
#   codeql-cr-extractor dbscheme
#   codeql-cr-extractor qll
#   codeql-cr-extractor qll-all
#   codeql-cr-extractor expansions --source-root ROOT --output-dir TRAPDIR \
#     [--file-list LIST] EXPANSIONS.jsonl...
#
# LIST holds one absolute path per line, as `codeql database index-files`
# hands it to tools/index-files.sh. For each file this writes
# TRAPDIR/<absolute path>.trap and copies the source to
# DIR/<absolute path>, the layout GitHub's shared tree-sitter extractor
# uses (shared/tree-sitter-extractor/src/extractor/driver.rs and
# shared/extractor-common/src/file_paths.rs `path_for`, read 2026-12-10).
#
# A file's TRAP holds the file and its folders, its top-level defs, every
# call with its arguments and every string interpolation with its parts
# (the tables the first queries read), and then every node of its AST
# (codeql_cr/ast_walker.cr). A file that does not parse still gets its
# `files` row and a `diagnostics` row, is reported on stderr and in the
# CLI's diagnostic directory, and the run goes on. A file that parses can
# still hold code that is not read: the body of a `{% for %}` or
# `{% verbatim %}` block and of a `macro` definition is text here. The
# branches of a `{% if %}` block and the body of a `{% begin %}` block are
# read as code, every one of them, where
# each parses alone (codeql_cr/branches.cr); a block with a branch that does
# not is text too. Each such
# piece gets a `diagnostics` row of its own, a file with a block is named in
# the diagnostic directory, and the last line on stderr counts them, so a
# run with none says so.
#
# `dbscheme` prints crystal.dbscheme (codeql_cr/dbscheme.cr), and `qll`
# prints Ast.qll, the QL classes over its AST tables (codeql_cr/qll.cr).
# `qll-all` prints AllAst.qll, the same classes over written and expanded
# code.
#
# `expansions` writes the code the compiler expanded macros to
# (codeql_cr/expansions.cr). Each EXPANSIONS.jsonl is what
# codeql-cr/expanded/expansions.cr printed for one type-check of a program
# under ROOT. The TRAP goes to TRAPDIR/codeql-cr-expansions.trap, for a
# database that already holds the files as written. LIST is the list the
# files were extracted from: an expansion that starts in a file not on it
# is left out.
require "compiler/crystal/syntax"
require "json"
require "./codeql_cr/ast"
require "./codeql_cr/ast_walker"
require "./codeql_cr/branches"
require "./codeql_cr/dbscheme"
require "./codeql_cr/qll"
require "./codeql_cr/expansions"

module CodeqlCr
  include Crystal

  # TRAP syntax, read from shared/extractor-common/src/trap.rs: a label is
  # `#<hex>`, `#N=*` defines a fresh one, `#N=@"key"` a global one keyed by
  # string, and a string is double-quoted with `"` doubled.
  class Trap
    getter io = IO::Memory.new
    @counter = 0
    @globals = {} of String => String

    def fresh : String
      label = "##{@counter.to_s(16)}"
      @counter += 1
      @io << label << "=*\n"
      label
    end

    def global(key : String) : {String, Bool}
      if label = @globals[key]?
        return {label, false}
      end
      label = "##{@counter.to_s(16)}"
      @counter += 1
      @globals[key] = label
      @io << label << "=@" << Trap.quote(key) << "\n"
      {label, true}
    end

    def tuple(table : String, *args)
      @io << table << "("
      args.each_with_index do |arg, i|
        @io << "," if i > 0
        case arg
        when Label then @io << arg.value
        when Int   then @io << arg
        else            @io << Trap.quote(arg.to_s)
        end
      end
      @io << ")\n"
    end

    # The same as `tuple`, for a row whose columns are counted at run time.
    def row(table : String, columns : Array(Label | Int32 | String)) : Nil
      @io << table << "("
      columns.each_with_index do |column, i|
        @io << "," if i > 0
        case column
        in Label  then @io << column.value
        in Int32  then @io << column
        in String then @io << Trap.quote(column)
        end
      end
      @io << ")\n"
    end

    # A TRAP file is UTF-8 text. A Crystal string literal may hold any
    # bytes ("\xff"), so bytes that are not UTF-8 become U+FFFD here.
    def self.quote(s : String) : String
      "\"#{s.scrub.gsub('"', "\"\"")}\""
    end

    # Same escaping as trap.rs `escape_key`, for keys built from paths.
    def self.escape_key(s : String) : String
      s.gsub({'&' => "&amp;", '{' => "&lbrace;", '}' => "&rbrace;",
              '"' => "&quot;", '@' => "&commat;", '#' => "&num;"})
    end
  end

  # A label, so `tuple` can tell it from a string column.
  record Label, value : String

  record DefRow, name : String, line : Int32, column : Int32,
    end_line : Int32, end_column : Int32

  # Top-level only: a def directly in the file's body, bare or under a
  # visibility modifier (`private def`). Defs inside a class, module, lib,
  # macro or `{% %}` block are not top-level and are not listed here; they
  # are in the AST tables.
  def self.top_level_defs(root : ASTNode) : Array(DefRow)
    nodes = root.is_a?(Expressions) ? root.expressions : [root]
    rows = [] of DefRow
    nodes.each do |node|
      node = node.exp if node.is_a?(VisibilityModifier)
      next unless node.is_a?(Def)
      loc = node.location
      next unless loc
      fin = node.end_location || loc
      rows << DefRow.new(node.name, loc.line_number, loc.column_number,
        fin.line_number, fin.column_number)
    end
    rows
  end

  # Writes every call, its positional arguments, and every string
  # interpolation. `scope` is the innermost enclosing def (`A::B.m` or
  # `A::B#m`), class or module, or "" at the top level.
  # Macro code is skipped: a macro body is text until it is expanded, and
  # its `{{...}}` pieces would otherwise show up as calls.
  class CallWalker < Visitor
    @scope = [] of String
    @interps = {} of UInt64 => String

    def initialize(@trap : Trap, @file : String)
    end

    def visit(node : ASTNode) : Bool
      case node
      when Macro, MacroFor, MacroIf, MacroExpression, MacroVerbatim
        return false
      when ClassDef, ModuleDef
        @scope << [@scope.last?, node.name.to_s].compact.join("::")
      when Def
        @scope << "#{@scope.last?}#{node.receiver ? "." : "#"}#{node.name}"
      when Call
        call(node)
      when StringInterpolation
        interp(node)
      end
      true
    end

    def end_visit(node : ASTNode)
      @scope.pop if node.is_a?(ClassDef) || node.is_a?(ModuleDef) || node.is_a?(Def)
    end

    def call(node : Call)
      label = @trap.fresh
      @trap.tuple("calls", Label.new(label), node.name, node.obj.to_s,
        node.args.size, @scope.last? || "", Label.new(loc(node)))
      node.args.each_with_index do |arg, i|
        kind = arg.is_a?(StringLiteral) ? 0 : arg.is_a?(StringInterpolation) ? 1 : 2
        arg_label = @trap.fresh
        @trap.tuple("call_args", Label.new(arg_label), Label.new(label), i, kind,
          arg.to_s, Label.new(loc(arg.location ? arg : node)))
        if arg.is_a?(StringInterpolation)
          @trap.tuple("arg_interpolation", Label.new(arg_label), Label.new(interp(arg)))
        end
      end
    end

    # Writes an interpolation once, however many times it is reached.
    def interp(node : StringInterpolation) : String
      @interps[node.object_id] ||= begin
        label = @trap.fresh
        @trap.tuple("interpolations", Label.new(label), Label.new(loc(node)))
        node.expressions.each_with_index do |part, i|
          text = part.is_a?(StringLiteral) ? part.value : part.to_s
          @trap.tuple("interpolation_parts", Label.new(label), i,
            part.is_a?(StringLiteral) ? 0 : 1, text)
        end
        label
      end
    end

    def loc(node : ASTNode) : String
      start = node.location.not_nil!
      fin = node.end_location || start
      CodeqlCr.location(@trap, @file, start.line_number, start.column_number,
        fin.line_number, fin.column_number)
    end
  end

  def self.file_label(trap : Trap, path : String) : String
    label, fresh = trap.global("#{Trap.escape_key(path)};sourcefile")
    if fresh
      trap.tuple("files", Label.new(label), path)
      child = label
      dir = File.dirname(path)
      loop do
        folder, new_folder = trap.global("#{Trap.escape_key(dir)};folder")
        trap.tuple("containerparent", Label.new(folder), Label.new(child))
        break unless new_folder
        trap.tuple("folders", Label.new(folder), dir)
        parent = File.dirname(dir)
        break if parent == dir
        child = folder
        dir = parent
      end
    end
    label
  end

  def self.location(trap : Trap, file : String, l1, c1, l2, c2) : String
    label = trap.fresh
    trap.tuple("locations_default", Label.new(label), Label.new(file), l1, c1, l2, c2)
    label
  end

  # One line of the CLI's diagnostic JSONL, fields as in
  # shared/tree-sitter-extractor/src/diagnostics.rs `DiagnosticMessage`.
  def self.diagnostic_json(path : String, tag : String, verb : String, line : Int32, column : Int32, message : String) : String
    {
      "timestamp"        => Time.utc.to_rfc3339,
      "source"           => {"id" => "crystal/#{tag}", "name" => "Could not #{verb} Crystal file", "extractorName" => "crystal"},
      "plaintextMessage" => "#{path}:#{line}:#{column}: #{message}",
      "severity"         => "warning",
      "visibility"       => {"statusPage" => true, "cliSummaryTable" => true, "telemetry" => true},
      "location"         => {"file" => path, "startLine" => line, "startColumn" => column, "endLine" => line, "endColumn" => column},
    }.to_json
  end

  # Macro code the extractor does not read: a `{% if %}`, `{% for %}` or
  # `{% verbatim %}` block, whose branches are text until the compiler
  # expands them, and a `macro` definition's body. `kind` is the
  # diagnostics tag the block is written under.
  record UnreadMacro, kind : String, line : Int32, column : Int32,
    end_line : Int32, end_column : Int32 do
    def lines : Int32
      end_line - line + 1
    end
  end

  UNREAD_BLOCK      = "macro-block-not-read"
  UNREAD_DEFINITION = "macro-definition-not-read"
  # A `{% if %}` block every branch of which was read as code
  # (codeql_cr/branches.cr). It is counted, and has no diagnostics row.
  READ_BLOCK = "macro-block-read"

  # Finds the outermost unread macro code of a file. A block inside a
  # block, or inside a definition, is part of the outer one and is not
  # listed again. A lone `{{ ... }}` or `{% ... %}` is not listed: it is
  # one expression, not a body of code.
  class UnreadMacroWalker < Visitor
    getter found = [] of UnreadMacro

    # `branches` is what Branches.read gave for the file; without it every
    # block counts as not read.
    def initialize(@branches : Branches::Result? = nil)
    end

    def visit(node : ASTNode) : Bool
      case node
      when MacroIf
        note(node, @branches.try(&.whole?(node)) ? READ_BLOCK : UNREAD_BLOCK)
        false
      when MacroFor, MacroVerbatim
        note(node, UNREAD_BLOCK)
        false
      when Macro
        note(node, UNREAD_DEFINITION)
        false
      else
        true
      end
    end

    private def note(node : ASTNode, kind : String) : Nil
      start = node.location
      return unless start
      fin = node.end_location || start
      @found << UnreadMacro.new(kind, start.line_number, start.column_number,
        fin.line_number, fin.column_number)
    end
  end

  # What a run did not read, added up over its files, for the line the
  # extractor ends on.
  class Unread
    getter blocks = 0
    getter block_lines = 0
    getter block_files = 0
    getter definitions = 0
    getter definition_lines = 0
    getter read_blocks = 0
    getter read_lines = 0

    def add(found : Array(UnreadMacro)) : Nil
      in_blocks = found.select { |m| m.kind == UNREAD_BLOCK }
      in_definitions = found.select { |m| m.kind == UNREAD_DEFINITION }
      @blocks += in_blocks.size
      @block_lines += in_blocks.sum(&.lines)
      @block_files += 1 unless in_blocks.empty?
      @definitions += in_definitions.size
      @definition_lines += in_definitions.sum(&.lines)
      read = found.select { |m| m.kind == READ_BLOCK }
      @read_blocks += read.size
      @read_lines += read.sum(&.lines)
    end

    def summary : String
      "#{@blocks} macro block(s) of #{@block_lines} line(s) in #{@block_files} file(s) not read, " \
      "#{@definitions} macro definition(s) of #{@definition_lines} line(s) not read, " \
      "#{@read_blocks} macro block(s) of #{@read_lines} line(s) read branch by branch"
    end
  end

  # One row for each unread piece of macro code, at its own lines, so a
  # query can list them. Severity 30 is @diagnostic_warning in
  # crystal.dbscheme: the file parsed, and this part of it is text.
  def self.unread_rows(trap : Trap, file : String, path : String, found : Array(UnreadMacro)) : Nil
    found.each do |m|
      next if m.kind == READ_BLOCK
      loc = location(trap, file, m.line, m.column, m.end_line, m.end_column)
      what = m.kind == UNREAD_BLOCK ? "macro block" : "macro definition"
      message = "#{what} of #{m.lines} line(s) is not read"
      trap.tuple("diagnostics", Label.new(trap.fresh), 30, m.kind,
        message, "#{path}:#{m.line}:#{m.column}: #{message}", Label.new(loc))
    end
  end

  # One line of the CLI's diagnostic JSONL for a file that holds unread
  # macro blocks. It is on the status page and not in the CLI's summary
  # table, which is for files that could not be read at all.
  def self.unread_json(path : String, found : Array(UnreadMacro)) : String
    blocks = found.select { |m| m.kind == UNREAD_BLOCK }
    first = blocks.first
    ranges = blocks.map { |m| "#{m.line}-#{m.end_line}" }.join(", ")
    {
      "timestamp"        => Time.utc.to_rfc3339,
      "source"           => {"id" => "crystal/#{UNREAD_BLOCK}", "name" => "Macro blocks of a Crystal file were not read", "extractorName" => "crystal"},
      "plaintextMessage" => "#{path}: #{blocks.size} macro block(s) of #{blocks.sum(&.lines)} line(s) not read, at lines #{ranges}",
      "severity"         => "warning",
      "visibility"       => {"statusPage" => true, "cliSummaryTable" => false, "telemetry" => true},
      "location"         => {"file" => path, "startLine" => first.line, "startColumn" => first.column, "endLine" => first.end_line, "endColumn" => first.end_column},
    }.to_json
  end

  # Doc comments are kept, so a node's `doc` field is filled the way
  # `crystal doc` would see it.
  def self.parse(source : String, path : String) : ASTNode
    parser = Parser.new(source)
    parser.filename = path
    parser.wants_doc = true
    parser.parse
  end

  # The whole TRAP of a file that could not be extracted: its `files` row
  # and one diagnostic, with nothing of a tree that was partly written.
  def self.unextracted(path : String, tag : String, line : Int32, column : Int32, message : String, diag : IO?) : Trap
    verb = tag == "parse-error" ? "parse" : "extract"
    STDERR.puts "codeql-cr-extractor: cannot #{verb} #{path}:#{line}:#{column}: #{message}"
    trap = Trap.new
    file = file_label(trap, path)
    loc = location(trap, file, line, column, line, column)
    # Severity 40 is @diagnostic_error in crystal.dbscheme.
    trap.tuple("diagnostics", Label.new(trap.fresh), 40, tag,
      message, "#{path}:#{line}:#{column}: #{message}", Label.new(loc))
    diag.try &.puts(diagnostic_json(path, tag, verb, line, column, message))
    trap
  end

  # Returns the number of files that could not be extracted. The macro code
  # that was parsed and not read is added to `unread`, and written with the
  # file: a row for each piece, and one line of `diag` for a file with a block.
  def self.extract(files : Array(String), archive : String, trap_dir : String, diag : IO?, unread : Unread? = nil) : Int32
    failed = 0
    files.each do |path|
      source = File.read(path)
      archived = File.join(archive, path)
      Dir.mkdir_p(File.dirname(archived))
      File.write(archived, source)

      trap = Trap.new
      file = file_label(trap, path)
      begin
        root, branches = Branches.read(parse(source, path), path)
        top_level_defs(root).each do |row|
          loc = location(trap, file, row.line, row.column, row.end_line, row.end_column)
          trap.tuple("top_level_defs", Label.new(trap.fresh), row.name, Label.new(loc))
        end
        root.accept(CallWalker.new(trap, file))
        walker = AstWalker.new(trap, file)
        walker.locals_from_calls = branches.locals_from_calls
        walker.walk(root)
        branches.read.each do |branch|
          code = branch.root
          next unless code
          label = walker.walk_branch(code, branch.block)
          next unless label
          trap.tuple("crystal_macro_branch_code", Label.new(label), branch.index, branch.condition)
        end
        macros = UnreadMacroWalker.new(branches)
        root.accept(macros)
        unread_rows(trap, file, path, macros.found)
        unread.try &.add(macros.found)
        if macros.found.any? { |m| m.kind == UNREAD_BLOCK }
          diag.try &.puts(unread_json(path, macros.found))
        end
      rescue ex : Crystal::SyntaxException
        failed += 1
        trap = unextracted(path, "parse-error", ex.line_number, ex.column_number, ex.message || "syntax error", diag)
      rescue ex : Ast::TooDeep
        failed += 1
        trap = unextracted(path, "ast-too-deep", 0, 0, ex.message || "the tree is too deep", diag)
      end

      trap_path = File.join(trap_dir, path + ".trap")
      Dir.mkdir_p(File.dirname(trap_path))
      File.write(trap_path, trap.io.to_s)
    end
    failed
  end

  def self.main(argv : Array(String)) : Int32
    if argv == ["dbscheme"]
      print Dbscheme.text
      return 0
    end
    if argv == ["qll"]
      print Qll.text
      return 0
    end
    if argv == ["qll-all"]
      print Qll.text(all: true)
      return 0
    end
    case argv.first?
    when "extract"    then extract_main(argv)
    when "expansions" then expansions_main(argv)
    else
      STDERR.puts "usage: codeql-cr-extractor extract --file-list LIST --source-archive-dir DIR --output-dir TRAPDIR"
      STDERR.puts "       codeql-cr-extractor dbscheme"
      STDERR.puts "       codeql-cr-extractor qll"
      STDERR.puts "       codeql-cr-extractor qll-all"
      STDERR.puts "       codeql-cr-extractor expansions --source-root ROOT --output-dir TRAPDIR [--file-list LIST] EXPANSIONS.jsonl..."
      2
    end
  end

  # `pairs` read as `--name value` options, or nil once it has said they
  # are not. `argv` is the whole command line, for the message.
  private def self.options(pairs : Array(String), argv : Array(String)) : Hash(String, String)?
    opts = {} of String => String
    pairs.each_slice(2) do |pair|
      unless pair.size == 2 && pair[0].starts_with?("--")
        STDERR.puts "codeql-cr-extractor: bad arguments: #{argv.inspect}"
        return nil
      end
      opts[pair[0]] = pair[1]
    end
    opts
  end

  private def self.expansions_main(argv : Array(String)) : Int32
    rest = argv[1..]
    # The options come first, and every argument after them is an input.
    named = 0
    while rest[named]?.try &.starts_with?("--")
      named += 2
    end
    inputs = rest[named..]? || [] of String
    opts = options(rest[...named], argv)
    return 2 unless opts
    root = opts["--source-root"]?
    trap_dir = opts["--output-dir"]?
    unless root && trap_dir && inputs.present? && inputs.none?(&.starts_with?("--"))
      STDERR.puts "codeql-cr-extractor: expansions needs --source-root, --output-dir and at least one input"
      return 2
    end
    Expansions.main(inputs, root, opts["--file-list"]?, trap_dir)
  end

  private def self.extract_main(argv : Array(String)) : Int32
    opts = options(argv[1..], argv)
    return 2 unless opts
    list = opts["--file-list"]?
    archive = opts["--source-archive-dir"]?
    trap_dir = opts["--output-dir"]?
    unless list && archive && trap_dir
      STDERR.puts "codeql-cr-extractor: --file-list, --source-archive-dir and --output-dir are all required"
      return 2
    end
    files = File.read_lines(list).map(&.strip).reject(&.empty?)

    diag_dir = ENV["CODEQL_EXTRACTOR_CRYSTAL_DIAGNOSTIC_DIR"]?
    diag = nil
    if diag_dir
      Dir.mkdir_p(diag_dir)
      diag = File.open(File.join(diag_dir, "extractor_#{Process.pid}.jsonl"), "a")
    end
    unread = Unread.new
    failed = extract(files, archive, trap_dir, diag, unread)
    diag.try &.close
    STDERR.puts "codeql-cr-extractor: #{files.size} file(s), #{failed} did not parse, #{unread.summary}"
    # A file that cannot be extracted is reported, never fatal.
    0
  end
end
