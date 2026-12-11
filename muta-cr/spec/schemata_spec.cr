require "./spec_helper"

describe Muta::Schemata do
  describe "Transformer (pure)" do
    it "schematizes a site into an env-switched ternary" do
      t = Muta::Schemata::Transformer.new("MUTA_ACTIVE")
      src = "def f(a, b)\n  a + b\nend\n"
      m = Muta::Schemata::Mutant.new("m1", "a + b", "a - b")
      out = t.schematize(src, [m])
      out.should contain(%{(ENV["MUTA_ACTIVE"]? == "m1" ? (a - b) : (a + b))})
      # line structure must be preserved (a chomp regression once collapsed
      # the whole file to a single line, which parses only by luck).
      out.lines.size.should eq(src.lines.size + 1) # +1 for the banner
      out.should contain("def f(a, b)\n")
      out.should contain("\nend\n")
    end

    it "refuses a site that is not exactly-once over CODE lines" do
      t = Muta::Schemata::Transformer.new
      # `a + b` appears in a comment AND in code -> code hit count is 1,
      # so this must PASS (the comment is skipped)...
      ok_src = "# a + b in a comment\ndef f(a, b)\n  a + b\nend\n"
      m = Muta::Schemata::Mutant.new("m1", "a + b", "a - b")
      t.schematize(ok_src, [m]).should contain("? (a - b)")

      # ...but two CODE occurrences must be refused.
      dup_src = "x = a + b\ny = a + b\n"
      expect_raises(Muta::Schemata::Transformer::SiteError, /not found exactly once/) do
        t.schematize(dup_src, [m])
      end
    end

    it "apply_direct swaps the site with no ternary (for isolation checks)" do
      t = Muta::Schemata::Transformer.new
      src = "def f(x)\n  x + 1\nend\n"
      m = Muta::Schemata::Mutant.new("m", "x + 1", "x + 1.0")
      t.apply_direct(src, m).should contain("x + 1.0")
      t.apply_direct(src, m).should_not contain("ENV[")
    end
  end

  describe ".load_manifest" do
    it "reads the fixture mutants.json" do
      man = Muta::Schemata.load_manifest(
        File.join(SpecSupport::FIXTURES, "calc/mutants.json"))
      man[:switch_env].should eq("MUTA_ACTIVE")
      man[:mutants].map(&.id).should eq(["m_add", "m_rel", "m_idx", "m_still", "m_scale"])
    end
  end
end
