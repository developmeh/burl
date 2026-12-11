require "./spec_helper"

# Minimal JUnit fixtures shaped exactly like `crystal spec --junit_output`.
private def suite(*cases : String) : String
  "<?xml version=\"1.0\"?>\n<testsuite>\n#{cases.join("\n")}\n</testsuite>"
end

private def pass(name)
  %(  <testcase classname="spec.calc_spec" name="#{name}"/>)
end

private def fail_case(name)
  %(  <testcase classname="spec.calc_spec" name="#{name}"><failure message="Expected: 7\n got: -1">trace</failure></testcase>)
end

private def error_case(name, type = "IndexError")
  %(  <testcase classname="spec.calc_spec" name="#{name}"><error message="Index out of bounds" type="#{type}">trace</error></testcase>)
end

describe Muta::Oracle do
  describe ".parse" do
    it "reads pass / failure / error with the exception type" do
      xml = suite(pass("a"), fail_case("b"), error_case("c", "KeyError"))
      ex = Muta::Oracle.parse(xml)
      ex.size.should eq(3)
      ex[0].outcome.should eq(Muta::Oracle::Outcome::Pass)
      ex[1].outcome.should eq(Muta::Oracle::Outcome::Failure)
      ex[2].outcome.should eq(Muta::Oracle::Outcome::Error)
      ex[2].error_type.should eq("KeyError")
    end
  end

  describe ".verdict" do
    it "SURVIVED when no example newly fails" do
      base = suite(pass("a"), pass("b"))
      v = Muta::Oracle.verdict(base, base)
      v.killed?.should be_false
      v.kind.should eq(Muta::Oracle::KillKind::Survived)
    end

    it "KILLED BY ASSERTION on a newly-failing <failure>" do
      base = suite(pass("combine adds"), pass("nth reads"))
      mut = suite(fail_case("combine adds"), pass("nth reads"))
      v = Muta::Oracle.verdict(base, mut)
      v.kind.should eq(Muta::Oracle::KillKind::KilledByAssertion)
      v.newly_failing.map(&.name).should eq(["combine adds"])
    end

    it "KILLED BY EXCEPTION on a newly-failing <error>" do
      base = suite(pass("nth reads"))
      mut = suite(error_case("nth reads"))
      v = Muta::Oracle.verdict(base, mut)
      v.kind.should eq(Muta::Oracle::KillKind::KilledByException)
    end

    # The load-bearing case: identity, not presence. Both baseline and
    # mutant raise EXACTLY ONE error -- so an error COUNT is unchanged (1 vs
    # 1) and a presence oracle sees no kill. But the failing example is a
    # DIFFERENT one, so the identity SET differs and the mutant is killed.
    it "catches a kill that a count/presence oracle misses (both raise, different example)" do
      base = suite(pass("A"), error_case("B")) # B already flaky/raising
      mut = suite(error_case("A"), pass("B"))  # now A raises, B passes
      # error count is 1 in both runs:
      Muta::Oracle.parse(base).count(&.outcome.error?).should eq(1)
      Muta::Oracle.parse(mut).count(&.outcome.error?).should eq(1)
      v = Muta::Oracle.verdict(base, mut)
      v.killed?.should be_true
      v.newly_failing.map(&.name).should eq(["A"]) # A is new; B was already failing
    end

    it "does NOT count a baseline-failing example as a kill" do
      base = suite(fail_case("already red"))
      mut = suite(fail_case("already red"))
      Muta::Oracle.verdict(base, mut).killed?.should be_false
    end
  end
end
