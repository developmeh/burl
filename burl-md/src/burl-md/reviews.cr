require "digest/sha256"

module BurlMd
  # Reads the `{review}` marks (plan 3233). A mark counts only where cmark
  # reads words: each candidate is swapped for a plain word and the body
  # parsed, so code, comments and link definitions need no rules here.
  module Reviews
    MARK = /(?<=[ \t])\{(?:review( stale)?(?: ([0-9a-f]{32}))?|approved on ([^{}\p{Cc}]+?) (\d{4}-\d{2}-\d{2}) ([0-9a-f]{32}))\}/

    # A mark ending its line, and one before a heading's closing `##`.
    AT_END        = /#{MARK}\z/
    BEFORE_CLOSER = /#{MARK}(?=[ \t]+#+\z)/

    TASK = /\A[ \t>]*(?:[-+*]|\d{1,9}[.)])[ \t]+\[[ xX]\](?:[ \t]|\z)/

    private record Candidate, match : Regex::MatchData, closer : Bool do
      def from : Int32
        match.byte_begin(0)
      end

      def to : Int32
        match.byte_end(0)
      end
    end

    private record Heading, first : Int32, marker : Int32, last : Int32, level : Int32, top : Bool

    # What one parse says about the body.
    private class Tree
      # A word the body does not hold, which stands for a mark in the parse.
      getter word : String
      getter words = Set(Int32).new # candidate lines read as words
      getter headings = [] of Heading
      getter blocks = {} of Int32 => Int32 # a marked code block's first line to its last
      getter rows = Set(Int32).new         # table lines
      getter images = [] of {Int32, String}

      def initialize(@word)
      end

      # The candidate line *text* names, if it holds the word.
      def line_in(text : String) : Int32?
        at = text.index(word) || return nil
        text[(at + word.size)..].to_i?(strict: false)
      end

      def lines_in(text : String, & : Int32 ->) : Nil
        text.split(word).skip(1).each { |rest| rest.to_i?(strict: false).try { |i| yield i } }
      end
    end

    # *line* without a mark that ends it, and the spaces before the mark.
    def self.unmarked(line : String) : String
      m = AT_END.match(line.rstrip) || return line
      line.byte_slice(0, m.byte_begin(0)).rstrip
    end

    def self.read(body : String, & : String -> String | PictureGap) : Array(Review)
      found = [] of Review
      return found unless body.includes?("{review") || body.includes?("{approved ")
      lines = body.split('\n')
      candidates = candidates(lines)
      return found if candidates.empty?
      tree = parse(lines, candidates)
      real = candidates.select { |i, c| real?(lines, tree, i, c) }
      real.each do |i, candidate|
        scope, first, last = covered(lines, tree, i)
        pictures = tree.images.compact_map { |(at, url)| url if first <= at <= last }
        digests = pictures.map { |url| (yield url).as(String | PictureGap) }
        found << review(lines, real, i, candidate, scope, first, last, pictures, digests)
      end
      found
    end

    private def self.candidates(lines : Array(String)) : Hash(Int32, Candidate)
      found = {} of Int32 => Candidate
      lines.each_with_index do |line, i|
        next unless line.includes?('{') && line.valid_encoding?
        text = line.rstrip
        if m = AT_END.match(text)
          found[i] = Candidate.new(m, false)
        elsif m = BEFORE_CLOSER.match(text)
          found[i] = Candidate.new(m, true)
        end
      end
      found
    end

    private def self.parse(lines : Array(String), candidates : Hash(Int32, Candidate)) : Tree
      word = "zzburlreview"
      while lines.any?(&.includes?(word))
        word += "q"
      end
      swapped = lines.map_with_index do |line, i|
        next line unless c = candidates[i]?
        "#{line.byte_slice(0, c.from)}#{word}#{i}zz#{line.byte_slice(c.to)}"
      end
      tree = Tree.new(word)
      Doc.with_tree(Doc.spaced_returns(swapped.join('\n'))) { |root| walk(root, tree) }
      tree
    end

    private def self.walk(p : Doc::NodeP, tree : Tree) : Nil
      case Doc.type(p)
      when .text?
        Doc.literal(p).try { |text| tree.lines_in(text) { |i| tree.words << i } }
      when .heading?
        tree.headings << heading(p)
      when .code_block?
        first = Doc.line(p)
        info = Doc::Lib.cmark_node_get_fence_info(p)
        if !info.null? && tree.line_in(String.new(info).scrub) == first
          tree.words << first
          tree.blocks[first] = Doc::Lib.cmark_node_get_end_line(p).to_i - 1
        end
      when .image?
        url = String.new(Doc::Lib.cmark_node_get_url(p))
        tree.images << {Doc.line(p), url}
      else
        if String.new(Doc::Lib.cmark_node_get_type_string(p)) == "table"
          (Doc.line(p)..Doc::Lib.cmark_node_get_end_line(p).to_i - 1).each { |i| tree.rows << i }
        end
      end
      Doc.children(p) { |c| walk(c, tree) }
    end

    private def self.heading(p : Doc::NodeP) : Heading
      breaks = 0
      Doc.children(p) { |c| breaks += 1 if Doc.type(c).softbreak? || Doc.type(c).linebreak? }
      first = Doc.line(p)
      Heading.new(first, first + breaks, Doc::Lib.cmark_node_get_end_line(p).to_i - 1,
        Doc::Lib.cmark_node_get_heading_level(p).to_i,
        Doc.type(Doc::Lib.cmark_node_parent(p)).document?)
    end

    private def self.real?(lines : Array(String), tree : Tree, i : Int32, c : Candidate) : Bool
      return false unless tree.words.includes?(i)
      return false if tree.rows.includes?(i) || TASK.matches?(lines[i])
      heading = tree.headings.find { |h| h.first <= i <= h.last }
      return !c.closer unless heading
      return false unless i == heading.marker
      !Boards::HEADING_MARK.matches?(lines[i].byte_slice(0, c.from).rstrip)
    end

    private def self.covered(lines : Array(String), tree : Tree, i : Int32) : {ReviewScope, Int32, Int32}
      if last = tree.blocks[i]?
        return {ReviewScope::Block, i, trimmed(lines, i, last)}
      end
      heading = tree.headings.find { |h| h.marker == i && h.top }
      return {ReviewScope::Line, i, i} unless heading
      after = tree.headings.find { |h| h.top && h.first > i && h.level <= heading.level }
      {ReviewScope::Section, heading.first, trimmed(lines, i, after ? after.first - 1 : lines.size - 1)}
    end

    # *last*, less the blank lines at the end, never before *first*.
    private def self.trimmed(lines : Array(String), first : Int32, last : Int32) : Int32
      last = Math.min(last, lines.size - 1)
      while last > first && lines[last].scrub.blank?
        last -= 1
      end
      last
    end

    private def self.review(lines : Array(String), real : Hash(Int32, Candidate), i : Int32, c : Candidate,
                            scope : ReviewScope, first : Int32, last : Int32, pictures : Array(String),
                            digests : Array(String | PictureGap)) : Review
      m = c.match
      word = m[5]? ? ReviewWord::Approved : m[1]? ? ReviewWord::Stale : ReviewWord::Requested
      code = m[5]? || m[2]?
      fingerprint = nil
      state = if digests.includes?(PictureGap::NotHeld)
                code ? ReviewState::Dead : ReviewState::Unreviewable
              elsif digests.includes?(PictureGap::NotHere)
                ReviewState::Unchecked
              else
                fingerprint = fingerprint((first..last).map { |j| covered_text(lines[j], real[j]?) },
                  digests.map(&.as(String)))
                code && code != fingerprint ? ReviewState::Dead : holding(word)
              end
      from = lines[i].byte_slice(0, c.from).size
      Review.new(i, first, last, scope, word, state, code, m[3]?, m[4]?, from, from + m[0].size,
        fingerprint, pictures)
    end

    private def self.holding(word : ReviewWord) : ReviewState
      case word
      in .requested? then ReviewState::Waiting
      in .stale?     then ReviewState::Stale
      in .approved?  then ReviewState::Signed
      end
    end

    # A covered line as the fingerprint takes it: without its mark, the
    # hidden id of a link between notes, or trailing spaces. An embed's id
    # stays, as it names the line that is shown.
    private def self.covered_text(line : String, mark : Candidate?) : String
      if mark
        line = line.byte_slice(0, mark.from).rstrip + line.byte_slice(mark.to)
      end
      if line.includes?(WikiLinks::ID_SEPARATOR) && line.valid_encoding?
        chars = line.chars
        # From the end, so the earlier offsets stay.
        WikiLinks.extract(line).reverse_each do |ref|
          chars.delete_at(ref.id_at, ref.id_size) if ref.bound? && !ref.transclude
        end
        line = chars.join
      end
      line.rstrip
    end

    # The stored format: the first 32 hex characters of SHA-256 over a
    # header counting both parts, the lines, and each picture's SHA-256.
    # The counts keep a line from reading as a digest. Changing any of it
    # kills every sign-off already written.
    def self.fingerprint(lines : Array(String), digests : Array(String)) : String
      text = String.build do |io|
        io << "burl-review-1\n" << lines.size << ' ' << digests.size << '\n'
        lines.join(io, '\n')
        digests.each { |d| io << '\n' << d }
      end
      Digest::SHA256.hexdigest(text)[0, 32]
    end
  end

  # Every `{review}` mark in *body*, in document order. The block answers
  # for each picture on the covered lines, by its destination as written:
  # the SHA-256 of its bytes in hex, or why there is none.
  def self.reviews(body : String, & : String -> String | PictureGap) : Array(Review)
    Reviews.read(body) { |url| yield url }
  end
end
