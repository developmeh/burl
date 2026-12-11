require "./gate_helper"

private alias R = Muta::Gate::Results

describe "gate" do
  it "results: the killers run from field 10 to the one before secs" do
    rows = R.parse("n\tx\n1\tsrc/a.cr\t3\tOP\t<\tyes\ts\t0\tKILLED-BY-SUITE\tfailure\ta.one;error\ta.two;\t42\n")
    rows[0].killers.should eq [R::Killer.new("failure", "a.one"), R::Killer.new("error", "a.two")]
    rows[0].secs.should eq "42"
  end

  it "results: a name holding ; and ;failure is one killer" do
    R.legacy_killers("error\tParser raises;failure is reported;").should eq [R::Killer.new("error", "Parser raises;failure is reported")]
  end

  # New. The bash runner's rows are never shorter than 11 fields; a
  # shorter one is a truncated write, which a full disk has produced.
  it "results: a short row" do
    refuses("a results row has at least 11") { R.parse("n\tx\n1\tsrc/a.cr\t3\n") }
  end

  # The killer-split fix's format: muta-cr's own results keep `;`, tabs
  # and newlines out of every field, so a row reads back exactly.
  it "results: muta-cr's format round-trips any example name" do
    killers = [R::Killer.new("error", "a;failure\tb%3B\nc"), R::Killer.new("failure", "plain")]
    row = R::Row.new("1", "src/a.cr", 3, "CMP_NEGATE", "==", "yes", "spec/a_spec.cr", "0", "KILLED-BY-SUITE", killers, "9")
    io = IO::Memory.new
    R.write_header(io)
    R.write_row(io, row)
    io.to_s.lines.last.split('\t').size.should eq 11
    R.parse(io.to_s).should eq [row]
  end
end
