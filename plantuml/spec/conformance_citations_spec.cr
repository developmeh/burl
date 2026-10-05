require "./features_spec"

# Every Gherkin scenario CONFORMANCE.md cites, run here and required to
# pass. `conformance-check.sh` sees that a cited scenario exists, is the
# only scenario of its file with that title, and is tagged @parser or
# @renderer; it cannot see that a @renderer scenario pends -- statically,
# on a step with no definition yet, or at runtime, on a fold's
# `pending!`. A pending scenario asserts nothing, so a row citing one
# would be the unbacked claim the table exists to refuse.
#
# Citations are read the way the script reads them: the backticked names
# in the last cell of each row of a table whose header ends `Asserted
# by`, skipping cells that say `not yet`. A name that mentions `.feature`
# or starts `features` must be exactly `features/NN-<area>.feature:
# <title>`; anything else is a failure here as it is there, never
# silently skipped.
module ConformanceCitations
  FEATURE = /\Afeatures\/(\d\d-[a-z0-9-]+\.feature): (.+)\z/

  # The backticked names of every `Asserted by` cell that is not `not yet`.
  def self.names(doc : String) : Array(String)
    names = [] of String
    in_table = false
    doc.each_line do |line|
      unless line.starts_with?('|')
        in_table = false
        next
      end
      last = line.rstrip.rchop('|').rstrip
      last = last[(last.rindex('|') || -1) + 1..].strip
      if last == "Asserted by"
        in_table = true
        next
      end
      next unless in_table
      next if last.matches?(/\A-+\z/) || last.downcase.starts_with?("not yet")
      last.scan(/`([^`]*)`/) { |m| names << m[1] }
    end
    names
  end

  def self.feature_citation?(name : String) : Bool
    name.includes?(".feature") || name.starts_with?("features")
  end
end

describe "CONFORMANCE.md's feature citations" do
  doc = File.read(Path[__DIR__, "..", "CONFORMANCE.md"])
  cites = ConformanceCitations.names(doc).select { |n| ConformanceCitations.feature_citation?(n) }.uniq

  it "finds feature citations to check" do
    cites.should_not be_empty
  end

  cites.each do |cite|
    it "runs #{cite}, cited by CONFORMANCE.md" do
      m = ConformanceCitations::FEATURE.match(cite)
      fail "CONFORMANCE.md has a feature citation not of the form features/NN-<area>.feature: <title>: #{cite}" unless m
      file, title = m[1], m[2]
      path = (FeatureRunner::DIR / file).to_s
      fail "CONFORMANCE.md cites #{file}, which does not exist" unless File.exists?(path)
      found = Gherkin.read_file(path).scenarios.select { |s| s.title == title }
      fail "CONFORMANCE.md cites #{file}: #{title.inspect}, and no scenario has that title" if found.empty?
      fail "CONFORMANCE.md cites an ambiguous title: #{found.size} scenarios in #{file} are titled #{title.inspect}" if found.size > 1
      sc = found.first
      if reason = FeatureRunner.pending_reason(sc)
        fail "CONFORMANCE.md cites a scenario that is pending (#{reason})"
      end
      begin
        FeatureRunner.run(sc, path)
      rescue e : Spec::ExamplePending
        fail "CONFORMANCE.md cites a scenario that pends at runtime: #{e.message}"
      end
    end
  end
end
