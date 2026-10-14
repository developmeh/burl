# Writes the drawn-share corpus (plan 318, lane-puml-metric 1b):
# every distinct `Given the diagram:` source in features/*.feature, then
# docs/design/sequences/*.puml, one file each under
# spec/fixtures/corpus/, numbered in that order. HAND-RUN, once; the
# corpus is committed and fixed, so the share moves only when the shard
# does. `oracle.sh` (beside it) then records each one's oracle verdict
# in manifest.tsv.
#
#   cd plantuml && crystal run tools/corpus/gen.cr
require "../../spec/gherkin/reader"

root = Path[__DIR__, "..", ".."].normalize
dest = root / "spec" / "fixtures" / "corpus"
Dir.mkdir_p(dest)
Dir.glob((dest / "*.puml").to_s).each { |f| File.delete(f) }

seen = {} of String => String
order = [] of {String, String}
add = ->(source : String, from : String) do
  text = source.ends_with?('\n') ? source : source + "\n"
  unless seen.has_key?(text)
    seen[text] = from
    order << {text, from}
  end
end

Dir.glob((root / "features" / "*.feature").to_s).sort.each do |path|
  Gherkin.read_file(path).scenarios.each do |sc|
    sc.steps.each do |s|
      next unless s.keyword == "Given" && s.text.in?("the diagram", "the diagram:")
      doc = s.docstring || next
      add.call(doc, "features/#{File.basename(path)}:#{s.line}")
    end
  end
end
Dir.glob((root / ".." / "docs" / "design" / "sequences" / "*.puml").to_s).sort.each do |path|
  add.call(File.read(path), "docs/design/sequences/#{File.basename(path)}")
end

File.open(dest / "sources.tsv", "w") do |f|
  f.puts "id\tfrom"
  order.each_with_index do |(text, from), i|
    id = "c#{(i + 1).to_s.rjust(4, '0')}"
    File.write(dest / "#{id}.puml", text)
    f.puts "#{id}\t#{from}"
  end
end
puts "corpus: #{order.size} distinct diagrams written to #{dest}"
