require "./gate_helper"

private def chain_of(path : String) : Muta::Gate::Chain
  Muta::Gate::Chain.new(Muta::Gate::Results.read(path))
end

describe "gate" do
  it "chain: matches chain.awk on the 40-mutant run" do
    # chain-40.bash.txt is mutation/chain.awk's output on the same file.
    chain_of(GateSupport::REAL).to_s.should eq File.read(File.join(GateSupport::FIX, "chain-40.bash.txt"))
  end

  it "chain: a kill with no killer" do
    path = GateSupport.doctored(GateSupport::REAL) do |f, n|
      next nil if n > 4
      f[9] = "" if f[8] == "KILLED-BY-AFFINE"
      f
    end
    refuses("no killing example") { chain_of(path) }
  end

  it "chain: an unenumerated verdict" do
    path = GateSupport.doctored(GateSupport::REAL) do |f, n|
      f[8] = "SOME-NEW-VERDICT" if n == 2
      f
    end
    refuses("by subtraction and") { chain_of(path) }
  end

  # New: chain.awk has this guard and no selftest case for it. A row that
  # did not land and is not NOT-APPLIED leaves both derivations of
  # `judged` agreeing, so only the landed count can see it.
  it "chain: a row that did not land and is not NOT-APPLIED" do
    done = false
    path = GateSupport.doctored(GateSupport::REAL) do |f, _|
      if f[8] == "STILLBORN" && !done
        done = true
        f[5] = "no"
        f[8] = "LOST"
      end
      f
    end
    refuses("not-applied is") { chain_of(path) }
  end

  it "chain: CRASHED is its own term" do
    done = false
    path = GateSupport.doctored(GateSupport::REAL) do |f, _|
      if f[5] == "yes" && f[8] == "KILLED-BY-AFFINE" && !done
        done = true
        f = f[0, 9] + ["readings:x", f[-1]]
        f[8] = "CRASHED"
      end
      f
    end
    chain_of(path).v("CRASHED").should eq 1
  end

  it "chain: a later failure is by assertion" do
    path = GateSupport.doctored(GateSupport::REAL) do |_, n|
      next nil if n > 1
      "1\tsrc/a.cr\t1\tCMP_NEGATE\t==\tyes\tspec/a_spec.cr\t0\tKILLED-BY-AFFINE\terror\tspec.a raises;failure\tspec.a asserts;\t3".split('\t')
    end
    c = chain_of(path)
    {c.by_assertion, c.by_exception}.should eq({1, 0})
  end

  # The killer-split fix. An example named `Alpha parse raises;failure is
  # reported` raised and nothing else failed. chain.awk splits the killers
  # on every `;` and counts the name's tail as an assertion.
  it "chain: a name holding ;failure is still an exception" do
    c = chain_of(File.join(GateSupport::FIX, "results-killer-split.tsv"))
    {c.by_assertion, c.by_exception}.should eq({0, 1})
  end
end
