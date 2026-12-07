require "../plantuml"
require "./render"
require "./pdf"
require "./png"
require "./source_text"
require "./description"
require "./state"
require "./activity"
require "./class_diagram"

module PlantUML
  # The `plantuml` command line (plan 318, slice 7): PlantUML's own
  # flags, file naming and exit codes, measured against the 1.2026.3
  # binary on 2026-10-05 (`formal-spec/09-errors-and-refusal.md`, T143).
  #
  # - `-pipe` reads stdin and writes stdout: page 1 of each block, the
  #   blocks back to back; a source with no complete block is one
  #   diagram, framed or not. Empty stdin, or only whitespace, exits 50.
  # - Otherwise each file argument writes `<name>.svg`, then
  #   `<name>_001.svg` and on, one per page of each block in turn, beside
  #   the file or in `-o DIR` (relative to the file's own directory). A
  #   file with no complete `@startuml` ... `@enduml` block writes nothing
  #   and exits 100. Text outside the blocks is ignored, as the oracle
  #   ignores it.
  # - `-tutxt` is the classic text art, one page whatever the `newpage`s
  #   (`Txt.render`); file mode still writes a file per page, each the
  #   whole of it, as the oracle does.
  # - A refused diagram exits 200 (Paul: "An error SVG + exit 200"): an
  #   SVG naming the construct and its line, or under `-tutxt` the same
  #   as plain text (Paul: "Refusal text + exit 200"). stderr carries the
  #   oracle's lines with burl's words: `ERROR`, the line counted from 0
  #   at the block's `@startuml`, the reason (pipe); `Error line N in
  #   file: <path>` (file).
  # - `-tpng`, and no `-t` at all (the oracle's default), draw PNG
  #   (plan 318 slice 10): the canvas minus one each way, the block's text
  #   in an `iTXt plantuml` chunk as the oracle writes it, and a refusal
  #   as the refusal picture, exit 200, as in SVG.
  # - `-syntax` reads stdin only, as the oracle does with a file argument
  #   too: `SEQUENCE` and the participant count, or `ERROR`, per block.
  # - Flags the oracle does not know are ignored, as it ignores them.
  module CLI
    START = /\A[@\\]start/
    END   = /\A[@\\]end/

    # A line as file mode reads it for `@start...` and `@end...`: without
    # the whitespace and the U+FEFFs around it. A file saved with a BOM
    # starts `<FEFF>@startuml`, and 1.2026.3 draws it in file mode, as it
    # does two BOMs, a BOM before `@enduml` or before a second block, and
    # a BOM with spaces on either side of it (measured 2026-10-11). Pipe
    # mode is not this lenient and keeps `strip` (see `blocks`).
    def self.bare(line : String) : String
      line.strip { |c| c.whitespace? || c == '\u{FEFF}' }
    end

    # One block of a source: its text, `@startuml` to `@enduml`, and the
    # 0-based line of the source its `@startuml` is on.
    # `framed` is false for a source with no `@startuml` at all, which the
    # oracle reads as if one stood before its first line: its lines are
    # numbered from 1 there, not from 0 (burl-ff, 2026-10-05: `no blocks
    # here` is `ERROR` / `1`; measured on line 2 and 3 alike).
    record Block, text : String, offset : Int32, framed : Bool = true, raw : String? = nil

    # A source with no complete block, as one block.
    def self.whole(source : String) : Block
      Block.new(wrapped(source), 0, PlantUML.source_lines(source).any? { |l| START.matches?(l.strip) })
    end

    # The line stderr names in pipe mode: counted from the block's
    # `@startuml` as 0, or from 1 in an unframed source.
    def self.pipe_line(b : Block, r : Refusal) : Int32
      line = r.line || 1
      b.framed ? line - 1 : line
    end

    # What a refused block reports: the construct, its line within the
    # block (1-based, `@startuml` being 1), and the reason in words.
    record Refusal, construct : String, line : Int32?, reason : String

    class Options
      property format = "png"
      property? pipe = false
      property? syntax = false
      property? version = false
      property out_dir : String? = nil
      property files = [] of String
    end

    def self.run(args : Array(String), stdin : IO, stdout : IO, stderr : IO) : Int32
      opts = options(args)
      if opts.version?
        stdout.puts "burl plantuml #{VERSION} (a PlantUML sequence-diagram replacement; https://sr.ht/~ninjapanzer/burl)"
        return 0
      end
      return syntax(read(stdin), stdout) if opts.syntax?
      unless opts.format.in?("svg", "utxt", "pdf", "png")
        stderr.puts "burl's plantuml does not draw #{opts.format.upcase} yet: use -tpng, -tsvg, -tutxt or -tpdf"
        return 1
      end
      return pipe(read(stdin), opts.format, stdout, stderr) if opts.pipe?
      if opts.files.empty?
        stderr.puts "usage: plantuml [-tpng|-tsvg|-tutxt|-tpdf] [-o DIR] FILE... | -pipe | -syntax | -version"
        return 1
      end
      opts.files.max_of { |f| file(f, opts, stderr) }
    end

    # A source as the oracle reads it: malformed UTF-8 drawn as U+FFFD
    # (`SourceText.decode`), never a crash in the parser's regexes.
    def self.read(io : IO) : String
      buf = IO::Memory.new
      IO.copy(io, buf)
      SourceText.decode(buf.to_slice)
    end

    def self.read_file(path : String) : String
      SourceText.decode(File.open(path, &.getb_to_end))
    end

    def self.options(args : Array(String)) : Options
      opts = Options.new
      it = args.each
      while (a = it.next) != Iterator::Stop::INSTANCE
        a = a.as(String)
        case a
        when "-pipe", "-p"       then opts.pipe = true
        when "-syntax"           then opts.syntax = true
        when "-version"          then opts.version = true
        when "-o", "-output"     then (v = it.next).is_a?(String) && (opts.out_dir = v)
        when .starts_with?("-t") then opts.format = a[2..].downcase
        when .starts_with?("-")  then nil
        else                          opts.files << a
        end
      end
      opts
    end

    # The complete `@start...` to `@end...` blocks of a source, in order.
    # `file` reads the markers as file mode does (`bare`) and hands the
    # parser them bare, so `<FEFF><FEFF>@startuml` opens a block there as
    # it does in 1.2026.3; the line count is unchanged, so numbering is.
    def self.blocks(source : String, file : Bool = false) : Array(Block)
      lines = PlantUML.source_lines(source)
      marker = file ? ->bare(String) : ->(l : String) { l.strip }
      found = [] of Block
      i = 0
      while i < lines.size
        if START.matches?(marker.call(lines[i]))
          if j = (i + 1...lines.size).find { |k| END.matches?(marker.call(lines[k])) }
            text = lines[i..j]
            text = [bare(text.first)] + text[1...-1] + [bare(text.last)] if file
            found << Block.new(text.join('\n'), i, raw: lines[i..j].join('\n'))
            i = j
          end
        end
        i += 1
      end
      found
    end

    # A source with no complete block, as pipe mode reads it: an open
    # `@startuml` is closed at the end of the input (measured 2026-10-05:
    # `@startuml` / `A -> B : one` and nothing more draws, exit 0), and a
    # bare body is already a diagram.
    def self.wrapped(source : String) : String
      PlantUML.source_lines(source).any? { |l| START.matches?(l.strip) } ? source.chomp + "\n@enduml\n" : source
    end

    # A block parsed as 1.2026.8's dispatch would read it (01 G7): as a
    # sequence diagram, or, when no sequence command matched one of its
    # lines, as a class diagram (formal-spec 14 G1), a description diagram
    # (12 G1), a state diagram (plan 1355 S1) or a new-syntax activity
    # diagram (15 G1). The class factory comes right after the sequence
    # one, the description factory before the state factory, and the new
    # activity factory last, in the jar's order (`PSystemBuilder.java:131-136
    # @ a00eddaf`).
    def self.parsed(text : String, raw : String? = nil) : Diagram | Description::Graph | State::Graph | ClassDiagram::Graph | Activity::Graph
      d = PlantUML.parse(text)
      # The class factory takes a source only when every line is class syntax (14 G1).
      if ClassDiagram.handoff?(d, text) && (cg = ClassDiagram.parse(text)).class_syntax?
        return cg
      end
      return Description.parse(text) if Description.handoff?(d)
      return State.parse(text, raw || text) if State.handoff?(d)
      Activity.handoff?(d) ? Activity.parse(text) : d
    end

    def self.page_count(g : Description::Graph | State::Graph | ClassDiagram::Graph | Activity::Graph) : Int32
      1
    end

    def self.text_pages(g : Description::Graph | State::Graph | ClassDiagram::Graph | Activity::Graph) : Int32
      1
    end

    # An activity diagram in `format`, or its refusal (formal-spec 15). It
    # is drawn as SVG only: text art, PNG and PDF are refused by name.
    def self.output(g : Activity::Graph, page : Int32, format : String, source : String = "") : Bytes | Refusal
      if r = parse_refusal(g.diagram)
        return r
      end
      unless format == "svg"
        what = "an activity diagram as #{format == "utxt" ? "text art" : format.upcase}"
        return Refusal.new(what, nil, "burl does not draw this yet: #{what}")
      end
      Render::Svg.serialise(Activity::Draw.page(g)).to_slice
    rescue e : Render::Refused
      Refusal.new(e.construct, e.line_number, e.message || e.construct)
    rescue e : Render::Unmeasurable
      what = "text the measure cannot size: #{e.message}"
      Refusal.new(what, nil, "not laid out yet: #{what}")
    end

    # A state diagram in `format`, or its refusal, as a description page's
    # (`output` below). Text art is not drawn.
    def self.output(g : State::Graph, page : Int32, format : String, source : String = "") : Bytes | Refusal
      if r = parse_refusal(g.diagram)
        return r
      end
      if format == "utxt"
        return Refusal.new("a state diagram as text art", nil, "burl does not draw this yet: a state diagram as text art")
      end
      doc = State::Draw.page(g)
      case format
      when "pdf" then PDF.from_list(doc)
      when "png" then PNG.from_list(doc, png_source(source))
      else            Render::Svg.serialise(doc).to_slice
      end
    rescue e : Render::Refused
      Refusal.new(e.construct, e.line_number, e.message || e.construct)
    rescue e : Render::Unmeasurable
      what = "text the measure cannot size: #{e.message}"
      Refusal.new(what, nil, "not laid out yet: #{what}")
    rescue e : PDF::NotDrawn
      Refusal.new(e.construct, nil, e.message || e.construct)
    rescue e : PNG::NotDrawn
      Refusal.new(e.construct, nil, e.message || e.construct)
    end

    # A description diagram in `format`, or its refusal. Text art is not
    # drawn; a PNG or PDF refuses the sprite the page draws, as a sequence
    # page does.
    def self.output(g : Description::Graph, page : Int32, format : String, source : String = "") : Bytes | Refusal
      if r = parse_refusal(g.diagram)
        return r
      end
      if format == "utxt"
        return Refusal.new("a description diagram as text art", nil, "burl does not draw this yet: a description diagram as text art")
      end
      doc = Description::Draw.page(g)
      case format
      when "pdf" then PDF.from_list(doc)
      when "png" then PNG.from_list(doc, png_source(source))
      else            Render::Svg.serialise(doc).to_slice
      end
    rescue e : Render::Refused
      Refusal.new(e.construct, e.line_number, e.message || e.construct)
    rescue e : Render::Unmeasurable
      # As a sequence page refuses it (`Layout.compute`): a tab in a C4
      # label exited 1, unhandled, before this.
      what = "text the measure cannot size: #{e.message}"
      Refusal.new(what, nil, "not laid out yet: #{what}")
    rescue e : PDF::NotDrawn
      Refusal.new(e.construct, nil, e.message || e.construct)
    rescue e : PNG::NotDrawn
      Refusal.new(e.construct, nil, e.message || e.construct)
    end

    # A class diagram in `format`, or its refusal, as a description page's. Text art is not
    # drawn, and the PNG and PDF backends refuse the spot's letter, a `Q` path (formal-spec
    # 14, where burl differs).
    def self.output(g : ClassDiagram::Graph, page : Int32, format : String, source : String = "") : Bytes | Refusal
      if r = parse_refusal(g.diagram)
        return r
      end
      if format == "utxt"
        return Refusal.new("a class diagram as text art", nil, "burl does not draw this yet: a class diagram as text art")
      end
      doc = ClassDiagram::Draw.page(g)
      case format
      when "pdf" then PDF.from_list(doc)
      when "png" then PNG.from_list(doc, png_source(source))
      else            Render::Svg.serialise(doc).to_slice
      end
    rescue e : Render::Refused
      Refusal.new(e.construct, e.line_number, e.message || e.construct)
    rescue e : Render::Unmeasurable
      what = "text the measure cannot size: #{e.message}"
      Refusal.new(what, nil, "not laid out yet: #{what}")
    rescue e : PDF::NotDrawn
      Refusal.new(e.construct, nil, e.message || e.construct)
    rescue e : PNG::NotDrawn
      Refusal.new(e.construct, nil, e.message || e.construct)
    end

    # The first refusal in a parsed diagram, or nil when it parses clean.
    def self.parse_refusal(d : Diagram) : Refusal?
      d.unsupported.first?.try { |u| Refusal.new(u.construct, u.line_number, u.message) }
    end

    # Page `page` of a block as its display list, or its refusal.
    def self.page(d : Diagram, page : Int32) : Render::DL::Document | Refusal
      parse_refusal(d) || Render::Page.build(Render::Layout.compute(d, page: page))
    rescue e : Render::Refused
      Refusal.new(e.construct, e.line_number, e.message || e.construct)
    end

    # Page `page` of a block as SVG, or its refusal.
    def self.svg(d : Diagram, page : Int32) : String | Refusal
      res = page(d, page)
      res.is_a?(Refusal) ? res : Render::Svg.serialise(res)
    end

    def self.page_count(d : Diagram) : Int32
      return 1 if parse_refusal(d)
      Render::Layout.compute(d).page_count
    rescue Render::Refused
      1
    end

    # A block as text art, or its refusal. One page: the classic engine
    # draws a `newpage` as a rule across it.
    def self.utxt(d : Diagram) : String | Refusal
      if r = parse_refusal(d)
        return r
      end
      Txt.render(d).first.join('\n') + "\n"
    rescue e : Txt::NotDrawn
      Refusal.new(e.construct, e.line_number, e.message || e.construct)
    end

    # Page `page` of a block in `format`, or its refusal. A PDF is drawn
    # from the same display list as the SVG (plan 318 slice 9, ruling M:
    # "Own layout, Noto embedded"; slice DL), so a refusal is the same in
    # both, and so is a PNG. `source` is the block's text, for the PNG's
    # `iTXt plantuml` chunk.
    def self.output(d : Diagram, page : Int32, format : String, source : String = "") : Bytes | Refusal
      case format
      when "utxt"
        res = utxt(d)
        res.is_a?(Refusal) ? res : res.to_slice
      when "pdf"
        res = page(d, page)
        res.is_a?(Refusal) ? res : PDF.from_list(res)
      when "png"
        res = page(d, page)
        res.is_a?(Refusal) ? res : PNG.from_list(res, png_source(source))
      else
        res = svg(d, page)
        res.is_a?(Refusal) ? res : res.to_slice
      end
    rescue e : PDF::NotDrawn
      Refusal.new(e.construct, nil, e.message || e.construct)
    rescue e : PNG::NotDrawn
      Refusal.new(e.construct, nil, e.message || e.construct)
    end

    # What the oracle writes in a PNG's `iTXt plantuml` chunk, drawn or
    # refused alike (measured 2026-10-11 on 1.2026.3): the block from
    # `@startuml` to `@enduml` (a bare body wrapped in the two), a blank
    # line, then -- only when the block has comments -- the block again
    # with them taken out and another blank line, then the version.
    #
    # What is taken out, as measured: a line whose first non-blank is `'`,
    # and a `/'` ... `'/` block that starts a line, through the line that
    # closes it. A `'` later in a line, and a block that opens mid-line
    # (`A -> B /' x '/ : y`), stay. Three edges (burl-ff's PNG pass,
    # measured 2026-10-11):
    # - a block opening and closing on one line keeps what follows the
    #   close, its leading space too (`/' c '/ A -> B` keeps ` A -> B`);
    # - a block over several lines whose closing line has text after the
    #   close never closes: the copy ends at the line before the block,
    #   `@enduml` included (the oracle's own parse refuses such a block
    #   that holds the whole diagram, "Empty description");
    # - the source is taken as written, less its blank lines at either
    #   end: `  @startuml` and `@enduml   ` keep their spaces.
    def self.png_source(source : String) : String
      lines = PlantUML.source_lines(source)
      while lines.first?.try(&.blank?)
        lines.shift
      end
      while lines.last?.try(&.blank?)
        lines.pop
      end
      raw = lines.join('\n')
      raw = "@startuml\n#{raw}\n@enduml" unless START.matches?(raw.lstrip)
      kept = [] of String
      inside = false
      unclosed = false
      raw.each_line do |l|
        s = l.lstrip
        if unclosed
          next
        elsif inside
          next unless close = l.index("'/")
          inside = false
          unclosed = !l[close + 2..].blank?
        elsif s.starts_with?("/'")
          if close = s.index("'/", 2)
            rest = s[close + 2..]
            kept << rest unless rest.blank?
          else
            inside = true
          end
        elsif !s.starts_with?("'")
          kept << l
        end
      end
      stripped = kept.join('\n')
      stripped == raw ? "#{raw}\n\n#{VERSION}" : "#{raw}\n\n#{stripped}\n\n#{VERSION}"
    end

    def self.refusal_output(r : Refusal, format : String, source : String = "") : Bytes
      case format
      when "utxt" then refusal_text(r).to_slice
      when "pdf"  then PDF.from_list(refusal_list(r))
      when "png"  then PNG.from_list(refusal_list(r), png_source(source))
      else             refusal_svg(r).to_slice
      end
    end

    def self.text_pages(d : Diagram) : Int32
      d.elements.count(&.is_a?(Newpage)) + 1
    end

    def self.pipe(source : String, format : String, stdout : IO, stderr : IO) : Int32
      return 50 if source.blank?
      bs = blocks(source)
      bs = [whole(source)] if bs.empty?
      bs.max_of do |b|
        d = parsed(b.text, b.raw)
        res = output(d, 0, format, b.text)
        case res
        in Bytes
          stdout.write(res)
          0
        in Refusal
          stdout.write(refusal_output(res, format, b.text))
          stderr.puts "ERROR", pipe_line(b, res), res.reason
          200
        end
      end
    end

    def self.file(path : String, opts : Options, stderr : IO) : Int32
      bs = blocks(read_file(path), file: true)
      if bs.empty?
        stderr.puts "Warning: no image in #{path}", "No diagram found"
        return 100
      end
      dir = File.expand_path(opts.out_dir || ".", File.dirname(path))
      Dir.mkdir_p(dir)
      stem = File.basename(path, File.extname(path))
      n = 0
      rc = 0
      bs.each do |b|
        d = parsed(b.text, b.raw)
        pages = opts.format == "utxt" ? text_pages(d) : page_count(d)
        pages.times do |page|
          res = output(d, page, opts.format, b.text)
          name = n == 0 ? "#{stem}.#{opts.format}" : "#{stem}_#{n.to_s.rjust(3, '0')}.#{opts.format}"
          n += 1
          case res
          in Bytes
            File.write(File.join(dir, name), res)
          in Refusal
            File.write(File.join(dir, name), refusal_output(res, opts.format, b.text))
            stderr.puts "Error line #{b.offset + (res.line || 1)} in file: #{path}", res.reason
            rc = 200
          end
        end
      end
      rc
    end

    def self.syntax(source : String, stdout : IO) : Int32
      return 50 if source.blank?
      bs = blocks(source)
      bs = [whole(source)] if bs.empty?
      bs.max_of do |b|
        d = PlantUML.parse(b.text)
        if r = parse_refusal(d)
          stdout.puts "ERROR", pipe_line(b, r), r.reason
          200
        else
          stdout.puts "SEQUENCE", "(#{d.participants.size} participants)"
          0
        end
      end
    end

    # The refusal as text art: the construct and its line, plain.
    def self.refusal_text(r : Refusal) : String
      String.build do |io|
        io << "burl's plantuml refused this diagram\n"
        io << (r.line ? "line #{r.line}: #{r.construct}\n" : "#{r.construct}\n")
        io << r.reason << '\n'
      end
    end

    # The refusal as a picture: the same three lines, black on white, sized
    # by the shard's own text measure. Nothing in it depends on the clock.
    # It always draws: a line quoting a codepoint the width table lacks
    # (日, U+3000, an emoji, NEL), a C0 control or a combining mark shows
    # it as `<U+XXXX>`, where measuring it used to raise `Unmeasurable`
    # (266 of burl-ff's refusals, 2026-10-11).
    def self.refusal_list(r : Refusal) : Render::DL::Document
      m = Render::TableMeasure.default
      lines = refusal_text(r).lines.map { |l| drawable(l, m) }
      size = 14.0
      lh = m.line_height(size)
      w = (lines.max_of { |l| m.width(l, size) } + 20).ceil.to_i
      h = (lines.size * lh + 20).ceil.to_i
      items = [Render::DL::Rect.new(0.0, 0.0, w.to_f, h.to_f, Render::DL::Paint.new(fill: "#FFFFFF"))] of Render::DL::Prim
      lines.each_with_index do |l, i|
        items << Render::DL::Text.new(l, 10.0, 10 + i * lh + m.ascent(size), size, nil)
      end
      Render::DL::Document.new(w, h, items, kind: "REFUSED", background: nil)
    end

    # `line` with every character `m` cannot measure, and every C0 control
    # (U+0000 is in the table, and is not a character XML may carry),
    # and every combining mark or other codepoint that makes Java shape a
    # run (`PDF::Shape.shaped?`), written as `<U+XXXX>`. Those are in the
    # table, but a shaped run can be refused in the PDF and PNG (a
    # default-ignorable codepoint, a width the layout did not measure), and
    # a refusal picture that refused itself would leave nothing to draw.
    # Everything else is drawn as it was, U+FEFF included.
    def self.drawable(line : String, m : Render::TableMeasure) : String
      String.build do |io|
        line.each_char do |c|
          if c.ord < 0x20 || c.mark? || PDF::Shape.shaped?(c.to_s) || !m.covers?(c)
            io << '<' << Render.codepoint(c) << '>'
          else
            io << c
          end
        end
      end
    end

    # The refusal as an SVG.
    def self.refusal_svg(r : Refusal) : String
      Render::Svg.serialise(refusal_list(r))
    end
  end
end
