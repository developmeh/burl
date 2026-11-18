require "./attachment_destinations"
require "./wiki_links"

module Burl
  # The move's half of `AttachmentDestinations` (plan 430, S1-1; Paul,
  # 2026-11-18: *"make it a transclusion to the note at that line so the
  # image still renders across"*; mechanics approved by burl-coordinator).
  #
  # A body resolves a destination against its own note's attachments only,
  # so once a file moves to note B, A's `![](shot.png)` names nothing. Each
  # picture in A that named it becomes `![[B::<line>]]`, an embed of the
  # line in B that shows the picture: a card in place when alone on its
  # line, a citation inside a sentence, and in both the card draws B's
  # attachment (plan 188 IMG-2). Each link, a chip, stays a link and is
  # pointed at that line, `[label](burl://note/<B>#<line>)`, as is each
  # reference definition: the author wrote a link, and a chip never drew a
  # picture.
  module AttachmentDestinations
    # What `.transclude` would do to source body: the body after, each line
    # it changed, and each place it could not rewrite safely, in words.
    # `alt` is the first picture's alt text, which a line appended to the
    # target carries.
    record Moved, body : String, edits : Array(Line), missed : Array(String), alt : String

    # `body`'s pictures and links naming `target` among `before`, pointed
    # at line `line` of the note titled `title` (`.embed`) or at `link`.
    # The result is read back by the parser (`.check_moved`), and anything
    # that does not hold is named in `missed`; a caller writes nothing
    # while it has anything in it.
    def self.transclude(body : String, before : Array(Attachment), target : Attachment,
                        title : String, line : String, link : String) : Moved
      found = find(body, before, target)
      edits = found.compact_map do |f|
        node = f.node
        if f.image && node && !f.in_link
          {node[0], node[1], embed(title, line, f.alt)}
        elsif !f.image
          {f.dest[0], f.dest[1], link}
        end
      end
      result = apply(body, edits)
      replaced = found.count { |f| f.image && f.node && !f.in_link }
      Moved.new(result, changed_lines(body, result),
        check_moved(body, result, before, target, link, line, replaced),
        found.find { |f| f.image && f.node && !f.in_link }.try(&.alt) || "")
    end

    # Whether any link or picture in `body` names `target` among
    # `before`, by the parser: located or not. A caller deciding whether
    # there is anything to rewrite asks this, never `.find`, which leaves
    # out a link it cannot locate (that link must refuse, not be skipped).
    def self.names?(body : String, before : Array(Attachment), target : Attachment) : Bool
      nodes(body).any? { |(url, _)| resolve(before, url) == target }
    end

    # The line of markdown `body` that a moved file's embed should point
    # at, by its 0-based number: the first line holding only a picture of
    # `target`, else the first holding a picture of it, else the first
    # naming it at all. nil when none does.
    def self.showing_line(body : String, attachments : Array(Attachment), target : Attachment) : Int32?
      # Only a link or picture the scan located inline, numbered by its own
      # first byte: a reference picture's destination is on its definition
      # line, which draws nothing (burl-support's M2), and a picture inside
      # a link is not one a card can show alone.
      found = find(body, attachments, target).select { |f| f.node && !f.in_link }
      lines = body.split('\n')
      number = ->(f : Found) { body.byte_slice(0, f.node.not_nil![0]).count('\n') }
      alone = found.find do |f|
        node = f.node
        f.image && node && lines[number.call(f)].strip == body.byte_slice(node[0], node[1] - node[0]).strip
      end
      pick = alone || found.find(&.image) || found.first?
      pick.try { |f| number.call(f) }
    end

    # A picture line showing `name`, with `alt`, for appending to a note
    # that has none: its own paragraph, so the embed's card shows it alone.
    def self.picture_line(name : String, alt : String) : String
      "![#{alt.gsub(/[\[\]\n]/, "")}](#{encode(name)})"
    end

    # `![[title::line|alt]]`. The title is only shown, the line id is what
    # resolves (`WikiLinks.split_id`), so a character that would end the
    # embed or start its label is dropped from it.
    def self.embed(title : String, line : String, alt : String) : String
      shown = title.gsub(/[\[\]|\n]/, "").strip
      shown = "note" if shown.empty?
      label = alt.gsub(/[\[\]\n]/, "").strip
      label.empty? ? "![[#{shown}::#{line}]]" : "![[#{shown}::#{line}|#{label}]]"
    end

    # What the parser says the move's rewrite did. Every link or picture
    # read back must be the one read before, in order, except that each
    # picture of `target` the rewrite replaced is gone and each link of it
    # now goes to `link`; and the body must hold `replaced` more embeds of
    # `line` than before.
    private def self.check_moved(body : String, result : String, before : Array(Attachment), target : Attachment,
                                 link : String, line : String, replaced : Int32) : Array(String)
      was = nodes(body)
      expected = [] of {String, Bool}
      missed = [] of String
      dropped = 0
      was.each do |(url, image)|
        if resolve(before, url) == target
          if image && dropped < replaced
            dropped += 1
            next
          end
          if image
            missed << "a picture of #{target.filename.inspect} (#{url.inspect}) cannot become an embed: it is " \
                      "written by reference (![a][r]) or sits inside a link. Write it as a plain " \
                      "![a](#{target.filename}) of its own"
          end
          expected << {link, image}
        else
          expected << {url, image}
        end
      end
      now = nodes(result)
      unless now == expected
        at = (0...{now.size, expected.size}.max).find { |i| now[i]? != expected[i]? } || 0
        missed << "link #{at + 1} (#{was[at]?.try(&.[0]).inspect}) names #{target.filename.inspect} " \
                  "and could not be pointed at the note it moves to"
      end
      embeds = ->(text : String) { WikiLinks.extract(text).count { |r| r.transclude && r.id == line } }
      unless embeds.call(result) == embeds.call(body) + replaced
        missed << "#{replaced} picture(s) of #{target.filename.inspect} could not be written as embeds"
      end
      missed
    end

    # Every link and picture's destination, and whether it is a picture,
    # in document order.
    private def self.nodes(body : String) : Array({String, Bool})
      found = [] of {String, Bool}
      root = CmarkDoc.parse(body)
      begin
        walk(root) do |p, type|
          found << {String.new(Cmark::LibCmark.cmark_node_get_url(p)), type.image?} if type.link? || type.image?
        end
      ensure
        Cmark::LibCmark.cmark_node_free(root)
      end
      found
    end
  end
end
