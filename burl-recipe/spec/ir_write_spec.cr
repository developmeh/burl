require "json"
require "./grammar_spec"

# The IR a person can read (REVIEW 3150). The parsed form's columns are
# characters from the start of the line, so each token's text stands
# between its two columns, wide characters included.

# The parsed form of `lines`, read as a note or as a fence's steps.
private def parsed_of(lines : Array(String)) : {JSON::Any, BurlRecipe::NoteModule}
  mod = if BurlRecipe::Parser.header_of(lines.first.strip)
          BurlRecipe::Parser.note(lines.join('\n'))
        else
          BurlRecipe::Parser.fence(lines, 1)
        end
  text = String.build { |io| BurlRecipe::IrWrite.parsed(io, mod, 7_i64, "A note") }
  {JSON.parse(text), mod}
end

# Every token and name of every step, with its note line.
private def tokens_of(ir : JSON::Any) : Array({Int32, JSON::Any})
  ir["blocks"].as_a.flat_map do |block|
    block["lines"].as_a.flat_map do |line|
      step = line["step"]?
      next [] of {Int32, JSON::Any} unless step
      found = step["tokens"].as_a + step["names"].as_a
      found.map { |token| {step["line"].as_i, token} }
    end
  end
end

private def misplaced(lines : Array(String), ir : JSON::Any) : Array(String)
  tokens_of(ir).compact_map do |line, token|
    next if token["kind"].as_s == "block"
    start, stop = token["start"].as_i, token["stop"].as_i
    held = lines[line - 1][start...stop]
    held.includes?(token["text"].as_s) ? nil : "line #{line}: #{token["text"]} is not at #{start}...#{stop}: #{held}"
  end
end

describe BurlRecipe::IrWrite do
  it "says its version, its form and the note" do
    ir, _ = parsed_of(["Recipe: r", "  Count t as n"])
    ir["ir"].as_i.should eq 1
    ir["form"].as_s.should eq "parsed"
    ir["note"].should eq JSON.parse(%({"id": 7, "title": "A note"}))
  end

  (recipe_blocks(GUIDE) + recipe_blocks(ADR_0064)).each_with_index do |(start, lines), i|
    it "writes example #{i} (line #{start}) with each token at its columns" do
      ir, mod = parsed_of(lines)
      misplaced(lines, ir).should eq [] of String
      ir["blocks"].as_a.size.should eq mod.blocks.size
      String.build { |io| BurlRecipe::IrText.parsed(io, mod) }.should_not be_empty
    end
  end

  it "counts characters, not bytes or cells" do
    lines = ["Recipe: Café 日本", %(  Add text "🎉 表 ok" to [[Café ☕]])]
    ir, _ = parsed_of(lines)
    misplaced(lines, ir).should eq [] of String
    columns = tokens_of(ir).map { |_, token| {token["text"].as_s, token["start"].as_i, token["stop"].as_i} }
    columns.should eq [{"Add", 2, 5}, {"text", 6, 10}, {"🎉 表 ok", 11, 19}, {"to", 20, 22}, {"[[Café ☕]]", 23, 33}]
  end

  it "writes the text form with each value marked and each name after an arrow" do
    mod = BurlRecipe::Parser.note(%(Recipe: File them\n  Tasks of [[Inbox]] with project "office" as t))
    String.build { |io| BurlRecipe::IrText.parsed(io, mod) }.should eq(
      %(recipe "File them"\n  2  Tasks of <[[Inbox]]> with project <"office">  -> t\n))
  end
end
