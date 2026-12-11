require "../spec_helper"

# End-to-end: mutate the calc fixture, filter stillborn, ONE compile, run
# per-mutant, decide each verdict with the identity-set oracle. This wires
# Schemata + Oracle on a real target through real `crystal` builds.
describe "muta-cr pipeline (integration, end-to-end on the calc fixture)" do
  it "filters stillborn, compiles once, and splits kills by kind" do
    pending! "crystal or kcov is not on PATH" unless SpecSupport.have_toolchain?

    SpecSupport.with_fixture("calc") do |root|
      project = Muta::Root.new(root, "src", ["spec/calc_suite.cr"])
      man = Muta::Schemata.load_manifest(File.join(root, "mutants.json"))

      # 1. quarantine stillborn BEFORE batching.
      filtered = Muta::Schemata.filter_stillborn(
        project, "src/calc.cr", "spec/calc_suite.cr", man[:mutants])
      filtered.stillborn.map { |(m, _)| m.id }.should eq(["m_still"])
      alive = filtered.alive

      # 2. schematize the survivors into the source, in place on the copy.
      transformer = Muta::Schemata::Transformer.new(man[:switch_env])
      original = File.read(File.join(root, "src/calc.cr"))
      File.write(File.join(root, "src/calc.cr"), transformer.schematize(original, alive))

      # 3. ONE compile of the spec binary.
      bin = File.join(root, "calc_spec_bin")
      ok, err = Muta::Schemata.compile_batch(project, "src/calc.cr", "spec/calc_suite.cr", bin)
      ok.should be_true

      # helper: run the ONE binary with a switch, capture junit.
      run_junit = ->(active : String?) do
        jdir = File.join(root, "junit-#{active || "baseline"}")
        env = {} of String => String?
        env["MUTA_ACTIVE"] = active if active
        SpecSupport.run([bin, "--junit_output", jdir], chdir: root, env: env)
        File.read(File.join(jdir, "output.xml"))
      end

      # 4. baseline immediately before the mutant runs.
      baseline = run_junit.call(nil)

      # 5. verdict per surviving mutant.
      verdicts = {} of String => Muta::Oracle::Verdict
      alive.each { |m| verdicts[m.id] = Muta::Oracle.verdict(baseline, run_junit.call(m.id)) }

      verdicts["m_add"].kind.should eq(Muta::Oracle::KillKind::KilledByAssertion)
      verdicts["m_rel"].kind.should eq(Muta::Oracle::KillKind::KilledByAssertion)
      verdicts["m_idx"].kind.should eq(Muta::Oracle::KillKind::KilledByException)
      verdicts["m_scale"].kind.should eq(Muta::Oracle::KillKind::Survived)
    end
  end
end
