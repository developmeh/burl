require "./spec_helper"
require "./support/recipe_wire"
require "./support/mcp_parity"

# Every MCP tool has a recipe step, or a written reason for having none
# (note 2872's acceptance). The table is `spec/support/mcp_parity.cr`.
#
# A gap is allowed. How many there are is pinned, so that a new one is seen:
# a tool added with no step fails first for having no row, and then, if its
# row is a gap, for the count.

private alias Parity = MCPParity

private def parity_tools : Array(String)
  names = [] of String
  with_test_db do |db|
    names = wire_tools(Burl::Notes.new(db.db), db).definitions.map(&.name)
  end
  names
end

# The steps that are not verbs: what reads a list, and burl's own verbs that
# go through one. Named by their patterns.
private def parity_steps : Array(String)
  no_verb_notes = [] of {Int64, String, String}
  vocabulary = Burl::Recipe::Vocabulary.new(no_verb_notes, ->(_ref : Burl::WikiLinks::Ref) { nil.as(Int64?) })
  Burl::Recipe::Complete.steps("", vocabulary).map(&.signature.pattern)
end

describe "MCP tools and recipe steps (note 2872)" do
  it "has one row for every tool" do
    (parity_tools - Parity::ROWS.map(&.tool)).should be_empty
    Parity::ROWS.map(&.tool).tally.select { |_, count| count > 1 }.keys.should be_empty
  end

  it "has no row for a tool that is gone" do
    (Parity::ROWS.map(&.tool) - parity_tools).should be_empty
  end

  it "names only verbs a sent recipe has, and steps that exist" do
    sent = Burl::Verbs::REGISTRY.map(&.verb_spec).select(&.sent).map(&.name)
    known = sent + parity_steps
    unknown = Parity::ROWS.flat_map { |row| row.by.reject { |name| known.includes?(name) }.map { |name| {row.tool, name} } }
    unknown.should be_empty
  end

  it "says what does it, what is missing, or why nothing will" do
    Parity::ROWS.each do |row|
      case row.how
      in .done?  then row.by.should_not(be_empty, row.tool)
      in .part?  then {row.by.empty?, row.says.blank?}.should(eq({false, false}), row.tool)
      in .gap?   then {row.by.empty?, row.says.blank?}.should(eq({true, false}), row.tool)
      in .never? then {row.by.empty?, row.says.blank?}.should(eq({true, false}), row.tool)
      end
    end
  end

  # Change these two only with the table: a number that goes down is a gap
  # filled, and one that goes up is a gap somebody chose.
  it "counts the gaps" do
    Parity::ROWS.count(&.how.part?).should eq(Parity::PARTS)
    Parity::ROWS.count(&.how.gap?).should eq(Parity::GAPS)
  end
end
