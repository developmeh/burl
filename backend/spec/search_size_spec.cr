require "./search_corpus"

# Search at a size `burl.burl` cannot reach, and what it costs.
#
# Two jobs, and keeping them apart is the point of the file:
#
# 1. **Correctness at size is asserted.** Every run below compares the
#    engine's hits against `SearchCorpus::Plan` -- the table of which
#    lines the needle was actually planted on -- so a scan that
#    silently missed a note, capped at some limit, or double-counted a
#    line fails here and nowhere else. `search_spec.cr`'s fixtures are
#    four notes deep; a bug that only appears past the first page of
#    anything cannot show up there.
#
# 2. **Cost is reported and never asserted.** #491 asks for the cost
#    curves and the coordinator asked for "a shape rather than a
#    figure", so the sweeps below vary one thing at a time. But this
#    box runs several `nix flake check`s at once by design, and #233's
#    lesson is that load produces failures that do not look like load
#    -- a wall-clock assertion here would fail exactly when the
#    machine is busiest and would be debugged as a regression. The
#    numbers go into the build log; read them with `nix log`.
#
# One variable at a time, which is #379's lesson rather than a style:
# the earlier reading of these builds as memory-bound was correlational
# and a controlled run beat it. Each sweep below holds everything else
# fixed.
private alias Search = Burl::Search
private alias Q = Burl::Search::Query
private alias Kind = Burl::Search::Kind
private alias Match = Burl::Search::Match
private alias Place = Burl::Search::Place
private alias Shape = SearchCorpus::Shape

# The corpus every sweep varies away from: 300 notes of 40 lines, one
# line in twenty carrying the needle.
private BASELINE = Shape.new(notes: 300, lines: 40, density: 5)

# Asserts the engine found exactly what was planted -- every hit line,
# in every note, and nothing else.
private def assert_matches_plan(document, plan)
  document.sections.size.should eq(plan.hit_notes)
  found = {} of Int64 => Array(Int32)
  document.sections.each { |s| found[s.note_id] = s.hit_lines.map(&.number) }
  found.should eq(plan.hits)
  document.hit_count.should eq(plan.hit_lines)
end

private def with_corpus(shape, &)
  with_test_db do |db|
    notes, plan = SearchCorpus.build(db, shape)
    yield notes, plan
  end
end

describe "Burl::Search at size" do
  it "finds exactly the planted lines as the note count grows" do
    # The headline sweep: three points an order of magnitude apart, so
    # the answer is a slope and not a number.
    [100, 300, 900].each do |count|
      shape = Shape.new(notes: count, lines: 40, density: 5)
      with_corpus(shape) do |notes, plan|
        document = SearchCorpus.report("notes=#{count}", shape) do
          Search.run(notes, Q.new(text: SearchCorpus::NEEDLE, context_lines: 0))
        end
        assert_matches_plan(document, plan)
      end
    end
  end

  it "finds exactly the planted lines as the bodies grow" do
    # The same total work arrives as few big notes or many small ones,
    # and they are not the same query: a per-note cost (opening the
    # body, scanning it for tasks) is paid once per note, and a
    # per-line cost is paid once per line.
    [10, 40, 160].each do |lines|
      shape = Shape.new(notes: 300, lines: lines, density: 5)
      with_corpus(shape) do |notes, plan|
        document = SearchCorpus.report("lines=#{lines}", shape) do
          Search.run(notes, Q.new(text: SearchCorpus::NEEDLE, context_lines: 0))
        end
        assert_matches_plan(document, plan)
      end
    end
  end

  it "finds exactly the planted lines as the hit density grows" do
    # Density moves what the *document* costs rather than what the
    # scan costs: every line is looked at either way, and a denser
    # corpus is one that builds more rows out of the same pass.
    [1, 5, 50].each do |density|
      shape = Shape.new(notes: 300, lines: 40, density: density)
      with_corpus(shape) do |notes, plan|
        document = SearchCorpus.report("density=#{density}%", shape) do
          Search.run(notes, Q.new(text: SearchCorpus::NEEDLE, context_lines: 0))
        end
        assert_matches_plan(document, plan)
      end
    end
  end

  it "costs the two match modes on one corpus, and agrees with itself" do
    # Note 81 section 9's "two different cost curves", measured
    # properly for the first time: the same needle, the same notebook,
    # the same document, one compiled as a literal and one as a
    # pattern. Both are full scans -- see `search.cr`'s header for why
    # FTS is not the third curve section 9 expected.
    with_corpus(BASELINE) do |notes, plan|
      literal = SearchCorpus.report("match=text", BASELINE) do
        Search.run(notes, Q.new(text: SearchCorpus::NEEDLE, context_lines: 0))
      end
      pattern = SearchCorpus.report("match=regexp", BASELINE) do
        Search.run(notes, Q.new(text: SearchCorpus::NEEDLE,
          match: Match::Regexp, context_lines: 0))
      end
      assert_matches_plan(literal, plan)
      assert_matches_plan(pattern, plan)
    end
  end

  it "costs the kind set on one corpus" do
    # The default query asks all four kinds, and on a markdown note
    # the task kinds mean a cmark scan per note whether or not the
    # note holds a task. Body-only skips it. Worth knowing which of
    # the two a slow search is.
    with_corpus(BASELINE) do |notes, plan|
      body_only = SearchCorpus.report("kinds=body", BASELINE) do
        Search.run(notes, Q.new(text: SearchCorpus::NEEDLE,
          kinds: [Kind::Body], context_lines: 0))
      end
      every = SearchCorpus.report("kinds=all", BASELINE) do
        Search.run(notes, Q.new(text: SearchCorpus::NEEDLE, context_lines: 0))
      end
      assert_matches_plan(body_only, plan)
      assert_matches_plan(every, plan)
    end
  end

  it "narrows to a scoped quarter of the corpus, and reports it" do
    with_corpus(BASELINE) do |notes, plan|
      folder = plan.folders.first
      inside = plan.in_folder(0)
      document = SearchCorpus.report("scope=one folder", BASELINE) do
        Search.run(notes, Q.new(text: SearchCorpus::NEEDLE, context_lines: 0,
          scope: [Place.new(folder.stable_id)]))
      end
      document.sections.map(&.note_id).each { |id| inside.should contain(id) }
      document.searched.should eq(inside.size)
      document.hit_count.should eq(plan.hits.select { |id, _| inside.includes?(id) }
        .values.sum(&.size))
    end
  end

  it "subtracts an excluded quarter and leaves the rest exactly" do
    with_corpus(BASELINE) do |notes, plan|
      folder = plan.folders.first
      inside = plan.in_folder(0)
      document = SearchCorpus.report("scope=-one folder", BASELINE) do
        Search.run(notes, Q.new(text: SearchCorpus::NEEDLE, context_lines: 0,
          scope: [Place.new(folder.stable_id, exclude: true)]))
      end
      document.sections.map(&.note_id).each { |id| inside.should_not contain(id) }
      expected = plan.hits.reject { |id, _| inside.includes?(id) }
      document.hit_count.should eq(expected.values.sum(&.size))
    end
  end

  it "keeps the context window honest across thousands of hits" do
    # ±1 around every hit, at a density where the windows do not
    # overlap: 3 rows per hit exactly, which is the `1 + 2N` bound
    # section 11 item 3 budgets, met rather than approached.
    shape = Shape.new(notes: 100, lines: 40, density: 5)
    with_corpus(shape) do |notes, plan|
      document = SearchCorpus.report("context=1", shape) do
        Search.run(notes, Q.new(text: SearchCorpus::NEEDLE, context_lines: 1))
      end
      assert_matches_plan(document, plan)
      rows = document.sections.sum(&.lines.size)
      # Every hit but the first of each note has a line above and
      # below; line 0 is a hit and has nothing above it.
      expected = document.sections.sum do |section|
        section.hit_lines.sum { |line| line.number.zero? ? 2 : 3 }
      end
      rows.should eq(expected)
    end
  end
end
