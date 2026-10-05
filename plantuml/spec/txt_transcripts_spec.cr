require "./spec_helper"
require "./gherkin/shard_transcript"

describe "text art against the recorded utxt pictures" do
  pictures = TxtTranscripts.pictures

  # At 3c5bca03, 213 fences hold box-drawing characters: 160 pictures and
  # 53 fragments, less any in a transcript with no source fence.
  it "finds the recorded pictures and fragments" do
    pictures.size.should be >= 200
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
      diagram = PlantUML.parse(source)
      pages = begin
        PlantUML::Txt.render(diagram)
      rescue e : PlantUML::Txt::NotDrawn
        STDOUT.puts "\npending: #{name} -- #{e.message}"
        pending!("#{name}: #{e.message}")
      end
      got = pages.first
      if r = pic.range
        got = got[r[0] - 1, r[1] - r[0] + 1]? || got
      end
      why = pic.fragment ? TxtTranscripts.fragment_mismatch(pic.lines, got) : TxtTranscripts.mismatch(pic.lines, got)
      if why
        fail "#{name}: #{why}"
      end
    end
  end
end
