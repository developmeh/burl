require "./results"

module Muta
  module Gate
    # Two tools' results for one sample of sites, row against row.
    #
    # Replacing a mutation tool is safe when both give the same verdict
    # for the same mutant, and every row where they do not is explained.
    # An explanation is a row of the explained file, so it is read by
    # whoever reviews the switch and not only by whoever ran the sample.
    module Parity
      # One difference: the site, the column that differs, and both
      # values. The columns are `verdict`, `landed`, `affine`, `build`,
      # `killers` (another set of examples or kinds), `order` (the same
      # killers in another order), `missing` (only the first file has the
      # site) and `extra` (only the second has it).
      record Difference, site : String, column : String, old : String, new : String

      # Prints each difference with its explanation and then the counts,
      # or refuses with 6 when a difference has no row in `explained`, or
      # a row there names a difference the files do not have.
      #
      # The explained file is `site<TAB>column<TAB>why` lines; `#` starts
      # a comment. A stale row refuses as an unexplained one does: an
      # explanation nothing needs is a difference somebody stopped
      # looking at.
      def self.compare(old_path : String, new_path : String, explained_path : String, io : IO) : Nil
        old = Results.read(old_path)
        new = Results.read(new_path)
        found = differences(old, new)
        why = explained(explained_path)
        loose = found.reject { |d| why.has_key?({d.site, d.column}) }
        stale = why.keys.reject { |site, column| found.any? { |d| d.site == site && d.column == column } }
        unless loose.empty? && stale.empty?
          lines = loose.map { |d| "  #{d.site} #{d.column}: #{d.old} -> #{d.new}" } +
                  stale.map { |site, column| "  #{site} #{column}: explained, and the files do not differ there" }
          raise Refusal.new("#{loose.size} difference(s) between #{old_path} and #{new_path} have no row in " \
                            "#{explained_path}, and #{stale.size} row(s) there explain nothing:\n#{lines.join("\n")}", 6)
        end
        found.each { |d| io.puts "#{d.site} #{d.column}: #{d.old} -> #{d.new} -- #{why[{d.site, d.column}]}" }
        both = old.count { |r| new.any? { |n| key(n) == key(r) } }
        verdicts = found.count { |d| d.column == "verdict" }
        io.puts "parity: #{old.size} row(s) in the first file, #{both} in both, #{both - verdicts} verdict(s) " \
                "equal, #{found.size} difference(s), each explained"
      end

      def self.differences(old : Array(Results::Row), new : Array(Results::Row)) : Array(Difference)
        theirs = new.to_h { |r| {key(r), r} }
        found = [] of Difference
        old.each do |a|
          b = theirs[key(a)]?
          if b.nil?
            found << Difference.new(key(a), "missing", a.verdict, "(no row)")
            next
          end
          {"verdict" => {a.verdict, b.verdict}, "landed" => {a.landed, b.landed},
           "affine" => {a.affine, b.affine}, "build" => {a.build, b.build}}.each do |column, (x, y)|
            found << Difference.new(key(a), column, x, y) unless x == y
          end
          # A row with no verdict names where its readings are, a path of
          # the run that wrote it, which no two runs share.
          next if a.killers.any? { |k| k.kind == "readings" } || b.killers.any? { |k| k.kind == "readings" }
          if a.killers.sort_by { |k| {k.kind, k.name} } != b.killers.sort_by { |k| {k.kind, k.name} }
            found << Difference.new(key(a), "killers", "#{a.killers.size} killer(s)", "#{b.killers.size} killer(s)")
          elsif a.killers != b.killers
            found << Difference.new(key(a), "order", "#{a.killers.size} killer(s)", "the same in another order")
          end
        end
        mine = old.map { |r| key(r) }.to_set
        new.each { |b| found << Difference.new(key(b), "extra", "(no row)", b.verdict) unless mine.includes?(key(b)) }
        found
      end

      private def self.key(r : Results::Row) : String
        "#{r.file}:#{r.line}:#{r.op}:#{r.token}"
      end

      private def self.explained(path : String) : Hash({String, String}, String)
        rows = {} of {String, String} => String
        File.each_line(path) do |line|
          next if line.starts_with?('#') || line.strip.empty?
          f = line.split('\t')
          unless f.size == 3 && f.none?(&.empty?)
            raise Refusal.new("#{path}: #{line.inspect} is not `site<TAB>column<TAB>why`", 6)
          end
          rows[{f[0], f[1]}] = f[2]
        end
        rows
      rescue ex : File::Error
        raise Refusal.new("#{path}: #{ex.message}", 6)
      end
    end
  end
end
