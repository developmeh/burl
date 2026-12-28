module Muta
  module Gate
    # A gate check that did not pass. `status` is the process exit status
    # the command line reports, the same number the bash tool exits with.
    class Refusal < Exception
      getter status : Int32

      def initialize(message : String, @status : Int32 = 1)
        super(message)
      end
    end

    # One mutant's result, one row of a results file.
    module Results
      # The columns of the bash runner and of muta-cr's first format.
      BASE = %w(n file line op token landed affine build verdict killers secs)

      # `baseline` names the baseline the row was compared against and
      # `baseline_age` its age in seconds when the mutant was started.
      # `recheck` is `passed` for a kill on a reused baseline whose examples
      # pass on the unchanged tree, `retaken` for a row run again after its
      # first result was void, and `-` for any other.
      COLUMNS = BASE + %w(baseline baseline_age recheck)

      # The first line of a results file in muta-cr's own format. A file
      # with neither line is read as the bash runner's.
      MAGIC    = "# muta-cr results v2"
      MAGIC_V1 = "# muta-cr results v1"

      # One example that failed under a mutant and not in the baseline.
      # `kind` is `failure` (an assertion) or `error` (an exception). A row
      # with no verdict carries one `readings` item naming where its
      # readings are, and no example.
      record Killer, kind : String, name : String

      record Row,
        n : String, file : String, line : Int32, op : String, token : String,
        landed : String, affine : String, build : String, verdict : String,
        killers : Array(Killer), secs : String,
        baseline : String = "-", baseline_age : String = "-", recheck : String = "-" do
        def landed? : Bool
          landed == "yes"
        end
      end

      def self.read(path : String) : Array(Row)
        unless File.file?(path) && File.size(path) > 0
          raise Refusal.new("#{path} is empty or missing", 2)
        end
        parse(File.read(path), path)
      end

      def self.parse(text : String, source : String = "results") : Array(Row)
        lines = text.split('\n')
        lines.pop if lines.last? == ""
        width = case lines.first?
                when MAGIC    then COLUMNS.size
                when MAGIC_V1 then BASE.size
                end
        lines.shift if width
        lines.shift # the column header
        lines.map_with_index do |line, i|
          row_of(line.split('\t'), width, "#{source}: row #{i + 1}")
        end
      end

      # The bash runner writes each killer as `kind<TAB>example;` and the
      # killers into one column, so that column holds tabs and runs from
      # field 10 to the one before `secs`, which is always last. A killer
      # starts at the column's start or just after a `;`, with its kind
      # and a tab. Example names hold `;` too (5,415 of the e2962e7c
      # run's killer fragments do), so splitting on `;` alone reads the
      # rest of a name as a killer, and a name holding `;failure` reads an
      # exception as an assertion.
      def self.legacy_killers(text : String) : Array(Killer)
        bytes = text.to_slice
        starts = [] of {Int32, String}
        bytes.size.times do |i|
          next unless i == 0 || bytes[i - 1] == ';'.ord
          {"failure", "error"}.each do |kind|
            mark = "#{kind}\t".to_slice
            if i + mark.size <= bytes.size && bytes[i, mark.size] == mark
              starts << {i, kind}
              break
            end
          end
        end
        if starts.empty?
          return text.empty? ? [] of Killer : [Killer.new("readings", text.rchop(";"))]
        end
        starts.map_with_index do |(at, kind), k|
          stop = k + 1 < starts.size ? starts[k + 1][0] : bytes.size
          from = at + kind.size + 1
          Killer.new(kind, text.byte_slice(from, stop - from).rchop(";"))
        end
      end

      # muta-cr's own format keeps every field free of the separators: an
      # example name is escaped, so a killer is `kind:name` and the killers
      # are joined by `;` with no `;` or tab left inside one.
      def self.encode_killers(killers : Array(Killer)) : String
        killers.map { |k| "#{k.kind}:#{escape(k.name)}" }.join(";")
      end

      def self.decode_killers(text : String) : Array(Killer)
        return [] of Killer if text.empty?
        text.split(';').map do |item|
          kind, sep, name = item.partition(':')
          raise Refusal.new("killer #{item.inspect} has no kind", 3) if sep.empty?
          Killer.new(kind, unescape(name))
        end
      end

      ESCAPED = {'%' => "%25", ';' => "%3B", '\t' => "%09", '\n' => "%0A", '\r' => "%0D"}

      def self.escape(s : String) : String
        s.gsub { |c| ESCAPED[c]? || c.to_s }
      end

      def self.unescape(s : String) : String
        s.gsub(/%(25|3B|09|0A|0D)/) { |m| m[1..].to_i(16).chr.to_s }
      end

      def self.write_header(io : IO) : Nil
        io << MAGIC << '\n' << COLUMNS.join('\t') << '\n'
      end

      def self.write_row(io : IO, r : Row) : Nil
        fields = [r.n, r.file, r.line.to_s, r.op, r.token, r.landed, r.affine,
                  r.build, r.verdict, encode_killers(r.killers), r.secs, r.baseline, r.baseline_age, r.recheck]
        if bad = fields.find { |f| f.includes?('\t') || f.includes?('\n') }
          raise Refusal.new("a results field holds a tab or a newline: #{bad.inspect}", 3)
        end
        io << fields.join('\t') << '\n'
      end

      private def self.row_of(f : Array(String), width : Int32?, where : String) : Row
        if width ? f.size != width : f.size < BASE.size
          raise Refusal.new("#{where} has #{f.size} fields; a results row has #{width || "at least #{BASE.size}"}", 3)
        end
        killers = width ? decode_killers(f[9]) : legacy_killers(f[9..-2].join('\t'))
        line = f[2].to_i? || raise Refusal.new("#{where}: line #{f[2].inspect} is not a number", 3)
        return Row.new(f[0], f[1], line, f[3], f[4], f[5], f[6], f[7], f[8], killers, f[-1]) unless width
        Row.new(f[0], f[1], line, f[3], f[4], f[5], f[6], f[7], f[8], killers, f[10], f[11]? || "-", f[12]? || "-", f[13]? || "-")
      end
    end
  end
end
