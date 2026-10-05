# The burl side of decimalformat-diff (see run.sh beside this file).
#
# Builds one pattern set -- seeds, a seeded random draw and a targeted
# product of integer, fraction and affix shapes -- keeps the patterns
# `PlantUML::DecimalPattern` accepts (a disagreement cannot hide behind a
# pattern the parser refuses anyway), and writes into the directory named
# by ARGV[0]:
#
# - patterns.txt: the kept patterns, one per line;
# - values.txt: the values, one per line (DF.java reads the same file);
# - crystal.txt: `<pattern> TAB <value> TAB OK TAB <formatted>`, or `NI`
#   where `AutonumberFold.format` refuses a feature by name, or
#   `CRASH TAB <class>: <message>` where it raised anything else.
#
# Deterministic: the same tree gives the same three files.
require "../../src/plantuml"

outdir = ARGV[0]? || abort "usage: gen.cr <output dir>"

# Negatives matter: `;` subpatterns only show on a negative value, and
# Int32::MIN is where a sign wraps (burl-ff, D1).
values = [0, 1, 5, 12, 123, 999, 1000, 1234, 12345, 99999, 1234567,
          2147483647, -1, -5, -1000, -1234567, -2147483648]

seeds = ["#,##0", "#,##0.00", "0.00", "0.", ".0", ".00", "#.##", "#.", ".#",
         "#,#0", "#,###", "0,0", "#,##,###", "00,000", "#,##0.0#", "0.0##",
         "0.#", "#0.0", "[#,##0]", "<b>#,##0</b>", "'#',##0", "#,##0';'",
         "0;(0)", "#,##0;(#,##0)", "#,###,##0.00", "000,000", "#,0", "0.000",
         "#,##0.", ",#0", ".", "#.0#", "0", "#", "00", "000", "#0", "##0",
         "0#", "[0]", "(0)", "'x'0", "0'x'", "0';'", "-0", "0-", "x0x", "abc",
         "''0''", "'''0'''", "0 ", " 0", "#'0'", "'0'#", "<b>0</b>",
         "<u>[000]", "0'", "'0"]
tokens = ["0", "#", ",", ".", "0", "#", ",", ".", "0", "0", "#", "#", "x",
          "[", "]", "<b>", "</b>", "'", "''", "'0'", "','", "'.'", "-", ";",
          " ", "E", "(", ")", "%", "1", "2", "~", "*"]

pats = [] of String
seeds.each { |p| pats << p }
r = Random.new(20261004)
30000.times { pats << Array.new(r.rand(1..8)) { tokens.sample(r) }.join }

# The shapes random generation under-samples: several grouping groups,
# grouping in the fraction, all-`#`, and an affix per shape (burl-ff,
# d06b).
ints = ["0", "#", "00", "##", "#0", "##0", "#,##0", "#,#0", "#,##,###0",
        "##,##0", "#,#,#,0", "0,000", "00,00,0", "#,###", "#,##0,00",
        "###,###", "0,0", "#,0", ",##0", "#,", "#,##0,", ""]
fracs = ["", ".", ".0", ".00", ".#", ".##", ".0#", ".###", ".0,0", ".#0",
         ".000###", ".,0", ".0.0"]
affixes = [{"", ""}, {"'x'", ""}, {"", "'y'"}, {"(", ")"}, {"<b>", "</b>"}, {"-", ""}]
ints.each { |i| fracs.each { |f| affixes.each { |(a, z)| pats << "#{a}#{i}#{f}#{z}" } } }

pats = pats.uniq.reject { |p| p.empty? || p.includes?('\t') || p.includes?('\n') }

kept = 0
File.write(File.join(outdir, "values.txt"), values.join("\n") + "\n")
File.open(File.join(outdir, "patterns.txt"), "w") do |pf|
  File.open(File.join(outdir, "crystal.txt"), "w") do |cf|
    pats.each do |p|
      next unless PlantUML::DecimalPattern.error(p).nil?
      kept += 1
      pf.puts p
      values.each do |v|
        res = begin
          "OK\t" + PlantUML::AutonumberFold.format(p, v)
        rescue PlantUML::AutonumberFold::NotImplemented
          "NI"
        rescue e
          "CRASH\t#{e.class}: #{e.message}"
        end
        cf.puts "#{p}\t#{v}\t#{res}"
      end
    end
  end
end
STDERR.puts "decimalformat-diff: #{pats.size} patterns generated, #{kept} accepted by the parser, #{values.size} values"
