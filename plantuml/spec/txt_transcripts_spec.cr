require "./spec_helper"
require "./gherkin/shard_transcript"

describe "text art against the recorded utxt pictures" do
  pictures = TxtTranscripts.pictures

  # At 3c5bca03, 213 fences hold box-drawing characters -- 160 pictures and
  # 53 fragments -- and 101 prose lines state a row: 314 in all.
  it "finds the recorded pictures, fragments and rows" do
    pictures.size.should be >= 314
  end

  pictures.each do |pic|
    name = "#{pic.file} T#{pic.label} #{pic.row ? "row" : pic.fragment ? "fragment" : "picture"} #{pic.index} (line #{pic.line})"
    path = (TxtTranscripts::DIR / pic.file).to_s
    at = pic.line
    it "draws #{name} as the oracle did", file: path, line: at do
      source = pic.source
      unless source
        STDOUT.puts "\npending: #{name} -- its source is not a fence of its transcript"
        pending!("#{name}: its source is not a fence of its transcript")
      end
      if why = TxtTranscripts.differs(pic.file, pic.label)
        STDOUT.puts "\npending: #{name} -- #{why}"
        pending!("#{name}: #{why}")
      end
      diagram = PlantUML.parse(source)
      pages = begin
        PlantUML::Txt.render(diagram)
      rescue e : PlantUML::Txt::NotDrawn
        STDOUT.puts "\npending: #{name} -- #{e.message}"
        pending!("#{name}: #{e.message}")
      end
      if why = TxtTranscripts.compare(pic, pages.first)
        fail "#{name}: #{why}"
      end
    end
  end

  # The control for `compare`'s range rule: a range the output does not
  # reach fails, at either end, rather than being matched against the
  # whole output or a shorter run of it.
  it "refuses a picture range the text art does not reach" do
    got = ["a", "b", "c"]
    pic = TxtTranscripts::Picture.new("x.md", "1", 1, 1, "", ["b", "c"], {2, 3}, false)
    TxtTranscripts.compare(pic, got).should be_nil
    {% for r in [{2, 4}, {4, 5}, {0, 2}, {3, 2}] %}
      TxtTranscripts.compare(pic.copy_with(range: {{r}}), got).should_not be_nil
    {% end %}
  end
end
