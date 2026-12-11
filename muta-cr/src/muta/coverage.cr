require "compiler/crystal/syntax"
require "digest/sha256"
require "file_utils"
require "html"
require "./project"

module Muta
  # Muta::Coverage answers "which spec files reach this source line?" from
  # a kcov map, for PIT-style test selection: a mutant on line L runs only
  # the specs that execute L.
  #
  # A line with no kcov entry is UNKNOWN when it sits inside a `macro`
  # definition, never uncovered. Crystal credits a macro's generated code
  # to the line that calls the macro, so a macro body shows no coverage
  # even when its expansions ran (measured in proto/coverage/macro). A
  # mutant there runs the root's full suite. A line with no entry outside
  # a macro body is uncovered: no spec runs it.
  module Coverage
    # A map that does not describe the tree it is asked about.
    class StaleMapError < Exception; end

    # A build of the map that would produce a wrong map if it went on.
    class BuildError < Exception; end

    # ------------------------------------------------------------------
    # Which source lines sit inside a `macro ... end` definition, read
    # off Crystal's own parser, so a heredoc, a string or a postfix `if`
    # cannot unbalance the count the way a keyword counter can.
    # ------------------------------------------------------------------
    module MacroScanner
      private class Collector < Crystal::Visitor
        getter lines = Set(Int32).new

        def visit(node : Crystal::Macro)
          start = node.location || node.name_location
          finish = node.end_location
          if start && finish
            (start.line_number..finish.line_number).each { |l| @lines << l }
          end
          false
        end

        def visit(node : Crystal::ASTNode)
          true
        end
      end

      def self.macro_line_set(source : String) : Set(Int32)
        parser = Crystal::Parser.new(source)
        collector = Collector.new
        parser.parse.accept(collector)
        collector.lines
      end
    end

    # ------------------------------------------------------------------
    # A kcov cobertura.xml as filename -> {line => hits}. kcov writes each
    # class's filename relative to the report's `<source>`, so the two are
    # joined; a bare filename would make two `app.cr` in different
    # directories one file.
    # ------------------------------------------------------------------
    module Cobertura
      def self.parse(xml : String) : Hash(String, Hash(Int32, Int32))
        base = xml.match(/<source>([^<]*)<\/source>/).try { |m| HTML.unescape(m[1]) }
        out = Hash(String, Hash(Int32, Int32)).new
        xml.scan(/<class\b[^>]*\bfilename="([^"]+)"[^>]*>(.*?)<\/class>/m) do |m|
          file = HTML.unescape(m[1])
          file = File.join(base, file) if base && !file.starts_with?("/")
          lines = out[file] ||= Hash(Int32, Int32).new
          m[2].scan(/<line\b[^>]*\bnumber="(\d+)"[^>]*\bhits="(\d+)"/m) do |lm|
            lines[lm[1].to_i] = lm[2].to_i
          end
        end
        out
      end
    end

    # ------------------------------------------------------------------
    # One answer for one line.
    # ------------------------------------------------------------------
    enum Kind
      CoveredBy        # at least one spec file executed the line
      MacroBodyUnknown # no kcov entry, inside a macro definition
      Uncovered        # no kcov entry, outside any macro definition
    end

    struct Classification
      getter kind : Kind
      getter specs : Array(String)

      def initialize(@kind : Kind, @specs : Array(String) = [] of String)
      end

      # Which spec files to run for a mutant on this line.
      #   :run_named -> the specs listed (the fast path)
      #   :run_all   -> a macro body: the full suite, selection does not apply
      #   :none      -> no spec runs the line; the mutant can only survive
      def selection : {Symbol, Array(String)}
        case kind
        in Kind::CoveredBy        then {:run_named, specs}
        in Kind::MacroBodyUnknown then {:run_all, [] of String}
        in Kind::Uncovered        then {:none, [] of String}
        end
      end
    end

    # Spec files per source line, plus each source file's macro lines.
    # Keys are whatever paths the caller uses, compared as given.
    class LineMap
      @hits : Hash(String, Hash(Int32, Set(String)))
      @macro_lines : Hash(String, Set(Int32))

      def initialize
        @hits = Hash(String, Hash(Int32, Set(String))).new
        @macro_lines = Hash(String, Set(Int32)).new
      end

      def add_source(file : String, contents : String)
        @macro_lines[file] = MacroScanner.macro_line_set(contents)
      end

      # Fold one spec's run in, tagging every line it hit.
      def add_run(spec_file : String, cobertura : Hash(String, Hash(Int32, Int32)))
        cobertura.each do |file, lines|
          lines.each do |lineno, hits|
            add_hit(file, lineno, spec_file) if hits > 0
          end
        end
      end

      def add_hit(file : String, line : Int32, spec_file : String)
        ((@hits[file] ||= Hash(Int32, Set(String)).new)[line] ||= Set(String).new) << spec_file
      end

      def classify(file : String, line : Int32) : Classification
        if (byline = @hits[file]?) && (specs = byline[line]?) && !specs.empty?
          return Classification.new(Kind::CoveredBy, specs.to_a.sort!)
        end
        if (ml = @macro_lines[file]?) && ml.includes?(line)
          return Classification.new(Kind::MacroBodyUnknown)
        end
        Classification.new(Kind::Uncovered)
      end

      def each_hit(& : String, Int32, String ->)
        @hits.keys.sort!.each do |file|
          @hits[file].keys.sort!.each do |line|
            @hits[file][line].to_a.sort!.each { |spec| yield file, line, spec }
          end
        end
      end

      def hit_count : Int32
        @hits.sum { |_, lines| lines.size }
      end
    end

    # ------------------------------------------------------------------
    # One root's map, as a file: `<root>.tsv`. Every path is relative to
    # the project. It records the SHA-256 of every source file it was
    # built from, so a question about a file that has changed since is
    # refused rather than answered from old line numbers.
    #
    #   # muta-cr coverage map 1
    #   # root<TAB>backend
    #   # examples<TAB>769
    #   # spec-files<TAB>467
    #   # failed<TAB>0
    #   # source<TAB><sha256><TAB>backend/src/burl/notes.cr
    #   backend/src/burl/notes.cr<TAB>120<TAB>backend/spec/notes_spec.cr
    # ------------------------------------------------------------------
    class Map
      HEADER = "# muta-cr coverage map 1"

      getter root_name : String
      getter examples : Int32
      getter spec_files : Int32
      getter failed : Int32
      getter sources : Hash(String, String)
      getter lines : LineMap

      def initialize(@root_name : String, @examples : Int32, @spec_files : Int32, @failed : Int32,
                     @sources : Hash(String, String), @lines : LineMap)
      end

      def write(io : IO)
        io << HEADER << '\n'
        io << "# root\t" << root_name << '\n'
        io << "# examples\t" << examples << '\n'
        io << "# spec-files\t" << spec_files << '\n'
        io << "# failed\t" << failed << '\n'
        sources.keys.sort!.each { |f| io << "# source\t" << sources[f] << '\t' << f << '\n' }
        lines.each_hit { |file, line, spec| io << file << '\t' << line << '\t' << spec << '\n' }
      end

      def self.read(path : String) : Map
        text = File.read(path)
        rows = text.lines
        unless rows.first? == HEADER
          raise StaleMapError.new("#{path} is not a muta-cr coverage map (first line #{rows.first?.inspect})")
        end
        meta = {} of String => String
        sources = {} of String => String
        lines = LineMap.new
        rows[1..].each_with_index(2) do |row, n|
          next if row.empty?
          if row.starts_with?("# ")
            parts = row[2..].split('\t')
            if parts[0] == "source" && parts.size == 3
              sources[parts[2]] = parts[1]
            elsif parts.size == 2
              meta[parts[0]] = parts[1]
            else
              raise StaleMapError.new("#{path}:#{n}: unreadable header line")
            end
          else
            parts = row.split('\t')
            line = parts[1]?.try(&.to_i?)
            raise StaleMapError.new("#{path}:#{n}: unreadable row") unless parts.size == 3 && line
            lines.add_hit(parts[0], line, parts[2])
          end
        end
        %w(root examples spec-files failed).each do |k|
          raise StaleMapError.new("#{path}: header has no #{k}") unless meta.has_key?(k)
        end
        new(meta["root"], meta["examples"].to_i, meta["spec-files"].to_i, meta["failed"].to_i, sources, lines)
      end
    end

    # The SHA-256 of a file's bytes, as hex.
    def self.digest(path : String) : String
      Digest::SHA256.new.file(path).hexfinal
    end

    # ------------------------------------------------------------------
    # The answer to `muta-cr coverage FILE:LINE`.
    # ------------------------------------------------------------------
    struct Answer
      getter file : String
      getter line : Int32
      getter root : Root
      getter classification : Classification

      def initialize(@file, @line, @root, @classification)
      end

      def kind : Kind
        classification.kind
      end

      def to_s(io : IO)
        where = "#{file}:#{line}"
        suite = root.dir == "." ? root.spec_dir : File.join(root.dir, root.spec_dir)
        case kind
        in Kind::CoveredBy
          specs = classification.specs
          io << where << " is covered by " << specs.size << (specs.size == 1 ? " spec file:" : " spec files:") << '\n'
          specs.each { |s| io << "  " << s << '\n' }
        in Kind::MacroBodyUnknown
          io << where << " is UNKNOWN: it is inside a macro definition, and kcov credits\n"
          io << "a macro's code to the lines that call the macro. The full " << root.name
          io << " suite applies (" << suite << ").\n"
        in Kind::Uncovered
          io << where << " is uncovered: no " << root.name << " spec runs it.\n"
        end
      end
    end

    # Answer for `file` (relative to the project) at `line`, from `map`.
    # `source_path` is where the file is read now. Refused when the file
    # differs from the one the map was built from.
    def self.answer(root : Root, map : Map, file : String, line : Int32, source_path : String) : Answer
      unless map.root_name == root.name
        raise StaleMapError.new("the map is #{map.root_name}'s, not #{root.name}'s")
      end
      recorded = map.sources[file]?
      raise StaleMapError.new("#{file} is not in the #{root.name} map: rebuild the map") unless recorded
      unless digest(source_path) == recorded
        raise StaleMapError.new("#{file} has changed since the #{root.name} map was built: rebuild the map")
      end
      contents = File.read(source_path)
      count = contents.lines.size
      unless 1 <= line <= count
        raise ConfigError.new("#{file} has #{count} lines, so there is no line #{line}")
      end
      map.lines.add_source(file, contents)
      Answer.new(file, line, root, map.lines.classify(file, line))
    end

    # ------------------------------------------------------------------
    # Building one root's map.
    #
    # The root's spec files are compiled into ONE binary (or a binary the
    # caller built is used), then the binary runs once under kcov per spec
    # file, with `--location` narrowing each run to that file's examples.
    # One compile per root rather than one per spec file: burl's backend
    # root has 467 spec files, and each compile is the whole program.
    # ------------------------------------------------------------------
    class Builder
      record Run, file : String, identities : Set(String), failed : Int32,
        cobertura : Hash(String, Hash(Int32, Int32))

      @cache_dir : String

      # `work` is a directory the builder owns: the entry, the binary, the
      # compiler cache and each run's kcov output go there.
      def initialize(@root : Root, @work : String, @jobs : Int32 = 1,
                     @binary : String? = nil, @log : IO = STDERR)
        raise ArgumentError.new("jobs must be at least 1") if @jobs < 1
        @cache_dir = File.join(@work, "crystal-cache")
      end

      def build : Map
        Dir.mkdir_p(@cache_dir)
        bin = @binary || compile
        groups = enumerate(bin)
        files = groups.keys.sort!
        expected = groups.values.reduce(Set(String).new) { |acc, s| acc | s }
        @log.puts "muta-cr map #{@root.name}: #{expected.size} examples in #{files.size} files, #{@jobs} at a time"

        runs = run_all(bin, files)
        ran = runs.reduce(Set(String).new) { |acc, r| acc | r.identities }
        missing = expected - ran
        unless missing.empty?
          sample = missing.to_a.sort!.first(5).join("\n  ")
          raise BuildError.new("#{missing.size} of #{expected.size} examples ran in no per-file run, so the map " \
                               "would miss what they reach. First few:\n  #{sample}")
        end

        lines = LineMap.new
        runs.each do |r|
          spec = project_path(r.file)
          r.cobertura.each do |file, hits|
            rel = project_path(file)
            hits.each { |line, n| lines.add_hit(rel, line, spec) if n > 0 }
          end
        end
        if lines.hit_count == 0
          raise BuildError.new("kcov recorded no line of #{@root.src_path} in any run. That is kcov " \
                               "collecting nothing, not a root no spec reaches: a binary linked as a PIE " \
                               "loses kcov's breakpoints under load, and the compile here passes -no-pie.")
        end

        Map.new(@root.name, expected.size, files.size, runs.sum(&.failed), source_digests, lines)
      end

      # The root's files relative to the project, by way of the root.
      def project_path(path : String) : String
        rel = Path[File.expand_path(path, @root.root)].relative_to(@root.root).to_s
        if rel.starts_with?("..")
          raise BuildError.new("#{path} is outside the #{@root.name} root (#{@root.root}): a binary " \
                               "compiled somewhere else would credit lines to files that are not here")
        end
        @root.dir == "." ? rel : File.join(@root.dir, rel)
      end

      # The entry `crystal spec` would compile: every spec file, by
      # relative require from the work directory, in byte order.
      def entry_source : String
        specs = @root.discover_specs
        raise BuildError.new("no spec files matching #{@root.spec_pattern} under #{@root.spec_path}") if specs.empty?
        String.build do |io|
          io << "# Written by muta-cr for the " << @root.name << " coverage map. Not source.\n"
          specs.each do |s|
            rel = Path[@root.path(s)].relative_to(@work).to_s
            rel = "./#{rel}" unless rel.starts_with?(".")
            io << "require " << rel.inspect << '\n'
          end
        end
      end

      def compile : String
        entry = File.join(@work, "entry.cr")
        bin = File.join(@work, "spec-binary")
        File.write(entry, entry_source)
        # Line tables (the compiler's default debug level) are what kcov
        # reads. -no-pie keeps kcov's breakpoints at the right addresses:
        # a PIE's load bias comes from the dynamic linker, and losing that
        # handshake under load loses the whole run with exit 0.
        flags = (["-no-pie"] + @root.link_flags).join(" ")
        @log.puts "muta-cr map #{@root.name}: compiling #{@root.discover_specs.size} spec files"
        status, _out, err = sh(["crystal", "build", "--link-flags", flags, entry, "-o", bin])
        raise BuildError.new("compiling the #{@root.name} spec binary failed:\n#{err}") unless status == 0
        bin
      end

      # Each spec file's examples, as identities, from one dry run.
      def enumerate(bin : String) : Hash(String, Set(String))
        xml = File.join(@work, "enumerate.xml")
        status, _out, err = sh([bin, "--dry-run", "--no-color", "--junit_output", xml])
        raise BuildError.new("listing the #{@root.name} examples failed (exit #{status}):\n#{err}") unless status == 0
        groups = Builder.testcases(File.read(xml))
        raise BuildError.new("the #{@root.name} spec binary lists no examples") if groups.empty?
        groups.each_key { |f| project_path(f) }
        groups
      end

      # file -> identities, out of a JUnit report Crystal wrote. The
      # identity is the file, the line and the example's full name, which
      # two examples in one suite never share.
      def self.testcases(xml : String) : Hash(String, Set(String))
        out = Hash(String, Set(String)).new
        xml.scan(/<testcase\b([^>]*)>/) do |m|
          attrs = {} of String => String
          m[1].scan(/(\w+)="([^"]*)"/) { |a| attrs[a[1]] = HTML.unescape(a[2]) }
          file = attrs["file"]?
          next unless file
          id = "#{file}:#{attrs["line"]?} #{attrs["classname"]?} #{attrs["name"]?}"
          (out[file] ||= Set(String).new) << id
        end
        out
      end

      # How many testcases of a report failed or errored.
      def self.failures(xml : String) : Int32
        xml.scan(/<testcase\b[^>]*>\s*<(failure|error)\b/m).size
      end

      # The cobertura report of one kcov run. With `--cobertura-only`, kcov
      # 43 writes it as `cov.xml` at the top of the output directory
      # (measured 2026-12-10). A full run writes `cobertura.xml` into a
      # directory named for the binary and a hash, plus a symlink to that
      # directory, so a glob finds one report twice: the two are folded by
      # their real path. More than one report is no answer.
      def self.cobertura_in(kout : String) : String?
        {"cobertura.xml", "cov.xml"}.each do |name|
          found = Dir.glob(File.join(kout, "**", name), follow_symlinks: true)
            .uniq { |f| File.realpath(f) }
          return found.size == 1 ? found.first : nil unless found.empty?
        end
        nil
      end

      # One `--location` per line of `file`, so every example and context
      # in it is selected and nothing from another file is.
      def self.location_args(file : String, line_count : Int32) : Array(String)
        (1..line_count).flat_map { |l| ["--location", "#{file}:#{l}"] }
      end

      private def run_all(bin : String, files : Array(String)) : Array(Run)
        results = Array(Run | Exception | Nil).new(files.size, nil)
        queue = Channel(Int32).new(files.size)
        files.each_index { |i| queue.send(i) }
        queue.close
        done = Channel(Nil).new
        finished = Atomic(Int32).new(0)
        @jobs.times do
          spawn do
            while i = queue.receive?
              begin
                results[i] = run_one(bin, files[i], i)
              rescue ex
                results[i] = ex
              end
              n = finished.add(1) + 1
              @log.puts "muta-cr map #{@root.name}: #{n}/#{files.size}" if n % 25 == 0 || n == files.size
            end
            done.send(nil)
          end
        end
        @jobs.times { done.receive }
        results.map do |r|
          raise r if r.is_a?(Exception)
          r.as(Run)
        end
      end

      private def run_one(bin : String, file : String, index : Int32) : Run
        dir = File.join(@work, "runs", index.to_s)
        FileUtils.rm_rf(dir)
        Dir.mkdir_p(dir)
        junit = File.join(dir, "junit.xml")
        kout = File.join(dir, "kcov")
        args = ["kcov", "--cobertura-only", "--include-path=#{@root.src_path}", kout,
                bin, "--no-color", "--junit_output", junit] +
               Builder.location_args(file, File.read_lines(file).size)
        # kcov exits with the traced program's status, so a failing
        # example is a non-zero exit here; it is counted, not refused.
        # A run that dies before writing its report is caught by the
        # identity check in #build.
        status, out, err = sh(args)
        report = Builder.cobertura_in(kout)
        unless report && File.exists?(junit)
          found = Dir.glob(File.join(dir, "**", "*")).map { |f| Path[f].relative_to(dir).to_s }.sort!.first(20)
          raise BuildError.new("kcov wrote no #{report ? "JUnit report" : "cobertura.xml"} for #{file} " \
                               "(exit #{status}). Files written: #{found.join(", ")}\n#{out}\n#{err}")
        end
        xml = File.read(junit)
        run = Run.new(file, Builder.testcases(xml).values.reduce(Set(String).new) { |a, s| a | s },
          Builder.failures(xml), Cobertura.parse(File.read(report)))
        FileUtils.rm_rf(dir)
        run
      end

      private def source_digests : Hash(String, String)
        out = {} of String => String
        Dir.glob(File.join(@root.src_path, "**", "*.cr"), follow_symlinks: true).each do |f|
          next unless File.file?(f)
          out[project_path(f)] = Coverage.digest(f)
        end
        out
      end

      # Run through the root's toolchain, in the root, with the builder's
      # own compiler cache: a cache shared with another crystal can run
      # that process's binary in place of this one (mutation/lib.sh,
      # mut_require_private_cache).
      private def sh(argv : Array(String)) : {Int32, String, String}
        cmd = @root.command(argv)
        o = IO::Memory.new
        e = IO::Memory.new
        st = Process.run(cmd[0], cmd[1..], chdir: @root.root, output: o, error: e,
          env: {"CRYSTAL_CACHE_DIR" => @cache_dir})
        {st.exit_code, o.to_s, e.to_s}
      end
    end
  end
end
