require "../spec_helper"

# Integration: runs the aspect_demo fixture as a SUBPROCESS (so the hook's
# reopening of Spec's matcher structs never touches muta-cr's own suite)
# and asserts on the enumeration it prints to stderr.
describe "Muta::Aspect hook (integration, real spec run)" do
  it "observes every matcher, tags LOOSE ones, and attributes be_a to a site" do
    pending! "crystal or kcov is not on PATH" unless SpecSupport.have_toolchain?

    demo = File.join(SpecSupport::FIXTURES, "aspect_demo")
    status, _out, err = SpecSupport.run(
      ["crystal", "spec", "spec/demo_suite.cr"],
      chdir: demo)
    status.should eq(0)

    # (value, matcher, expected) is observed per assertion.
    err.should contain("MUTA ASSERT")
    err.should contain("matcher=Spec::EqualExpectation")

    # Loose matchers are enumerated and flagged; tight ones are not.
    err.should contain("class=LOOSE")
    err.should contain("WEAK MATCHER")
    err.should contain("3 of 5 assertions use a LOOSE matcher")

    # THE ORACLE-HOLE FIX: be_a is observed AND carries a real call site
    # (demo_spec.cr:NN), not the proto's site-less "(match-hook)". The
    # should(be_a(T)) : T forall T overload resisted module-reopening; the
    # uniform match-wrap catches it with negation + site from `caller`.
    err.should contain("matcher=Spec::BeAExpectation")
    err.should match(/matcher=Spec::BeAExpectation.*/) # observed at all
    (err =~ /demo_suite\.cr:\d+ negated=false matcher=Spec::BeAExpectation/).should_not be_nil
    err.should_not contain("(match-hook)") # the proto's site-less fallback is gone

    # The disclaimer is always printed: enumerate, never judge.
    err.should contain("NOT a")
    err.should contain("That call is a human's")
  end
end
