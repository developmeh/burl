require "./spec_helper"

# The control for `pending_tally.cr`: the tally fails a suite with a
# pending example it cannot place, and names the example, and the same
# suite without one passes. One build, run both ways.
module PendingTallySpec
  PLANTUML = Path[__DIR__, ".."].normalize
  FIXTURE  = "spec/fixtures/pending_tally/suite.cr"

  def self.run(bin : String, unnamed : Bool) : {Int32, String}
    log = IO::Memory.new
    env = {"PENDING_TALLY_UNNAMED" => (unnamed ? "1" : nil)}
    status = Process.run(bin, ["--no-color"], env: env, output: log, error: log)
    {status.exit_code, log.to_s}
  end
end

describe PendingTally do
  it "fails a suite with a pending example no kind names, and passes it without" do
    bin = File.tempname("pending-tally", "")
    begin
      log = IO::Memory.new
      built = Process.run("crystal", ["build", "--no-color", "-o", bin, PendingTallySpec::FIXTURE],
        chdir: PendingTallySpec::PLANTUML.to_s, output: log, error: log)
      built.success?.should be_true, log.to_s

      rc, text = PendingTallySpec.run(bin, unnamed: false)
      rc.should eq(0), text
      text.should contain("pending by kind: 1 pending (the runner counts 1)")
      text.should contain("pending by kind:     1  @unmeasured: needs a measurement, not code")
      text.should contain("pending by kind:     0  fits no kind")

      rc, text = PendingTallySpec.run(bin, unnamed: true)
      rc.should eq(1), text
      text.should contain("pending by kind: 3 pending (the runner counts 3)")
      text.should contain("pending by kind:     2  fits no kind")
      text.should contain(" -- declared for a reason no kind names")
      text.should contain(" -- a reason no kind names")
      text.should contain("pending by kind: FAILED: 2 pending example(s) fit no kind")
      text.should contain("5 examples, 1 failures, 0 errors, 3 pending")
    ensure
      File.delete?(bin)
    end
  end

  # One reason each, copied from the runners' own output on 6daf3dff, so
  # a kind whose pattern stops matching its runner's text is caught here
  # as well as by the suite's own tally.
  {
    "features 02-participants.feature: a title (@oracle)"                                                                                     => "@oracle: runs in plantumlChecks.plantuml-oracle, not here",
    "features 01-lexical-and-frame.feature: Lines between @pause and @unpause are not part of the diagram (@unmeasured)"                      => "@unmeasured: needs a measurement, not code",
    "features 08-layout.feature: A label is left-aligned (@renderer: no definition yet for Then message 1's label is aligned left)"           => "@renderer: waits on a step definition or a parser step",
    "06-autonumber.feature:1135: Then message 1 is numbered \"500%\" -- message 1: not implemented: percent % (pattern \"0%\")"               => "@renderer: the layout or a fold refuses its diagram by name",
    "08-layout.feature:73: Then x -- the layout refuses it: not laid text yet: a multi-line participant name (line 2)"                        => "@renderer: the layout or a fold refuses its diagram by name",
    "08's @oracle geometry scenarios An actor's head -- holds of the shard's SVG (F1): the head of \"X\": drawn nowhere"                      => "F1: a claim about something the SVG draws nowhere",
    "features 03-arrows-and-messages.feature: t (T12 of 03-arrows-and-messages.md records no utxt picture, fragment or row)"                  => "text art: the transcript records no utxt claim",
    "09-errors-and-refusal.md T7 picture 1 (line 10): not drawn in text art yet: a refused diagram"                                           => "text art: the oracle refuses the diagram too",
    "not drawn in text art yet: a refused diagram"                                                                                            => "text art: the oracle refuses the diagram too",
    "not drawn in text art yet: skinparam"                                                                                                    => "text art: a construct refused by name",
    "01-lexical-and-frame.md T19 fragment 1 (line 659): its source is not a fence of its transcript"                                          => "text art: the transcript's source is not one of its fences",
    "05-groups-notes-dividers.md T52 fragment 1 (line 2228): 05 D16: burl reads `note left of A` as a note; the oracle draws a class diagram" => "text art: burl differs from the oracle on purpose (a D row)",
    "PlantUML::Unsupported totality (R8) refuses T79, which the oracle rejects -- area 04, N5: an activation colour"                          => "parser: a source the oracle rejects is not refused yet",
  }.each do |reason, kind|
    it "puts #{reason[0, 60].inspect}... in #{kind.inspect}" do
      PendingTally.kind_of(reason).try(&.name).should eq(kind)
    end
  end
end
