require "../spec_helper"

# Integration: runs the real `crystal`. Validates the
# load-bearing Schemata requirement -- stillborn mutants are filtered by an
# isolation typecheck and reported as their OWN category.
describe "Muta::Schemata.filter_stillborn (integration)" do
  it "quarantines a type-breaking mutant, keeps operator swaps alive" do
    pending! "crystal or kcov is not on PATH" unless SpecSupport.have_toolchain?

    SpecSupport.with_fixture("calc") do |root|
      project = Muta::Root.new(root, "src", ["spec/calc_suite.cr"])
      man = Muta::Schemata.load_manifest(File.join(root, "mutants.json"))

      result = Muta::Schemata.filter_stillborn(
        project, "src/calc.cr", "spec/calc_suite.cr", man[:mutants])

      # m_still: `x + 1` -> `x + 1.0` returns Float64 in an Int32 site.
      result.stillborn.map { |(m, _)| m.id }.should eq(["m_still"])
      # its quarantine carries the real compiler error, not a fold-in.
      result.stillborn.first[1].should contain("must return Int32")

      # everything else type-checks in isolation and stays in the batch.
      result.alive.map(&.id).should eq(["m_add", "m_rel", "m_idx", "m_scale"])

      # the fixture source is restored after the transient swaps.
      File.read(File.join(root, "src/calc.cr")).should contain("x + 1\n")
    end
  end
end
