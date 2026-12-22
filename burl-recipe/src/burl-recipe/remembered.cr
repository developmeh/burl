require "./query"

module BurlRecipe
  # What a step's quote remembers of the things it found (epic RECIPES 2,
  # slice 3, note 2892; SPEC 2), as text: their line ids after its words,
  # `h2[Costs] > table::<table>::<heading>`, which the editor hides. The
  # headings' are last, one for each name the quote has, in its order, so the
  # one id of `table named "Filed calls::<id>"` is its heading's.
  module Remembered
    SEPARATOR = "::"
    IDS       = /(?:::[0-9a-f]{32})+\z/i

    # `quote`'s words, and the ids after them.
    def self.split(quote : String) : {String, Array(String)}
      m = IDS.match(quote) || return {quote, [] of String}
      {quote[0, m.begin], m[0].split(SEPARATOR).reject(&.empty?)}
    end

    # A quote's token with its words alone as its text, and its ids beside
    # them. It spans the whole quote still.
    def self.read(token : Token) : Token
      return token unless token.kind.quoted?
      words, ids = split(token.text)
      ids.empty? ? token : token.copy_with(text: words, ids: ids)
    end

    def self.write(words : String, things : Array(String), headings : Array(String)) : String
      ([words] + things + headings).join(SEPARATOR)
    end

    # The headings `query` names, when it remembers: each part but its last
    # is a heading named in full, and its last is one too, or a type or a
    # language to look for under them. Nil for a query that looks afresh each
    # time, and for one that does not read.
    def self.names(query : String) : Array(Query::Part)?
      return nil unless Braces.of(query).empty?
      parts = Query.read(Filled.typed(query)).as?(Array(Query::Part)) || return nil
      headings = parts.select { |part| heading?(part) }
      return nil if headings.empty? || !headings.all? { |part| named?(part) }
      last = parts.last
      return nil if !heading?(last) && last.pattern && !(last.type == "code" && named?(last))
      headings
    end

    # `query` with `names` in place of the headings it names, in order, or
    # nil when a query cannot hold one of them.
    def self.renamed(query : String, names : Array(String)) : String?
      parts = Query.read(Filled.typed(query)).as?(Array(Query::Part)) || return nil
      return nil unless parts.count { |part| heading?(part) } == names.size && names.all? { |name| sayable?(name) }
      left = names.dup
      say(parts.map { |part| heading?(part) ? part.copy_with(pattern: Filled.typed(left.shift)) : part })
    end

    # `query` for what is directly under the heading `name` of `level` too.
    def self.under(query : String, level : Int32, name : String) : String?
      sayable?(name) ? "h#{level}[#{name}] > #{query}" : nil
    end

    private def self.heading?(part : Query::Part) : Bool
      Places::HEADINGS.includes?(part.type)
    end

    private def self.named?(part : Query::Part) : Bool
      part.pattern.try { |pattern| !pattern.text.matches?(/[*?]/) } || false
    end

    private def self.say(parts : Array(Query::Part)) : String
      String.build do |io|
        parts.each_with_index do |part, k|
          io << (part.direct ? " > " : " ") unless k.zero?
          io << part.type
          part.pattern.try { |pattern| io << '[' << pattern.text << ']' }
        end
      end
    end

    # Whether a name in brackets is read back as that name: no `*` or `?`,
    # which match, no quote or braces, no link, and its brackets in pairs.
    private def self.sayable?(name : String) : Bool
      return false if name.blank? || name.matches?(/["{}*?]|\[\[/)
      depth = 0
      name.each_char do |c|
        depth += 1 if c == '['
        depth -= 1 if c == ']'
        return false if depth < 0
      end
      depth.zero?
    end
  end
end
