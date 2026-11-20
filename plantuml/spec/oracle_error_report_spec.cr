require "./spec_helper"
require "../src/plantuml/render"
require "./gherkin/oracle_steps"

# FLAKE ORACLEPREFS (plan 1354's backlog). In batch 22, `01-lexical-and-
# frame.feature:1613` failed with "no ERROR report on stderr" on a run
# that did exit 200 with its report, because the JVM wrote a
# java.util.prefs warning first: several oracle JVMs shared one
# preferences directory, and one saw another remove its file. The
# readers of pipe mode's ERROR report looked for it on the first line
# only. These are the readers' own inputs, the forced one included, so
# no oracle runs here.
module OracleErrorReportSpec
  PREFS = "WARNING: Prefs file removed in background " \
          "/build/cache/burl-plantuml-oracle/x/.java/.userPrefs/net/sourceforge/plantuml/prefs.xml"

  REPORT = "ERROR\n1\nSyntax Error? (Assumed diagram type: sequence)\n"
end

describe "the oracle's ERROR report, as the steps read it" do
  it "reads a report that is the first thing on stderr" do
    OracleSteps.error_report_line(OracleErrorReportSpec::REPORT).should eq(2)
    OracleSteps.error_report_message(OracleErrorReportSpec::REPORT).should eq("Syntax Error? (Assumed diagram type: sequence)")
  end

  it "reads a report a JVM warning was written before (the forced prefs warning)" do
    stderr = "#{OracleErrorReportSpec::PREFS}\n#{OracleErrorReportSpec::REPORT}"
    OracleSteps.error_report_line(stderr).should eq(2)
    OracleSteps.error_report_message(stderr).should eq("Syntax Error? (Assumed diagram type: sequence)")
  end

  it "reads file mode's line" do
    OracleSteps.error_report_line("Error line 3 in file: diagram.puml\n").should eq(3)
  end

  it "finds no report where there is none" do
    OracleSteps.error_report_line("#{OracleErrorReportSpec::PREFS}\n").should be_nil
    OracleSteps.error_report_message("#{OracleErrorReportSpec::PREFS}\n").should be_nil
  end

  # An `ERROR` line is a report's start only with a position after it.
  it "takes no ERROR line without a position for a report" do
    OracleSteps.error_report_line("ERROR\nnot a number\n").should be_nil
  end
end
