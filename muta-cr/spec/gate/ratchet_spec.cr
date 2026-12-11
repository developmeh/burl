require "./gate_helper"

private alias Ratchet = Muta::Gate::Ratchet

private def fresh(survivors : String, worktree : String) : String
  Ratchet.fresh(survivors, worktree, GateSupport::POLICY)
end

private def tag(survivors : String, notes : String, worktree : String) : String
  Ratchet.tag(survivors, notes, worktree, GateSupport::POLICY)
end

private def git(dir : String, *args : String) : String
  GateSupport.git(dir, *args)
end

# A commit of `dir` that changes its first source file after the
# measurement.
private def change_source(dir : String) : Nil
  File.write(File.join(dir, "src", "alpha.cr"), "# a change after the measurement\n", mode: "a")
  git(dir, "commit", "-q", "-am", "source change")
end

# A clone whose release notes declare it unmeasured in several shapes,
# with no survivors file.
private def unmeasured(w : GateSupport::World, name : String) : String
  dir = w.clone(name)
  marker = "Mutation: unmeasured -- #532 run follows on box-m7a against #{w.head}"
  notes = File.join(dir, "docs", "release")
  Dir.mkdir_p(notes)
  File.write(File.join(dir, "VERSION"), "9.9.9\n")
  File.write(File.join(notes, "v9.9.9.md"), "v9.9.9\n\n#{marker}\n")
  File.write(File.join(notes, "v9.9.7.md"), "v9.9.9\n\nno word about #532\n")
  File.write(File.join(notes, "v9.9.6.md"), "v9.9.9\n\n#{marker}\n#{marker}\n")
  File.write(File.join(notes, "v9.9.5.md"), "v9.9.9\n\n#{marker.sub("against #{w.head}", "against #{w.head[0, 8]}")}\n")
  File.write(File.join(notes, "v9.9.4.md"), "v9.9.9\n\n#{marker.sub(" -- ", " - ")}\n")
  git(dir, "add", "-A")
  git(dir, "commit", "-q", "-m", "release bookkeeping, unmeasured")
  dir
end

private def survivors_in(dir : String) : String
  File.join(dir, "mutation", "survivors.tsv")
end

describe "gate" do
  w = GateSupport.world

  it "fresh: no survivors file" do
    refuses("no survivors file") { fresh(File.join(w.root, "absent.tsv"), w.clean) }
  end

  it "fresh: zero survivors" do
    # A header and one blank line: a blank line is not a survivor.
    path = w.edited("no-rows.tsv") { |l| l.starts_with?('#') ? l : nil }
    File.write(path, "\n", mode: "a")
    refuses("records ZERO survivors") { fresh(path, w.clean) }
  end

  it "fresh: recorded elsewhere" do
    side = git(w.clean, "commit-tree", "#{w.head}^{tree}", "-m", "side")
    path = w.edited("other-tree.tsv") { |l| l.starts_with?("# commit\t") ? "# commit\t#{side}" : l }
    refuses("about a different tree") { fresh(path, w.clean) }
  end

  it "fresh: other operator set" do
    path = w.edited("other-set.tsv") { |l| l.starts_with?("# operator-set\t") ? "# operator-set\tv0" : l }
    refuses("different operator set") { fresh(path, w.clean) }
  end

  it "fresh: this tree" do
    fresh(w.surv, w.clean).should contain("survivors file is about this tree")
  end

  it "fresh: a symbolic commit" do
    path = w.edited("symbolic.tsv") { |l| l.starts_with?("# commit\t") ? "# commit\tHEAD" : l }
    refuses("not a full commit sha") { fresh(path, w.clean) }
  end

  it "fresh: two commit lines" do
    path = w.edited("two-commits.tsv") { |l| l.starts_with?("# operator-set\t") ? "# commit\t#{w.head}\n#{l}" : l }
    File.read(path).lines.count(&.starts_with?("# commit\t")).should eq 2
    refuses("commit lines") { fresh(path, w.clean) }
  end

  it "fresh: no population line" do
    path = w.edited("no-pop.tsv") { |l| l.starts_with?("# population\t") ? nil : l }
    refuses("population line") { fresh(path, w.clean) }
  end

  it "fresh: measured, then release files" do
    rel = w.release("rel-ok")
    git(rel, "rev-parse", "HEAD").should_not eq w.head
    fresh(survivors_in(rel), rel).should contain("survivors file is about this tree")
  end

  it "fresh: a source change after" do
    rel = w.release("rel-changed")
    change_source(rel)
    refuses("more than the release") { fresh(survivors_in(rel), rel) }
  end

  it "fresh: a source renamed in" do
    # With rename detection on, git reports a source renamed into the
    # allowlist by its new path alone. The setup asserts it does here.
    dir = w.clone("renamed")
    Dir.mkdir_p(File.join(dir, "mutation"))
    Dir.mkdir_p(File.join(dir, "docs", "release"))
    FileUtils.cp(w.surv, survivors_in(dir))
    git(dir, "mv", "src/alpha.cr", "docs/release/v9.9.8.md")
    git(dir, "add", "-A")
    git(dir, "commit", "-q", "-m", "rename into the allowlist")
    git(dir, "-c", "diff.renames=true", "diff", "--name-only", w.head, "HEAD").lines.should_not contain("src/alpha.cr")
    refuses("has deleted files") { fresh(survivors_in(dir), dir) }
  end

  it "fresh: a diff that fails" do
    # The measured commit's src tree is deleted from a clone whose HEAD
    # changed src: ancestry and rev-parse read only commits, so the diff
    # is the first thing to need that tree.
    rel = w.release("rel-for-broken")
    change_source(rel)
    broken = File.join(w.root, "broken")
    git(w.root, "clone", "-q", "--no-local", rel, broken)
    tree = git(broken, "rev-parse", "#{w.head}:src")
    # A --no-local clone holds one pack. Its objects are unpacked loose,
    # so the one tree can be deleted by itself.
    packs = File.join(broken, ".git", "objects", "pack")
    pack = File.join(w.root, "broken.pack")
    FileUtils.mv(Dir.glob(File.join(packs, "*.pack")).first, pack)
    FileUtils.rm(Dir.glob(File.join(packs, "*")))
    File.open(pack) { |f| Process.run("git", ["-C", broken, "unpack-objects", "-q"], input: f).success?.should be_true }
    FileUtils.rm(File.join(broken, ".git", "objects", tree[0, 2], tree[2..]))
    Process.run("git", ["-C", broken, "cat-file", "-e", tree]).success?.should be_false
    Process.run("git", ["-C", broken, "merge-base", "--is-ancestor", w.head, "HEAD"]).success?.should be_true
    refuses("could not diff") { fresh(survivors_in(broken), broken) }
  end

  it "fresh: a replaced commit" do
    rel = w.release("rel-replaced")
    change_source(rel)
    fake = git(rel, "commit-tree", "HEAD^{tree}", "-m", "fake")
    git(rel, "replace", w.head, fake)
    git(rel, "diff", "--name-only", w.head, "HEAD").should eq ""
    refuses("more than the release") { fresh(survivors_in(rel), rel) }
  end

  it "fresh: a hidden submodule" do
    dir = w.clone("submodule")
    Dir.mkdir_p(File.join(dir, "mutation"))
    FileUtils.cp(w.surv, survivors_in(dir))
    git(dir, "add", "mutation/survivors.tsv")
    git(dir, "update-index", "--add", "--cacheinfo", "160000,#{w.head},vendor/lib")
    git(dir, "commit", "-q", "-m", "a gitlink")
    git(dir, "config", "diff.ignoreSubmodules", "all")
    git(dir, "diff", "--name-only", w.head, "HEAD").lines.should_not contain("vendor/lib")
    refuses("more than the release") { fresh(survivors_in(dir), dir) }
  end

  it "tag: declared unmeasured" do
    dir = unmeasured(w, "unm-ok")
    tag(survivors_in(dir), "docs/release/v9.9.9.md", dir).should contain("UNMEASURED")
  end

  it "tag: declared, notes by full path" do
    dir = unmeasured(w, "unm-full")
    tag(survivors_in(dir), File.join(dir, "docs/release/v9.9.9.md"), dir).should contain("UNMEASURED")
  end

  it "tag: no survivors, no marker" do
    dir = unmeasured(w, "unm-none")
    refuses("neither measured nor declared") { tag(survivors_in(dir), "docs/release/v9.9.7.md", dir) }
  end

  it "tag: two markers" do
    dir = unmeasured(w, "unm-two")
    refuses("Mutation: lines") { tag(survivors_in(dir), "docs/release/v9.9.6.md", dir) }
  end

  it "tag: marker, abbreviated" do
    dir = unmeasured(w, "unm-short")
    refuses("not a full commit sha") { tag(survivors_in(dir), "docs/release/v9.9.5.md", dir) }
  end

  it "tag: marker, near miss" do
    dir = unmeasured(w, "unm-near")
    refuses("not the exact marker") { tag(survivors_in(dir), "docs/release/v9.9.4.md", dir) }
  end

  it "tag: marker, notes not committed" do
    dir = unmeasured(w, "unm-uncommitted")
    FileUtils.cp(File.join(dir, "docs/release/v9.9.9.md"), File.join(dir, "docs/release/v9.9.3.md"))
    refuses("not committed") { tag(survivors_in(dir), "docs/release/v9.9.3.md", dir) }
  end

  it "tag: marker only in the working copy" do
    # Committed without the marker and given one only in the working copy:
    # the tag's message would carry a declaration the tagged tree does not.
    dir = unmeasured(w, "unm-working")
    FileUtils.cp(File.join(dir, "docs/release/v9.9.9.md"), File.join(dir, "docs/release/v9.9.7.md"))
    refuses("not committed") { tag(survivors_in(dir), "docs/release/v9.9.7.md", dir) }
  end

  it "tag: marker, then a source change" do
    dir = unmeasured(w, "unm-changed")
    change_source(dir)
    refuses("more than the release") { tag(survivors_in(dir), "docs/release/v9.9.9.md", dir) }
  end

  it "tag: a replaced commit" do
    dir = unmeasured(w, "unm-replaced")
    change_source(dir)
    fake = git(dir, "commit-tree", "HEAD^{tree}", "-m", "fake")
    git(dir, "replace", w.head, fake)
    git(dir, "diff", "--name-only", w.head, "HEAD").should eq ""
    refuses("more than the release") { tag(survivors_in(dir), "docs/release/v9.9.9.md", dir) }
  end

  it "tag: measured, no marker needed" do
    rel = w.release("rel-tag")
    tag(survivors_in(rel), "docs/release/v9.9.9.md", rel).should contain("survivors file is about this tree")
  end

  it "compare: whole against whole" do
    io = IO::Memory.new
    Ratchet.compare(w.surv, w.surv, io)
    io.to_s.should contain("unchanged: 4\n")
  end

  # New: what compare prints, key by key, against ratchet.sh's shape.
  it "compare: names what moved" do
    old = w.edited("old.tsv") { |l| l.starts_with?("src/beta.cr|CMP_NEGATE") ? nil : l }
    File.write(old, "src/gone.cr|OP|<|f|00000000\tsrc/gone.cr\n", mode: "a")
    io = IO::Memory.new
    Ratchet.compare(old, w.surv, io)
    io.to_s.should eq "killed since the last record (progress):\n  - src/gone.cr|OP|<|f|00000000\n" \
                      "new survivors (findings):\n  + src/beta.cr|CMP_NEGATE|!=|differs?|203431f8\nunchanged: 3\n"
  end

  it "compare: a sample" do
    # Capital S on purpose: compare accepts exactly `whole`.
    path = w.edited("sample.tsv") { |l| l.starts_with?("# population\t") ? "# population\tSample 3 of 40, seed 1" : l }
    refuses("not a whole-tree run") { Ratchet.compare(w.surv, path, IO::Memory.new) }
  end

  it "compare: no population line" do
    path = w.edited("no-pop-compare.tsv") { |l| l.starts_with?("# population\t") ? nil : l }
    refuses("population lines") { Ratchet.compare(w.surv, path, IO::Memory.new) }
  end

  it "audit: unruled survivors" do
    decisions = File.join(w.root, "empty-decisions.tsv")
    File.write(decisions, "x\tno-such-key\tx\n")
    refuses("nobody has ruled") { Ratchet.audit(w.surv, decisions, IO::Memory.new) }
  end

  it "audit: every survivor ruled" do
    decisions = File.join(w.root, "all-ruled.tsv")
    keys = File.read_lines(w.surv).reject { |l| l.starts_with?('#') || l.empty? }.map(&.split('\t')[0])
    File.write(decisions, keys.map { |k| "accepted\t#{k}\tselftest\n" }.join)
    Ratchet.audit(w.surv, decisions, IO::Memory.new).should contain("every surviving mutant is ruled")
  end
end
