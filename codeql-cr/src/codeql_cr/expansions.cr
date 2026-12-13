require "json"
require "./ast_walker"

module CodeqlCr
  # Writes the code the compiler expanded macros to, as TRAP (plan 2459,
  # slice 9). The extractor expands nothing itself: it reads the lines
  # codeql-cr/expanded/expansions.cr printed after type-checking a program,
  # parses each expansion's text with the same parser it reads files with,
  # and writes the tree to the AST tables. Each node also gets a row in
  # `crystal_expanded_node`, which is how Ast.qll tells it from written
  # code and leaves it out.
  module Expansions
    # The name the parser is given for an expansion's text. A node whose
    # location has it is at a line and column of that text.
    TEXT = "<expansion>"

    KINDS = {"call" => 0, "inline" => 1, "hook" => 2, "method_missing" => 3}

    FORMAT = 1

    class Malformed < Exception
    end

    # The first line of an input: one type-check.
    class Run
      include JSON::Serializable

      @[JSON::Field(key: "codeql_cr_expansions")]
      getter format : Int32
      getter crystal : String
      getter entry : String
      getter target : String
      getter flags : Array(String)
    end

    # One line after the first, as expansions.cr documents it.
    class Record
      include JSON::Serializable

      getter id : Int32
      getter parent : Int32?
      getter kind : String
      getter name : String
      getter node : String
      getter file : String?
      getter line : Int32
      getter column : Int32
      getter end_line : Int32
      getter end_column : Int32
      @[JSON::Field(key: "macro")]
      getter macro_file : String?
      getter macro_line : Int32?
      getter macro_column : Int32?
      getter text : String
      getter vars : Array(String)
      getter def_nest : Int32
      getter fun_nest : Int32
      getter type_nest : Int32
      getter mode : String
      getter visibility : String
      getter pragmas : Array({Int32, Array(Array(String | Int32))})
      getter count : Int32
    end

    # An expansion to be written: a record, the expansion it is inside, and
    # the written file it is in when it is inside none. The same expansion
    # recorded by two runs is one of these.
    class Expansion
      getter record : Record
      getter parent : Expansion?
      getter file : String?
      getter runs = [] of Int32
      property times = 0
      # Set as it is written.
      property label = ""
      property site = ""
      # The nodes parsed from this expansion's text, by class and place, for
      # an expansion inside it to find the node it expanded.
      getter nodes = {} of {String, Int32, Int32, Int32, Int32} => String

      def initialize(@record, @parent, @file)
      end

      def outermost : Expansion
        top = self
        while parent = top.parent
          top = parent
        end
        top
      end
    end

    # A file as expansions.cr names it, as the database names it: an
    # absolute path for a file under the root, nil for any other.
    def self.written(name : String, root : String) : String?
      name.starts_with?("src:") ? root + name.lchop("src:") : nil
    end

    def self.read(io : IO, name : String) : {Run, Array(Record)}
      first = io.gets || raise Malformed.new("#{name} is empty")
      run = begin
        Run.from_json(first)
      rescue ex : JSON::ParseException
        raise Malformed.new("#{name}: the first line is not the header expansions.cr prints: #{ex.message}")
      end
      raise Malformed.new("#{name}: format #{run.format}, and this extractor reads format #{FORMAT}") unless run.format == FORMAT
      records = [] of Record
      number = 1
      io.each_line do |line|
        number += 1
        next if line.blank?
        begin
          records << Record.from_json(line)
        rescue ex : JSON::ParseException
          raise Malformed.new("#{name}:#{number}: not an expansion: #{ex.message}")
        end
      end
      {run, records}
    end

    # A text with the variables the compiler named itself numbered from 1,
    # in the order they appear. A macro's `%var` becomes `__temp_N`, and N
    # comes from one counter for the whole program, so the same expansion
    # has other numbers in another run, or the second time a method is
    # typed. This is only for telling whether two records are the same
    # expansion: the text that is written and parsed is the compiler's.
    def self.renumbered(text : String) : String
      names = {} of String => String
      text.gsub(/\b__temp_\d+\b/) { |name| names[name] ||= "__temp_#{names.size + 1}" }
    end

    # Puts the runs together: the expansions to write, parents first, and
    # how many records were left out because the written code they start
    # from is not a file of the database. `known` is the database's files;
    # nil keeps every file under the root.
    def self.merge(inputs : Array({Run, Array(Record)}), root : String, known : Set(String)?) : {Array(Expansion), Int32}
      all = [] of Expansion
      by_key = {} of String => Expansion
      left_out = 0
      inputs.each_with_index do |(run, records), run_index|
        seen = {} of Int32 => Expansion?
        records.each do |r|
          parent = nil
          file = nil
          if parent_id = r.parent
            unless seen.has_key?(parent_id)
              raise Malformed.new("expansion #{r.id} of #{run.entry} is inside #{parent_id}, which is not above it")
            end
            parent = seen[parent_id]
          else
            file = r.file.try { |name| written(name, root) }
            file = nil if file && known && !known.includes?(file)
          end
          unless parent || file
            seen[r.id] = nil
            left_out += 1
            next
          end
          # Texts of one length have every node at the same line and column,
          # which an expansion inside this one is placed by.
          key = {parent.try(&.object_id), file, r.line, r.column, r.end_line, r.end_column,
                 r.kind, r.name, r.node, renumbered(r.text), r.text.size,
                 r.vars.map { |name| name.sub(/\A__temp_\d+\z/, "__temp") }.sort!,
                 r.def_nest, r.fun_nest, r.type_nest, r.mode, r.visibility}.to_s
          expansion = by_key[key] ||= Expansion.new(r, parent, file).tap { |e| all << e }
          expansion.times += r.count
          expansion.runs << run_index unless expansion.runs.includes?(run_index)
          seen[r.id] = expansion
        end
      end
      {all, left_out}
    end

    # Reads an expansion's text the way the compiler's own parser was set
    # up to read it. Raises Crystal::SyntaxException when it cannot.
    def self.parse(r : Record, root : String) : Crystal::ASTNode
      parser = Crystal::Parser.new(r.text, var_scopes: [r.vars.to_set])
      parser.filename = TEXT
      parser.wants_doc = true
      parser.visibility = Crystal::Visibility.parse(r.visibility)
      parser.def_nest = r.def_nest
      parser.fun_nest = r.fun_nest
      parser.type_nest = r.type_nest
      unless r.pragmas.empty?
        pragmas = {} of Int32 => Array(Crystal::Lexer::LocPragma)
        r.pragmas.each do |offset, list|
          pragmas[offset] = list.map do |pragma|
            case pragma[0]?
            when "push" then Crystal::Lexer::LocPushPragma.new.as(Crystal::Lexer::LocPragma)
            when "pop"  then Crystal::Lexer::LocPopPragma.new.as(Crystal::Lexer::LocPragma)
            when "set"
              name = pragma[1].as(String)
              Crystal::Lexer::LocSetPragma.new(written(name, root) || name,
                pragma[2].as(Int32), pragma[3].as(Int32)).as(Crystal::Lexer::LocPragma)
            else
              raise Malformed.new("expansion #{r.id}: a pragma that is not push, pop or set: #{pragma.inspect}")
            end
          end
        end
        parser.macro_expansion_pragmas = pragmas
      end
      case r.mode
      when "normal"              then parser.parse
      when "lib"                 then parser.parse(Crystal::Parser::ParseMode::Lib)
      when "lib_struct_or_union" then parser.parse(Crystal::Parser::ParseMode::LibStructOrUnion)
      when "enum"                then parser.parse(Crystal::Parser::ParseMode::Enum)
      when "def_body"            then parser.parse_to_def(Crystal::Def.new("method_missing"))
      else
        raise Malformed.new("expansion #{r.id}: mode #{r.mode.inspect}")
      end
    end

    # Writes the tree of one expansion. A node's location row is a place
    # in written code, because that is all a `files` row can name: the
    # expansion's site for a node of the generated text, and the node's own
    # written place for code the compiler pasted in and kept the place of.
    class Walker < AstWalker
      def initialize(trap : Trap, @expansion : Expansion, @root : String, @known : Set(String)?)
        super(trap, "")
      end

      private def pasted(location : Crystal::Location) : String?
        name = location.filename.as?(String)
        return nil unless name && name != TEXT && name.starts_with?(@root)
        return nil if (known = @known) && !known.includes?(name)
        CodeqlCr.location(@trap, CodeqlCr.file_label(@trap, name), location.line_number,
          location.column_number, location.line_number, location.column_number)
      end

      protected def location_of(id : String, node : Crystal::ASTNode, parent : Row?) : {String, Int32}
        @trap.tuple("crystal_expanded_node", Label.new(id), Label.new(@expansion.label))
        start = node.location
        unless start
          return {parent ? parent.location : @expansion.site, INHERITED}
        end
        if start.filename == TEXT
          fin = node.end_location
          # A node that ends in pasted code ends at a place of another file.
          fin = start unless fin && fin.filename == TEXT
          place = {start.line_number, start.column_number, fin.line_number, fin.column_number}
          @trap.tuple("crystal_expanded_node_position", Label.new(id), *place)
          key = {node.class.name.lchop("Crystal::"), *place}
          @expansion.nodes[key] = id unless @expansion.nodes.has_key?(key)
          {@expansion.site, EXPANSION_SITE}
        elsif label = pasted(start)
          {label, PASTED_START_ONLY}
        else
          {@expansion.site, EXPANSION_SITE}
        end
      end

      protected def position(row : Row, value : Crystal::Location) : String
        pasted(value) || @expansion.site
      end
    end

    record Written, expansions : Int32, unparsed : Int32

    def self.write(trap : Trap, runs : Array(Run), expansions : Array(Expansion), root : String, known : Set(String)?) : Written
      run_labels = runs.map do |run|
        label = trap.fresh
        trap.tuple("crystal_macro_expansion_runs", Label.new(label), run.entry, run.target,
          run.flags.join(" "), run.crystal)
        label
      end
      unparsed = 0
      expansions.each do |expansion|
        r = expansion.record
        label = expansion.label = trap.fresh
        if file = expansion.file
          expansion.site = CodeqlCr.location(trap, CodeqlCr.file_label(trap, file),
            r.line, r.column, r.end_line, r.end_column)
        else
          expansion.site = expansion.outermost.site
        end
        kind = KINDS[r.kind]? || raise Malformed.new("expansion #{r.id}: kind #{r.kind.inspect}")
        trap.tuple("crystal_macro_expansions", Label.new(label), kind, r.name, r.node, r.text,
          Label.new(expansion.site), expansion.times)
        expansion.runs.each do |run|
          trap.tuple("crystal_macro_expansion_in_run", Label.new(label), Label.new(run_labels[run]))
        end
        if (macro_file = r.macro_file) && (macro_line = r.macro_line) && (macro_column = r.macro_column)
          trap.tuple("crystal_macro_expansion_macro", Label.new(label),
            written(macro_file, root) || macro_file, macro_line, macro_column)
        end
        if parent = expansion.parent
          trap.tuple("crystal_macro_expansion_parent", Label.new(label), Label.new(parent.label),
            r.line, r.column, r.end_line, r.end_column)
          if node = parent.nodes[{r.node, r.line, r.column, r.end_line, r.end_column}]?
            trap.tuple("crystal_macro_expansion_node", Label.new(label), Label.new(node))
          end
        end
        begin
          tree = parse(r, root)
          walker = Walker.new(trap, expansion, root, known)
          trap.tuple("crystal_macro_expansion_root", Label.new(label), Label.new(Ast.store(tree, nil, walker)))
        rescue ex : Crystal::SyntaxException
          unparsed += 1
          trap.tuple("crystal_macro_expansion_unparsed", Label.new(label),
            "#{ex.line_number}:#{ex.column_number}: #{ex.message}")
        end
      end
      Written.new(expansions.size, unparsed)
    end

    # `codeql-cr-extractor expansions`: reads each input, writes one TRAP
    # file, and returns the exit status.
    def self.main(inputs : Array(String), root : String, list : String?, trap_dir : String) : Int32
      root = File.expand_path(root) + "/"
      known = list.try { |path| File.read_lines(path).map(&.strip).reject(&.empty?).to_set }
      read = inputs.map { |path| File.open(path) { |io| read(io, path) } }
      read.each do |run, _|
        next if run.crystal == Crystal::VERSION
        STDERR.puts "codeql-cr-extractor: #{run.entry} was type-checked with Crystal #{run.crystal}, and this extractor parses as Crystal #{Crystal::VERSION}"
      end
      expansions, left_out = merge(read, root, known)
      trap = Trap.new
      written = write(trap, read.map(&.[0]), expansions, root, known)
      Dir.mkdir_p(trap_dir)
      File.write(File.join(trap_dir, "codeql-cr-expansions.trap"), trap.io.to_s)
      STDERR.puts "codeql-cr-extractor: #{written.expansions} expansion(s) from #{read.size} run(s), #{written.unparsed} did not parse, #{left_out} left out as not starting in a file of the database"
      0
    rescue ex : Malformed
      STDERR.puts "codeql-cr-extractor: #{ex.message}"
      1
    end
  end
end
