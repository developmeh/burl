require "./gate_helper"

private alias R = Muta::Gate::Results
private alias P = Muta::Gate::Parity

private def row(site : String, verdict : String, killers = [] of R::Killer, landed = "yes") : R::Row
  file, line, op, token = site.split(':')
  R::Row.new("1", file, line.to_i, op, token, landed, "spec/a_spec.cr", "0", verdict, killers, "1")
end

private def results(rows : Array(R::Row)) : String
  path = GateSupport.tmp("parity") + ".tsv"
  File.open(path, "w") do |f|
    R.write_header(f)
    rows.each { |r| R.write_row(f, r) }
  end
  path
end

private def explained(rows : Array({String, String, String})) : String
  path = GateSupport.tmp("explained") + ".tsv"
  File.write(path, "# why\n" + rows.map { |r| r.join('\t') + "\n" }.join)
  path
end

private A = "src/a.cr:3:CMP_NEGATE:=="
private B = "src/b.cr:9:BOOL_LITERAL:true"

private def killers(*names : String) : Array(R::Killer)
  names.map { |n| R::Killer.new("failure", n) }.to_a
end

describe "gate" do
  # New: the sample comparison slice 5-6 asks for before the switch.
  it "parity: the same rows in both files are no difference" do
    old = results([row(A, "SURVIVED"), row(B, "KILLED-BY-AFFINE", killers("a.one"))])
    printed = IO::Memory.new
    P.compare(old, old, explained([] of {String, String, String}), printed)
    printed.to_s.should eq("parity: 2 row(s) in the first file, 2 in both, 2 verdict(s) equal, 0 difference(s), each explained\n")
  end

  it "parity: a verdict that differs and is not explained refuses with 6" do
    old = results([row(A, "SURVIVED")])
    new = results([row(A, "KILLED-BY-SUITE")])
    ex = expect_raises(Muta::Gate::Refusal) { P.compare(old, new, explained([] of {String, String, String}), IO::Memory.new) }
    ex.status.should eq(6)
    ex.message.to_s.should contain("#{A} verdict: SURVIVED -> KILLED-BY-SUITE")
    printed = IO::Memory.new
    P.compare(old, new, explained([{A, "verdict", "the key fix"}]), printed)
    printed.to_s.should contain("#{A} verdict: SURVIVED -> KILLED-BY-SUITE -- the key fix\n")
    printed.to_s.should contain("0 verdict(s) equal, 1 difference(s)")
  end

  it "parity: an explained row the files do not need refuses with 6" do
    old = results([row(A, "SURVIVED")])
    refuses("explain nothing") { P.compare(old, old, explained([{A, "verdict", "no longer true"}]), IO::Memory.new) }
  end

  it "parity: other killers are `killers`, and the same killers in another order are `order`" do
    old = [row(A, "KILLED-BY-AFFINE", killers("a.one", "a.two")), row(B, "KILLED-BY-AFFINE", killers("b.one", "b.two"))]
    new = [row(A, "KILLED-BY-AFFINE", killers("a.one", "a.three")), row(B, "KILLED-BY-AFFINE", killers("b.two", "b.one"))]
    P.differences(old, new).map { |d| {d.site, d.column} }.should eq([{A, "killers"}, {B, "order"}])
    error = [row(A, "KILLED-BY-AFFINE", [R::Killer.new("error", "a.one"), R::Killer.new("failure", "a.two")])]
    P.differences(old.first(1), error).map(&.column).should eq(["killers"])
  end

  it "parity: a site only one file has is `missing` or `extra`" do
    found = P.differences([row(A, "SURVIVED")], [row(B, "STILLBORN")])
    found.map { |d| {d.site, d.column, d.old, d.new} }.should eq([
      {A, "missing", "SURVIVED", "(no row)"}, {B, "extra", "(no row)", "STILLBORN"},
    ])
  end

  it "parity: a row with no verdict is compared by its verdict, not by where its readings are" do
    old = [row(A, "CRASHED", [R::Killer.new("readings", "/one/crash.txt")])]
    new = [row(A, "CRASHED", [R::Killer.new("readings", "/two/crash.txt")])]
    P.differences(old, new).should be_empty
  end

  it "parity: the landed, affine and build columns are compared" do
    found = P.differences([row(A, "NOT-APPLIED", landed: "NO-files:0")], [row(A, "NOT-APPLIED", landed: "NO-notfound")])
    found.map { |d| {d.column, d.old, d.new} }.should eq([{"landed", "NO-files:0", "NO-notfound"}])
  end

  # Measured 2026-12-12: muta-cr's rows for the backend sites of the
  # 40-mutant bracket, against the bash tool's rows for all 40.
  it "parity: the backend bracket's verdicts equal the bash tool's, and every difference is explained" do
    printed = IO::Memory.new
    dir = File.join(GateSupport::FIX, "bracket")
    P.compare(GateSupport::REAL, File.join(dir, "muta-cr-backend-at-aadaf651.tsv"), File.join(dir, "explained.tsv"), printed)
    printed.to_s.lines.last.should eq("parity: 40 row(s) in the first file, 27 in both, 27 verdict(s) equal, 15 difference(s), each explained")
    printed.to_s.lines.count(&.includes?(" missing: ")).should eq(13)
  end

  it "parity: the command line answers 0, or says what is not explained and answers 6" do
    old = results([row(A, "SURVIVED")])
    new = results([row(A, "KILLED-BY-SUITE")])
    err = IO::Memory.new
    Muta::CLI.run(["parity", old, new, explained([] of {String, String, String})], IO::Memory.new, err).should eq(6)
    err.to_s.should start_with("muta-cr: REFUSING -- 1 difference(s)")
    Muta::CLI.run(["parity", old, old, explained([] of {String, String, String})], IO::Memory.new, err).should eq(0)
    Muta::CLI.run(["parity", old], IO::Memory.new, err).should eq(1)
  end
end
