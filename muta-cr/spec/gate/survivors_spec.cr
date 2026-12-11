require "./gate_helper"

describe "gate" do
  w = GateSupport.world

  it "writer: matches survivors.sh on the synthetic results" do
    # survivors-synthetic.bash.tsv is survivors.sh's output on the same
    # results and tree, less the commit and recorded lines, which name
    # the repository it ran in and the time.
    got = GateSupport.write(GateSupport.options(GateSupport::SYNTH, w.clean, w.head))
      .lines.reject { |l| l.starts_with?("# commit\t") || l.starts_with?("# recorded\t") }
    got.should eq File.read_lines(File.join(GateSupport::FIX, "survivors-synthetic.bash.tsv"))
  end

  it "writer: wrong commit" do
    refuses("results produced at") do
      GateSupport.write(GateSupport.options(GateSupport::SYNTH, w.clean, "0123456789abcdef0123456789abcdef01234567"))
    end
  end

  it "writer: empty results" do
    refuses("empty or missing") { GateSupport.write(GateSupport.options("/nonexistent.tsv", w.clean, w.head)) }
  end

  # New: survivors.sh has this guard and no selftest case for it.
  it "writer: a header and no rows" do
    path = GateSupport.doctored(GateSupport::SYNTH) { nil }
    refuses("a header and no rows") { GateSupport.write(GateSupport.options(path, w.clean, w.head)) }
  end

  # Ports "writer: md5sum reads no stdin". muta-cr hashes in-process, so
  # there is no hash command to be the wrong one; what that guard kept
  # is that every row's hash is over its own line, and an empty hash on
  # every row folds every key in a def into one.
  it "writer: the line hash is over the trimmed line" do
    Muta::Gate::Survivors.line_hash(["  a < b  "], 1).should eq "be58db8c"
    Muta::Gate::Survivors.line_hash(["a"], 2).should eq "d41d8cd9"
  end

  it "writer: a drifted site" do
    moved = false
    path = GateSupport.doctored(GateSupport::SYNTH) do |f, _|
      if f[8] == "SURVIVED" && !moved
        moved = true
        f[2] = (f[2].to_i + 19).to_s
      end
      f
    end
    refuses("does not hold a") { GateSupport.write(GateSupport.options(path, w.clean, w.head)) }
  end

  it "writer: no population" do
    refuses("name the population") { GateSupport.write(GateSupport.options(GateSupport::SYNTH, w.clean, w.head, "")) }
  end

  # New: survivors.sh has this guard and no selftest case for it.
  it "writer: a dirty tree" do
    dir = w.clone("dirty")
    File.write(File.join(dir, "src", "alpha.cr"), "# edited\n", mode: "a")
    refuses("is dirty") { GateSupport.write(GateSupport.options(GateSupport::SYNTH, dir, w.head)) }
  end

  # New: the runner's own untracked paths are not dirt, as survivors.sh
  # ignores mutation/ and the entry files.
  it "writer: the runner's own paths are not dirt" do
    dir = w.clone("runner-paths")
    Dir.mkdir_p(File.join(dir, "mutation"))
    File.write(File.join(dir, "mutation", "results.tsv"), "x\n")
    File.write(File.join(dir, "src", "__mut_entry.cr"), "x\n")
    o = GateSupport.options(GateSupport::SYNTH, dir, w.head, runner_paths: ["mutation/", "*/__mut_entry.cr"])
    GateSupport.write(o).should contain("# key\t")
  end

  # The repeated-line fix: two identical lines with one token in one def
  # are two keys. survivors.sh gives both rows the same key.
  it "writer: identical lines in one def get their own keys" do
    path = File.join(GateSupport::FIX, "results-repeated.tsv")
    keys = GateSupport.write(GateSupport.options(path, w.clean, w.head))
      .lines.reject(&.starts_with?('#')).map(&.split('\t')[0])
    keys.should eq ["src/gamma.cr|CMP_BOUNDARY|<|clamp|1bace353", "src/gamma.cr|CMP_BOUNDARY|<|clamp|1bace353#2"]
  end
end
