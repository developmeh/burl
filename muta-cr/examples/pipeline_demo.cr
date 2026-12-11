# End-to-end demonstration of the muta-cr pipeline on a copied fixture:
#   load manifest -> filter stillborn -> schematize survivors -> ONE compile
#   -> baseline -> per-mutant run -> identity-set verdict, kills split by kind.
#
# Run, with crystal on PATH:  crystal run examples/pipeline_demo.cr
require "../src/muta"
require "file_utils"

fixture = File.expand_path("../spec/fixtures/calc", __DIR__)
root = File.join(Dir.tempdir, "muta-demo-#{Random.rand(1_000_000)}")
FileUtils.rm_rf(root); FileUtils.cp_r(fixture, root)

project = Muta::Root.new(root, "src", ["spec/calc_suite.cr"])
man = Muta::Schemata.load_manifest(File.join(root, "mutants.json"))
puts "target: #{man[:mutants].size} candidate mutants over src/calc.cr"

# 1. stillborn filter (isolation typecheck per mutant)
filtered = Muta::Schemata.filter_stillborn(project, "src/calc.cr", "spec/calc_suite.cr", man[:mutants])
filtered.stillborn.each { |(m, err)| puts "  STILLBORN  #{m.id.ljust(8)} #{m.original} -> #{m.mutated}   (#{err.lines.find(&.includes?("Error:")).try(&.strip)})" }

# 2. schematize survivors, ONE compile
t = Muta::Schemata::Transformer.new(man[:switch_env])
orig = File.read(File.join(root, "src/calc.cr"))
File.write(File.join(root, "src/calc.cr"), t.schematize(orig, filtered.alive))
bin = File.join(root, "spec_bin")
ok, err = Muta::Schemata.compile_batch(project, "src/calc.cr", "spec/calc_suite.cr", bin)
abort "batch compile failed: #{err}" unless ok
puts "one compile of #{filtered.alive.size} survivors -> #{File.basename(bin)}"

# 3. baseline + per-mutant runs, identity-set oracle
run = ->(active : String?) do
  jdir = File.join(root, "j-#{active || "base"}")
  env = {} of String => String?
  env["MUTA_ACTIVE"] = active if active
  o = IO::Memory.new; e = IO::Memory.new
  Process.run(bin, ["--junit_output", jdir], chdir: root, output: o, error: e, env: env)
  File.read(File.join(jdir, "output.xml"))
end
baseline = run.call(nil)

puts "\nresults:"
filtered.alive.each do |m|
  v = Muta::Oracle.verdict(baseline, run.call(m.id))
  label = v.killed? ? v.kind.to_s : "SURVIVED"
  who = v.newly_failing.map(&.name).join(", ")
  puts "  #{label.ljust(18)} #{m.id.ljust(8)} #{m.original} -> #{m.mutated}#{who.empty? ? "" : "   (newly-failing: #{who})"}"
end
FileUtils.rm_rf(root)
