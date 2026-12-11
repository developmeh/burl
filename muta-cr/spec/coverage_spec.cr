require "./spec_helper"

describe Muta::Coverage do
  describe "MacroScanner" do
    it "flags lines inside a macro DEFINITION body, not the call site" do
      src = File.read(File.join(SpecSupport::FIXTURES, "macro/src/macro_sample.cr"))
      macro_lines = Muta::Coverage::MacroScanner.macro_line_set(src)
      # macro block spans `macro make_adder` (4) .. its `end` (8).
      macro_lines.includes?(6).should be_true # `a + b` -- the mutable body line
      macro_lines.includes?(5).should be_true # `def self.{{name}}(a, b)`
      # call sites and hand-written code are NOT macro-body:
      macro_lines.includes?(10).should be_false # make_adder(add)
      macro_lines.includes?(15).should be_false # `a * b` in def self.plain
    end

    it "does not flag a plain project with no macros" do
      src = File.read(File.join(SpecSupport::FIXTURES, "calc/src/calc.cr"))
      Muta::Coverage::MacroScanner.macro_line_set(src).empty?.should be_true
    end

    it "is not thrown off by a postfix if, an assigned if, or `end` in a heredoc" do
      src = <<-CR
        def f(x)
          return 1 if x
          y = if x
                2
              else
                3
              end
          s = <<-TXT
            end
            TXT
          y
        end

        macro m(n)
          {{n}} + 1
        end

        def g
          4
        end
        CR
      lines = Muta::Coverage::MacroScanner.macro_line_set(src)
      lines.to_a.sort.should eq([14, 15, 16])
    end
  end

  describe "Cobertura.parse" do
    it "extracts filename -> {line => hits}" do
      xml = <<-XML
        <class filename="/x/src/calc.cr" line-rate="1.0">
          <lines>
            <line number="5" hits="2"/>
            <line number="6" hits="1"/>
          </lines>
        </class>
        XML
      m = Muta::Coverage::Cobertura.parse(xml)
      m["/x/src/calc.cr"][5].should eq(2)
      m["/x/src/calc.cr"][6].should eq(1)
    end

    it "joins a relative class filename to the report's <source>" do
      xml = <<-XML
        <sources><source>/build/source/backend/</source></sources>
        <class filename="src/burl/app.cr" line-rate="1.0">
          <lines><line number="3" hits="1"/></lines>
        </class>
        <class filename="spec/app.cr" line-rate="1.0">
          <lines><line number="3" hits="0"/></lines>
        </class>
        XML
      m = Muta::Coverage::Cobertura.parse(xml)
      m.keys.sort.should eq(["/build/source/backend/spec/app.cr", "/build/source/backend/src/burl/app.cr"])
      m["/build/source/backend/src/burl/app.cr"][3].should eq(1)
    end
  end

  describe "LineMap classification" do
    it "distinguishes covered / macro-body-UNKNOWN / uncovered" do
      map = Muta::Coverage::LineMap.new
      # macro fixture source, so line 6 is known to be macro-body.
      src = File.read(File.join(SpecSupport::FIXTURES, "macro/src/macro_sample.cr"))
      map.add_source("macro_sample.cr", src)
      # kcov attributes generated execution to the CALL SITE (line 10),
      # never the macro body (line 6) -- exactly what the real proto showed.
      map.add_run("spec/macro_suite.cr",
        {"macro_sample.cr" => {10 => 2}})

      # line 10: covered by the spec.
      c10 = map.classify("macro_sample.cr", 10)
      c10.kind.should eq(Muta::Coverage::Kind::CoveredBy)
      c10.specs.should eq(["spec/macro_suite.cr"])
      c10.selection[0].should eq(:run_named)

      # line 6 (`a + b`): NO coverage entry, but inside a macro body ->
      # UNKNOWN, never "uncovered". Selection falls back to the full suite.
      c6 = map.classify("macro_sample.cr", 6)
      c6.kind.should eq(Muta::Coverage::Kind::MacroBodyUnknown)
      c6.selection[0].should eq(:run_all)

      # line 15 (`a * b` in def self.plain): NO coverage, NOT a macro body
      # -> genuinely uncovered / dead.
      c15 = map.classify("macro_sample.cr", 15)
      c15.kind.should eq(Muta::Coverage::Kind::Uncovered)
      c15.selection[0].should eq(:none)
    end
  end
end
