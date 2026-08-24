require "./spec_helper"
require "./playground/scenarios"

# The checked half of the playground (#221).
#
# `play.cr` is the other half and runs the identical scenario bodies; the
# reasoning for one library with two entry points is in
# `playground/harness.cr`. This file is three lines of work and one
# deliberate absence: it names no scenario, because a list of names here
# is a list somebody has to remember to add to, and a scenario nobody
# added is a scenario that reports nothing forever. That is #205 in its
# other shape, and enumerating the registry is what makes it impossible
# rather than unlikely.
#
# One `it` per scenario rather than one for all of them, so a failure
# names the lineage that broke and the surviving scenarios still run.
describe Burl::Playground do
  Burl::Playground.scenarios.each do |scenario|
    it scenario.summary do
      root = File.tempname("burl-playground", "")
      begin
        run = Burl::Playground.perform(scenario, root)
        # Not the #205 gate -- `.perform` already refused a scenario that
        # asserted nothing, and this cannot fail after it. It is here so
        # that `crystal spec --verbose` reports a per-scenario count, and
        # so the suite's example total moves when a scenario grows.
        run.assertions.should be > 0
      rescue ex : Burl::Playground::Failed
        fail(ex.message.to_s)
      ensure
        FileUtils.rm_rf(root)
      end
    end
  end

  # The registry itself, because everything above is a loop over it and a
  # loop over nothing passes.
  it "has scenarios to run at all" do
    Burl::Playground.scenarios.should_not be_empty
    Burl::Playground.scenarios.map(&.name).uniq.size
      .should eq(Burl::Playground.scenarios.size)
  end
end
