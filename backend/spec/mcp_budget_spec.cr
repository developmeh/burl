require "./spec_helper"
require "../src/burl/mcp"

# The text burl-mcp advertises is what a client sends its model on every
# turn: the server instructions, every tool's description, and every tool's
# input schema (plan 1689, Paul, 2026-11-23: "The MCP is rather large are
# the context descriptions the right shape?"). It was 111K characters on
# 2026-11-23, which is about 28K tokens, and a client already cuts the
# instructions mid-sentence.
#
# This spec is the ratchet: it measures what `initialize` and `tools/list`
# send and fails over a ceiling, so the text cannot grow unnoticed. A
# ceiling is lowered in the same change that trims the text, never raised
# to fit a change; the targets Paul sets for plan 1689 are the last row of
# `CEILINGS`' comment, not yet the values.
#
# It reads the same constants the protocol sends (`Protocol::INSTRUCTIONS`,
# `Tools::DEFINITIONS`) rather than spawning a server, so the numbers are
# the ones `tools/list` writes: a schema is already compact, single-line
# JSON by the time it is a `Definition`.
private record Measure, instructions : Int32, descriptions : Int32, schemas : Int32,
  longest_description : Int32, longest_name : String, longest_schema : Int32, tools : Int32 do
  def total : Int32
    instructions + descriptions + schemas
  end

  def table : String
    String.build do |io|
      io << "instructions " << instructions << ", " << tools << " tool descriptions " << descriptions
      io << ", input schemas " << schemas << ", total " << total << " characters"
      io << "; longest description " << longest_description << " (" << longest_name << ")"
      io << ", longest schema " << longest_schema
    end
  end
end

private def advertised : Measure
  definitions = Burl::MCP::Tools::DEFINITIONS
  longest = definitions.max_by { |d| d.description.size }
  Measure.new(
    instructions: Burl::MCP::Protocol::INSTRUCTIONS.size,
    descriptions: definitions.sum { |d| d.description.size },
    schemas: definitions.sum { |d| d.input_schema.size },
    longest_description: longest.description.size,
    longest_name: longest.name,
    longest_schema: definitions.max_of { |d| d.input_schema.size },
    tools: definitions.size)
end

# These ceilings are PROVISIONAL: the measured values after the 2026-11-23
# trims, set before Paul has answered M-1 (note 1689). Lower them with each
# trim, never raise; the plan's proposed targets are instructions 2,000, one description
# 800, one schema 1,500, all descriptions 28,000, all schemas 25,000 and a
# total of 55,000 (question M-1 on note 1689, not yet answered).
private CEILING_INSTRUCTIONS        =  1967
private CEILING_DESCRIPTIONS        = 43793
private CEILING_SCHEMAS             = 33887
private CEILING_LONGEST_DESCRIPTION =  1335
private CEILING_LONGEST_SCHEMA      =  3301

describe "burl-mcp's advertised text (plan 1689)" do
  it "is no larger than today's ceilings, so it cannot grow back unnoticed" do
    got = advertised
    problems = [] of String
    problems << "instructions #{got.instructions} > #{CEILING_INSTRUCTIONS}" if got.instructions > CEILING_INSTRUCTIONS
    problems << "tool descriptions #{got.descriptions} > #{CEILING_DESCRIPTIONS}" if got.descriptions > CEILING_DESCRIPTIONS
    problems << "input schemas #{got.schemas} > #{CEILING_SCHEMAS}" if got.schemas > CEILING_SCHEMAS
    problems << "longest description #{got.longest_description} (#{got.longest_name}) > #{CEILING_LONGEST_DESCRIPTION}" if got.longest_description > CEILING_LONGEST_DESCRIPTION
    problems << "longest schema #{got.longest_schema} > #{CEILING_LONGEST_SCHEMA}" if got.longest_schema > CEILING_LONGEST_SCHEMA
    problems.should be_empty, "over a ceiling: #{problems.join("; ")}. Measured: #{got.table}"
  end

  it "measures what it says: every tool has a description, and the instructions are not empty" do
    got = advertised
    got.tools.should be > 50
    got.instructions.should be > 0
    Burl::MCP::Tools::DEFINITIONS.each { |d| d.description.should_not be_empty }
  end
end
