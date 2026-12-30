# The recipes guide's blocks, each by its first line: the text a `guide`
# section of a case stands for. A first line the guide shows twice is told
# apart by ` #2`.
module RulesGuide
  PATH = File.join(__DIR__, "..", "..", "docs", "guide", "recipes.md")

  def self.blocks : Hash(String, String)
    found = [] of Array(String)
    current = [] of String
    File.read_lines(PATH).each do |line|
      if line.starts_with?("    ") || (!current.empty? && line.strip.empty?)
        current << (line.strip.empty? ? "" : line[4..])
      elsif !current.empty?
        found << current
        current = [] of String
      end
    end
    found << current unless current.empty?
    seen = Hash(String, Int32).new(0)
    out = {} of String => String
    found.each do |lines|
      first = lines.first
      next unless first.starts_with?("Recipe: ") || first.starts_with?("Verb: ")
      n = (seen[first] += 1)
      out[n == 1 ? first : "#{first} ##{n}"] = lines.join('\n').rstrip
    end
    out
  end
end
