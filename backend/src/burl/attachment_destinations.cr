require "uri"
require "./cmark_doc"
require "./attachment"

module Burl
  # Which attachment of a note a markdown destination names, and the
  # rewrite of every destination naming one when it is renamed (plan 430,
  # S1-1; Paul, 2026-11-18: *"Rewrite the references"*).
  #
  # The resolution rule is the app's (`Burl::UI::AttachmentRefs`, whose
  # header has the reasoning), moved here so a backend rewrite and the
  # renderer cannot disagree about what a destination names: the UI's
  # `.resolve` calls this one. The order is the destination matched
  # exactly, then its basename, then the two case-insensitively, after
  # percent-escapes are decoded; a scheme or a leading `/` is never an
  # attachment.
  module AttachmentDestinations
    # Whether `url` is something a note resolves against its attachments.
    def self.attachment_reference?(url : String) : Bool
      return false if url.empty?
      return false if url.starts_with?('/')
      return false if url.matches?(/\A[a-zA-Z][a-zA-Z0-9+.\-]*:/)
      true
    end

    # The attachment `url` names among `attachments`, or nil.
    def self.resolve(attachments : Array(Attachment), url : String) : Attachment?
      return nil unless attachment_reference?(url)
      name = decode(url)
      base = name.includes?('/') ? name.split('/').last : name
      return nil if base.empty?
      attachments.find { |a| a.filename == name } ||
        attachments.find { |a| a.filename == base } ||
        attachments.find { |a| a.filename.compare(base, case_insensitive: true).zero? }
    end

    # `URI.decode`, keeping a lone `%` as written: a filename may hold one.
    def self.decode(url : String) : String
      URI.decode(url)
    rescue
      url
    end

    # One line a rewrite changed: its 0-based number, and its text before
    # and after.
    record Line, number : Int32, before : String, after : String

    # What `.rewrite` would do to one body: the body after, each line it
    # changed, and each reference it found naming the file and could not
    # rewrite, in words.
    record Rewrite, body : String, edits : Array(Line), missed : Array(String)

    # Every destination in markdown `body` that resolves to `target` among
    # `before` (the note's attachments now), pointed at `name` instead.
    #
    # Only the destination's characters change. A destination written as
    # a path keeps its folder and gets the new basename, `img/shot.png`
    # becoming `img/beach.png`, which resolves by basename as it did. An
    # inline link or image is found by the parser's own position for it,
    # so a `![](shot.png)` inside a code span, which is not a link, is
    # left alone. A reference link's destination is on its `[label]:`
    # definition line, which the parser gives no position for, so those
    # are found by line, outside code blocks.
    #
    # The result is checked by parsing it again, link by link (`.check`),
    # and anything that does not hold is named in `missed`. A caller
    # writes nothing while `missed` has anything in it: the rename is
    # refused rather than guessed at (burl-support's F4).
    def self.rewrite(body : String, before : Array(Attachment), target : Attachment, name : String) : Rewrite
      renamed = Attachment.new(target.kind, target.note_id, name, target.mime, target.size, target.created_at,
        target.file_id, target.shortcut_id, target.external_path, target.presence)
      after = before.map { |a| a == target ? renamed : a }
      lines = body.split('\n')
      starts = line_starts(lines)
      edits = [] of {Int32, Int32, String}
      reference_urls = Set(String).new
      # Lines a definition cannot be on: code and html, and a paragraph's
      # text, which a definition cannot interrupt (burl-support's F5).
      # Definitions CAN open a paragraph, and the parser counts the lines
      # it took them from in the paragraph's range, so within a paragraph
      # only the run of definition lines at its top is let through.
      no_definition = Set(Int32).new
      root = CmarkDoc.parse(body)
      begin
        walk(root) do |p, type|
          if type.code_block? || type.html_block? || type.paragraph?
            first = Cmark::LibCmark.cmark_node_get_start_line(p) - 1
            last = Cmark::LibCmark.cmark_node_get_end_line(p) - 1
            opening = type.paragraph?
            (first..last).each do |i|
              opening &&= DEFINITION.matches?(lines[i])
              no_definition << i unless opening
            end
            next
          end
          next unless type.link? || type.image?
          url = String.new(Cmark::LibCmark.cmark_node_get_url(p))
          next unless resolve(before, url) == target
          first = Cmark::LibCmark.cmark_node_get_start_line(p) - 1
          from = node_start(body, lines, starts, first, Cmark::LibCmark.cmark_node_get_start_column(p) - 1)
          # Bounded by the body's end, not the parser's end line, which
          # is not to be trusted for a link that spans lines: the scan stops
          # at the destination's own `)`, and `.check` reads it back. (Its
          # start line is not to be trusted either: a label over two lines
          # starts on the second, so that link lands in `missed`.)
          if span = inline_destination(body, from, body.bytesize - 1)
            edits << {span[0], span[1], written(body.byte_slice(span[0], span[1] - span[0]), url, name)}
          else
            reference_urls << url
          end
        end
      ensure
        Cmark::LibCmark.cmark_node_free(root)
      end
      unless reference_urls.empty?
        lines.each_with_index do |line, i|
          next if no_definition.includes?(i)
          next unless m = DEFINITION.match(line)
          raw = m["dest"]
          next unless reference_urls.includes?(unescape(raw))
          from = starts[i] + m.byte_begin(1)
          edits << {from, from + raw.bytesize, written(raw, unescape(raw), name)}
        end
      end
      result = apply(body, edits)
      changed = [] of Line
      result.split('\n').each_with_index do |line, i|
        changed << Line.new(i, lines[i], line) unless line == lines[i]
      end
      Rewrite.new(result, changed, check(body, result, before, after, target, renamed))
    end

    # A `[label]: destination` definition, after any block quote or list
    # markers. The parser has already said a reference link resolves to
    # the file; this only finds where its destination is written.
    DEFINITION = /\A(?:\s*>)*(?:\s*(?:[-*+]|\d+[.)])\s)?\s{0,3}\[(?:[^\]\\]|\\.)+\]:[ \t]*(?<dest><[^<>\n]*>|\S+)/

    # The byte offset each line starts at.
    private def self.line_starts(lines : Array(String)) : Array(Int32)
      at = 0
      lines.map do |line|
        start = at
        at += line.bytesize + 1
        start
      end
    end

    # Every node under `p`, in document order, with its core type.
    private def self.walk(p : Cmark::LibCmark::CmarkNode*, &block : Cmark::LibCmark::CmarkNode*, Cmark::NodeType ->) : Nil
      yield p, CmarkDoc.core_type(p)
      child = Cmark::LibCmark.cmark_node_first_child(p)
      until child.null?
        walk(child, &block)
        child = Cmark::LibCmark.cmark_node_next(child)
      end
    end

    # The byte offset of a link node's `[` or `!`, from the parser's line
    # and column. A paragraph strips a continuation line's indentation and
    # counts the column from there (burl-support's F2), so when the byte
    # at the column is not a link's first, the column is tried again past
    # the line's leading whitespace. A wrong guess still cannot write a
    # wrong edit: `.check` reads every link back.
    private def self.node_start(body : String, lines : Array(String), starts : Array(Int32),
                                line : Int32, column : Int32) : Int32
      bytes = body.to_slice
      at = starts[line] + column
      return at if at < bytes.size && (bytes[at] == '['.ord || bytes[at] == '!'.ord)
      indent = lines[line].size - lines[line].lstrip(" \t").size
      starts[line] + column + indent
    end

    # The index past the code span opening at `i`, a run of backticks, or
    # past the run alone when no run of the same length closes it, as
    # CommonMark reads one: a `]` inside a code span does not close a
    # link's label (burl-support's F1).
    private def self.past_code_span(bytes : Bytes, i : Int32, to : Int32) : Int32
      n = 0
      while i + n <= to && bytes[i + n] == '`'.ord
        n += 1
      end
      j = i + n
      while j <= to
        if bytes[j] == '`'.ord
          run = 0
          while j + run <= to && bytes[j + run] == '`'.ord
            run += 1
          end
          return j + run if run == n
          j += run
        else
          j += 1
        end
      end
      i + n
    end

    # The byte range of an inline link's destination, given the node's
    # start `from` (its `[` or `!`) and the end of its last line, `to`, or
    # nil for a reference link, which has no `(`.
    private def self.inline_destination(body : String, from : Int32, to : Int32) : {Int32, Int32}?
      bytes = body.to_slice
      i = from
      i += 1 if bytes[i] == '!'.ord
      return nil unless bytes[i] == '['.ord
      depth = 0
      while i <= to
        c = bytes[i]
        if c == '\\'.ord
          i += 2
          next
        end
        if c == '`'.ord
          i = past_code_span(bytes, i, to)
          next
        end
        depth += 1 if c == '['.ord
        depth -= 1 if c == ']'.ord
        break if depth == 0
        i += 1
      end
      i += 1
      return nil unless i <= to && bytes[i] == '('.ord
      i += 1
      while i <= to && (bytes[i] == ' '.ord || bytes[i] == '\t'.ord || bytes[i] == '\n'.ord)
        i += 1
      end
      start = i
      if i <= to && bytes[i] == '<'.ord
        while i <= to && bytes[i] != '>'.ord
          i += 1
        end
        return {start, i + 1}
      end
      parens = 0
      while i <= to
        c = bytes[i]
        if c == '\\'.ord
          i += 2
          next
        end
        break if c <= ' '.ord
        if c == '('.ord
          parens += 1
        elsif c == ')'.ord
          break if parens == 0
          parens -= 1
        end
        i += 1
      end
      {start, i}
    end

    # A destination's raw text as the parser reads it: `<...>` unwrapped
    # and backslash escapes undone.
    private def self.unescape(raw : String) : String
      raw = raw[1...-1] if raw.starts_with?('<') && raw.ends_with?('>')
      raw.gsub(/\\([!-\/:-@\[-`{-~])/, "\\1")
    end

    # The new destination for `raw`, which reads as `url`: its folder kept
    # and its last segment replaced by `name`, written so it parses and
    # decodes back to exactly that.
    private def self.written(raw : String, url : String, name : String) : String
      decoded = decode(url)
      folder = decoded.includes?('/') ? decoded[0..decoded.rindex!('/')] : ""
      target = folder + name
      if raw.starts_with?('<') && !target.matches?(/[<>\n\\]/)
        "<#{target}>"
      else
        encode(target)
      end
    end

    # `target` with every character that would end a destination, start an
    # escape or a percent-escape, percent-encoded.
    private def self.encode(target : String) : String
      String.build do |io|
        target.each_char do |c|
          if c.ord <= 0x20 || c.ord == 0x7f || "()<>\\%".includes?(c)
            c.to_s.to_slice.each { |b| io << '%' << b.to_s(16, upcase: true).rjust(2, '0') }
          else
            io << c
          end
        end
      end
    end

    private def self.apply(body : String, edits : Array({Int32, Int32, String})) : String
      return body if edits.empty?
      bytes = body.to_slice
      String.build do |io|
        at = 0
        edits.uniq!.sort_by!(&.[0]).each do |(from, to, text)|
          next if from < at
          io.write(bytes[at, from - at])
          io << text
          at = to
        end
        io.write(bytes[at, bytes.size - at])
      end
    end

    # What the parser says the rewrite did, link by link, in document
    # order (burl-support's F3: a count let a miss and a new match cancel
    # out). A link that named `target` must name `renamed` after; any
    # other link must keep its destination exactly, and must not come to
    # name `renamed`. Each that does not is one sentence.
    private def self.check(body : String, result : String, before : Array(Attachment), after : Array(Attachment),
                           target : Attachment, renamed : Attachment) : Array(String)
      was = urls(body)
      now = urls(result)
      return ["the rewrite changed how many links the body has (#{was.size} to #{now.size})"] unless was.size == now.size
      missed = [] of String
      was.zip(now).each_with_index do |(old, new), i|
        if resolve(before, old) == target
          next if resolve(after, new) == renamed
          missed << "link #{i + 1} (#{old.inspect}) names #{target.filename.inspect} and could not be rewritten"
        elsif old != new
          missed << "link #{i + 1}'s destination would change from #{old.inspect} to #{new.inspect}"
        elsif resolve(after, new) == renamed
          missed << "link #{i + 1} (#{old.inspect}) does not name #{target.filename.inspect} now, " \
                    "and would name it as #{renamed.filename.inspect}"
        end
      end
      missed
    end

    private def self.urls(body : String) : Array(String)
      found = [] of String
      root = CmarkDoc.parse(body)
      begin
        walk(root) do |p, type|
          found << String.new(Cmark::LibCmark.cmark_node_get_url(p)) if type.link? || type.image?
        end
      ensure
        Cmark::LibCmark.cmark_node_free(root)
      end
      found
    end
  end
end
