require "digest/sha256"
require "random/secure"

module BurlMd
  # Reads the `{review}` marks (plan 3233). A mark counts only where cmark
  # reads words: each candidate is swapped for a plain word and the body
  # parsed, so code, comments and link definitions need no rules here.
  module Reviews
    # A computer's name is at most 64 characters, as a sender's name is, so
    # a mark inside a signed section has room for no more than that. Nothing
    # that opens a picture, a link, code, HTML, an entity or an escape, so that
    # a mark taken out of a line does not change how the rest reads.
    MARK = /(?<=[ \t])\{(?:review( stale)?(?: ([0-9a-f]{32}))?|approved on ([^{}\[\]`<>&\\\p{Cc}]{1,64}?) (\d{4}-\d{2}-\d{2}) ([0-9a-f]{32}))\}/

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
      # Stands for a mark in the parse. Random, so no note can hold it,
      # written out or as HTML entities.
      getter word = "zzburlreview#{Random::Secure.hex(8)}n"
      getter words = Set(Int32).new # candidate lines read as words
      getter headings = [] of Heading
      getter blocks = {} of Int32 => Int32         # a marked code block's first line to its last
      getter rows = Set(Int32).new                 # table lines
      getter images = {} of Int32 => Array(String) # a line to its pictures
      getter strays = [] of String                 # pictures on no known line

      # Put before every picture's `![`, as the parser's own line for one is
      # wrong after a hard break and under a link definition. Not before one
      # right after a `<`, which may open CDATA; a picture there has no line.
      def before_pictures(text : String, line : Int32) : String
        text.gsub(/(?<!<)(\\*)!\[/) do |found, m|
          m[1].size.odd? ? found : "#{m[1]}#{word}p#{line}zz!["
        end
      end

      # The line in the picture word that ends the text before *picture*, or
      # nil when no such text is there.
      def picture_line(picture : Doc::NodeP) : Int32?
        before = Doc::Lib.cmark_node_previous(picture)
        return if before.null?
        text = Doc.literal(before) || return
        return unless text.ends_with?("zz")
        at = text.rindex("#{word}p") || return
        text[(at + word.size + 1)...-2].to_i?
      end

      def lines_in(text : String, & : Int32 ->) : Nil
        text.split(word).skip(1).each { |rest| rest.to_i?(strict: false).try { |i| yield i } }
      end
    end

    # The headings by line, so that no mark searches them all.
    private class Index
      getter covering = {} of Int32 => Heading # each heading line to its heading
      getter top = [] of Heading
      getter at = {} of Int32 => Int32 # a top heading's marker line to its place in `top`

      def initialize(headings : Array(Heading))
        headings.each do |heading|
          (heading.first..heading.last).each { |i| covering[i] = heading }
          next unless heading.top
          at[heading.marker] = top.size
          top << heading
        end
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
      index = Index.new(tree.headings)
      real = candidates.select { |i, c| real?(lines, tree, index, i, c) }
      # From the end, because a section's code depends on whether the marks
      # inside it hold, and those are on later lines.
      holds = Set(Int32).new
      real.keys.reverse_each do |i|
        scope, first, last = covered(lines, tree, index, i)
        pictures = tree.strays.dup
        (first..last).each { |j| tree.images[j]?.try { |urls| pictures.concat(urls) } }
        digests = pictures.map { |url| (yield url).as(String | PictureGap) }
        texts = -> { (first..last).map { |j| covered_text(lines[j], real[j]?, j == i, holds.includes?(j)) } }
        review = review(lines[i], texts, i, real[i], scope, first, last, pictures, digests)
        holds << i unless review.state.dead?
        found << review
      end
      found.reverse!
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
      tree = Tree.new
      swapped = lines.map_with_index do |line, i|
        next tree.before_pictures(line, i) unless c = candidates[i]?
        "#{tree.before_pictures(line.byte_slice(0, c.from), i)}#{tree.word}#{i}zz#{line.byte_slice(c.to)}"
      end
      text = Doc.spaced_returns(swapped.join('\n'))
      Doc.with_tree(text) { |root| walk(root, tree) }
      keep_lost_pictures(lines, candidates, text, tree)
      tree
    end

    # The words put in and taken out could change what cmark reads, and a
    # picture that is shown must never go uncounted. So the note is parsed as
    # written too. Unless the two trees have the same shape, no picture's line
    # is taken on trust: each one the note shows counts for every mark.
    private def self.keep_lost_pictures(lines : Array(String), candidates : Hash(Int32, Candidate),
                                        swapped : String, tree : Tree) : Nil
      words = /#{tree.word}(p?)(\d+)zz/
      # The swapped tree's strings with each word turned back.
      restore = ->(text : String) do
        text.gsub(words) do |_, m|
          next "" unless m[1].empty?
          i = m[2].to_i
          c = candidates[i]
          lines[i].byte_slice(c.from, c.to - c.from)
        end
      end
      shown = [] of String
      as_written = [] of String
      Doc.with_tree(Doc.spaced_returns(lines.join('\n'))) do |root|
        shape(root, 0, as_written, shown, ->(text : String) { text })
      end
      as_read = [] of String
      Doc.with_tree(swapped) { |root| shape(root, 0, as_read, [] of String, restore) }
      return if as_read == as_written
      tree.images.clear
      tree.strays.clear
      tree.strays.concat(shown)
    end

    # Every node but text, in order: its depth and type, and a destination or
    # a literal. The pictures' destinations are collected on the way.
    private def self.shape(p : Doc::NodeP, depth : Int32, found : Array(String), pictures : Array(String),
                           restore : String -> String) : Nil
      type = Doc.type(p)
      unless type.text?
        held = if type.link? || type.image?
                 String.new(Doc::Lib.cmark_node_get_url(p))
               else
                 Doc.literal(p) || ""
               end
        pictures << held if type.image?
        found << "#{depth} #{String.new(Doc::Lib.cmark_node_get_type_string(p))} #{restore.call(held)}"
      end
      Doc.children(p) { |c| shape(c, depth + 1, found, pictures, restore) }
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
        marks = [] of Int32
        tree.lines_in(String.new(info).scrub) { |i| marks << i } unless info.null?
        if marks.includes?(first)
          tree.words << first
          tree.blocks[first] = Doc::Lib.cmark_node_get_end_line(p).to_i - 1
        end
      when .image?
        url = String.new(Doc::Lib.cmark_node_get_url(p))
        if line = tree.picture_line(p)
          (tree.images[line] ||= [] of String) << url
        else
          tree.strays << url
        end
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

    private def self.real?(lines : Array(String), tree : Tree, index : Index, i : Int32, c : Candidate) : Bool
      return false unless tree.words.includes?(i)
      return false if tree.rows.includes?(i) || TASK.matches?(lines[i])
      heading = index.covering[i]?
      return !c.closer unless heading
      return false unless i == heading.marker
      !Boards::HEADING_MARK.matches?(lines[i].byte_slice(0, c.from).rstrip)
    end

    private def self.covered(lines : Array(String), tree : Tree, index : Index, i : Int32) : {ReviewScope, Int32, Int32}
      if last = tree.blocks[i]?
        return {ReviewScope::Block, i, trimmed(lines, i, last)}
      end
      place = index.at[i]? || return {ReviewScope::Line, i, i}
      heading = index.top[place]
      after = (place + 1...index.top.size).find { |n| index.top[n].level <= heading.level }
      {ReviewScope::Section, heading.first, trimmed(lines, i, after ? index.top[after].first - 1 : lines.size - 1)}
    end

    # *last*, less the blank lines at the end, never before *first*.
    private def self.trimmed(lines : Array(String), first : Int32, last : Int32) : Int32
      last = Math.min(last, lines.size - 1)
      while last > first && lines[last].scrub.blank?
        last -= 1
      end
      last
    end

    private def self.review(line : String, texts : -> Array(String), i : Int32, c : Candidate, scope : ReviewScope,
                            first : Int32, last : Int32, pictures : Array(String),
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
                fingerprint = fingerprint(scope, texts.call, digests.map(&.as(String)))
                code && code != fingerprint ? ReviewState::Dead : holding(word)
              end
      from = line.byte_slice(0, c.from).size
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

    # What a live mark inside what is covered reads as, to the fingerprint.
    INNER = "{review}"

    # A covered line as the fingerprint takes it: without the hidden id of a
    # link between notes, or trailing spaces. An embed's id stays, as it names
    # the line that is shown. The review's *own* mark is left out. An inner one
    # that holds is what burl rewrites, so it reads as INNER whatever it says:
    # adding one is a change, signing one is not. A dead one is text.
    private def self.covered_text(line : String, mark : Candidate?, own : Bool, holds : Bool) : String
      if mark && (own || holds)
        before = line.byte_slice(0, mark.from).rstrip
        before += " #{INNER}" unless own
        line = before + line.byte_slice(mark.to)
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
    # header naming the scope and counting both parts, the lines, and each
    # picture's SHA-256. The counts keep a line from reading as a digest.
    # Changing any of it kills every sign-off already written.
    def self.fingerprint(scope : ReviewScope, lines : Array(String), digests : Array(String)) : String
      text = String.build do |io|
        io << "burl-review-1\n" << scope.to_s.downcase << ' ' << lines.size << ' ' << digests.size << '\n'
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
