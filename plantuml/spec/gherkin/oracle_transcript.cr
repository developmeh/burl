# `Then the oracle's output matches transcript <n> of <NN-area.md>`.
#
# A transcript is prose and fenced blocks under a heading in a
# `formal-spec/` document (`formal-spec/README.md`, *Oracle
# transcripts*), and the nine areas wrote their reductions nine ways.
# "Matches" therefore means: **every claim in the transcript that this
# file can read holds of a fresh run, and every fence in it is one this
# file can read.** A fence of a shape it cannot read makes the scenario
# pending at load, naming the fence -- never a pass that compared half
# of it. Prose beyond the patterns below (an ordering stated in words,
# "first text `X`") is not read, and that is the one thing a pass here
# does not cover.
#
# The claims read:
#
# - **source**: the transcript's first fence is the scenario's
#   docstring, byte for byte. A scenario citing the wrong transcript
#   fails here.
# - **exit**: every `exit N` in the prose, against the run named before
#   it on the same line (`utxt`, `svg`), else the scenario's own run.
# - **refusal** (`03`): `` (`<message>` at line <n>) `` -- the utxt run
#   names line `<n>` and its message contains `<message>`.
# - **diagram type**: `` svg `TYPE` `` (`03`) and `data-diagram-type
#   TYPE` (`07`); `` svg `no diagram` `` is an svg run that drew none.
# - **canvas**: `canvas WxH` is the SVG's width and height.
# - **row** (`03`): `` row `<text>` `` is in some line of the utxt.
# - **utxt fences**: a picture (lines indented as the oracle indents
#   them) matches the utxt run line for line, a `[...]` line standing
#   for any run of lines; a fragment (unindented lines) matches lines
#   of it in order, each one contained in a line of the output. The
#   "is N days old" upgrade nag is compared with N blanked, because it
#   is the clock and not the oracle.
# - **svg reductions**: `Name y=Y` (`01`), `text x=X y=Y "T"` (`05`) --
#   every `<text>` in document order; `05`'s extract -- those text
#   lines, then `<element attr="v">` lines each drawn somewhere with
#   the attributes listed; `<class>#<id>: shape(attrs) ...`
#   (`07`) -- each listed shape, in order, with exactly the listed
#   attributes; `msgN FROM -> TO STYLE [L:.. R:..] "label"` (`03`) --
#   every message group, read the way `03-arrows-and-messages.md`
#   *Every probed form* defines (`OracleTranscript.message_reading`).
# - **stderr fences**: an `ERROR` block is the first lines of the run's
#   stderr; a block opening `Error ...`/`Warning: ...` is lines of its
#   output (a stack trace included).
module OracleTranscript
  # A claim this file cannot read. Raised at load, and the runner turns
  # it into a pending reason.
  class Unreadable < Exception
  end

  enum Kind
    Source
    Utxt
    Fragment
    Messages
    TextXY
    Extract
    Bars
    TextY
    Groups
    Stderr
  end

  record Fence, kind : Kind, lines : Array(String), at : Int32

  ORACLE_TRANSCRIPTS = {} of {String, Int32} => Transcript

  def self.find(file : String, number : Int32) : Transcript
    ORACLE_TRANSCRIPTS[{file, number}] ||= Transcript.read(file, number)
  end

  ORACLE_BOX_CHARS = /[┌┐└┘│─═║╔╗╚╝╟╤╪┬┴┼]/
  ORACLE_ELISION   = /\A\s*\[\s*\.\.\..*\]\s*\z/
  ORACLE_TEXT_XY   = /\Atext x=\S+ y=\S+ ".*"\z/
  ORACLE_ELEMENT   = /\A<([a-z]+)((?:\s+[\w:-]+="[^"]*")*)\s*\/?>\z/
  ORACLE_BARS_LINE = /\A(box \S+ x=\S+ y1=\S+ y2=\S+ fill=\S+|line y=\S+ x1=\S+ x2=\S+ (solid|dotted) w=\S+|text y=\S+ '.*')\z/

  # The `07` group fences whose reduction read on past the group to the
  # next one. Every other group fence is matched against the group's own
  # elements, so a shape drawn after it cannot stand in for a listed one
  # (burl-ff, 2026-10-04). T38 is in this list because its `ref` frame,
  # tab and texts follow the message's `</g>` and its line lists them.
  ORACLE_GROUP_SPAN = [{"07-skinparam-and-style.md", 38}]

  def self.kind_of(lines : Array(String), index : Int32) : Kind?
    body = lines.reject(&.strip.empty?)
    return nil if body.empty?
    return Kind::Messages if body.all?(&.matches?(/\Amsg\d+ /))
    return Kind::TextXY if body.all?(&.matches?(/\Atext x=\S+ y=\S+ ".*"\z/))
    if body.all? { |l| l.matches?(ORACLE_TEXT_XY) || l.matches?(ORACLE_ELEMENT) }
      return Kind::Extract
    end
    return Kind::Bars if body.all?(&.matches?(ORACLE_BARS_LINE))
    return Kind::Groups if body.all?(&.matches?(/\A[a-z][a-z-]*#[\w-]+: /))
    return Kind::Stderr if body.first == "ERROR" || body.first.matches?(/\A(Error|Warning:) /)
    return Kind::TextY if body.all?(&.matches?(/\A\S.*?\s+y=-?[\d.]+\z/))
    if body.any? { |l| l.matches?(ORACLE_BOX_CHARS) || l.includes?("[From string") || l.includes?("PlantUML") }
      return body.reject(&.matches?(ORACLE_ELISION)).all?(&.starts_with?(' ')) ? Kind::Utxt : Kind::Fragment
    end
    nil
  end

  class Transcript
    getter file : String
    getter number : Int32
    getter fences = [] of Fence
    getter prose = [] of String
    getter unreadable : String? = nil

    def initialize(@file, @number)
    end

    HEAD = /\A(?:\#{2,4}\s+T(\d+)\b|\*\*T(\d+)\*\*)/
    STOP = /\A(?:\#{1,4}\s|\*\*T\d+\*\*)/

    def self.read(file : String, number : Int32) : Transcript
      path = OracleSteps::ORACLE_SPECDIR / file
      raise Unreadable.new("#{file}: no such formal-spec document") unless File.exists?(path)
      lines = File.read_lines(path)
      starts = lines.each_index.select do |i|
        (m = HEAD.match(lines[i])) && (m[1]? || m[2]?).try(&.to_i) == number
      end.to_a
      raise Unreadable.new("#{file}: no heading for T#{number}") if starts.empty?
      raise Unreadable.new("#{file}: #{starts.size} headings for T#{number}, at lines #{starts.map(&.+(1))}") if starts.size > 1
      t = new(file, number)
      t.load(lines, starts.first)
      t
    end

    def load(lines : Array(String), start : Int32) : Nil
      i = start + 1
      @prose << lines[start]
      while i < lines.size
        line = lines[i]
        break if line.matches?(STOP)
        if line.starts_with?("```")
          at = i + 1
          body = [] of String
          i += 1
          while i < lines.size && !lines[i].starts_with?("```")
            body << lines[i]
            i += 1
          end
          kind = @fences.empty? ? Kind::Source : OracleTranscript.kind_of(body, at)
          if kind.try(&.groups?)
            body.each do |l|
              OracleTranscript.shapes(l.partition(": ")[2])
            rescue e : Unreadable
              @unreadable ||= "T#{@number} of #{@file}: the fence at line #{at} has a shape this layer " \
                              "cannot read (#{e.message})"
            end
          end
          if kind
            @fences << Fence.new(kind, body, at)
          else
            @unreadable ||= "T#{@number} of #{@file}: the fence at line #{at} " \
                            "(#{body.first?.try(&.strip).inspect}) is not a reduction this layer reads"
          end
        else
          @prose << line
        end
        i += 1
      end
      @unreadable ||= "T#{@number} of #{@file} has no fence" if @fences.empty?
    end

    def source : String
      @fences.first.lines.join('\n')
    end

    # Every run `check` reads, so the runner can make them in advance.
    def modes(primary : String, classic : Bool = false) : Array(String)
      found = [primary]
      svg = OracleSteps.svg_mode(classic)
      found << "utxt" if @fences.any? { |f| f.kind.utxt? || f.kind.fragment? }
      found << svg if @fences.any? { |f| f.kind.messages? || f.kind.text_xy? || f.kind.extract? || f.kind.bars? || f.kind.text_y? || f.kind.groups? }
      @prose.each do |line|
        found << "utxt" if line.matches?(/\butxt\b|\brow `/)
        found << svg if line.matches?(/\bsvg\b|data-diagram-type|canvas \d+x\d+|`msg\d+ /)
      end
      found.uniq
    end

    def check(w : OracleSteps::World) : Nil
      if why = @unreadable
        raise OracleSteps::Failure.new(why)
      end
      where = "transcript T#{@number} of #{@file}"
      OracleSteps.eq("#{where}: its source (line #{@fences.first.at}) against the scenario's", source,
        w.source!.chomp)
      @prose.each { |line| check_prose(w, line, where) }
      @fences[1..].each { |fence| check_fence(w, fence, where) }
    end

    private def check_prose(w : OracleSteps::World, line : String, where : String) : Nil
      mode = nil
      line.scan(/\b(utxt|svg)\b|\bexit\b\**\s*\**\s*(\d+)|`(msg\d+ [^`]*)`/i) do |m|
        if word = m[1]?
          mode = word.downcase == "svg" ? OracleSteps.svg_mode(w.classic) : word.downcase
        elsif code = m[2]?
          run = mode ? OracleSteps.run(mode, w.source!) : w.primary
          OracleSteps.eq("#{where}: `exit #{code}` (#{run.mode})", run.exit, code.to_i)
        end
      end
      if m = /\(`([^`]*)` at line (\d+)\)/.match(line)
        run = w.utxt
        line_w = OracleSteps::World.new
        line_w.source = w.source
        line_w.mode = "utxt"
        OracleSteps.eq("#{where}: the refused line", OracleSteps.error_line(line_w), m[2].to_i)
        message = OracleSteps.error_message(line_w)
        unless message.includes?(m[1])
          raise OracleSteps::Failure.new("#{where}: the refusal does not say #{m[1].inspect}: #{message.inspect} (exit #{run.exit})")
        end
      end
      if m = /\bsvg `([^`]*)`/.match(line) || /data-diagram-type[= ]"?(\w+)/.match(line)
        OracleSteps.eq("#{where}: the svg's diagram type", diagram_type(w), m[1])
      end
      if m = /canvas (\d+)x(\d+)/.match(line)
        svg = w.svg
        OracleSteps.eq("#{where}: the canvas", {svg["width"], svg["height"]}, {"#{m[1]}px", "#{m[2]}px"})
      end
      if m = /\brow `([^`]*)`/.match(line)
        row = m[1].rstrip
        unless w.utxt.stdout.lines.any?(&.rstrip.includes?(row))
          raise OracleSteps::Failure.new("#{where}: no utxt line contains the row #{row.inspect}:\n#{w.utxt.stdout}")
        end
      end
      inline = line.scan(/`(msg\d+ [^`]*)`/).map(&.[1])
      check_messages(w, inline, where) unless inline.empty?
    end

    private def diagram_type(w : OracleSteps::World) : String
      run = w.svg_run
      return "no diagram" if run.exit != 0 && !run.stdout.includes?("data-diagram-type")
      w.svg["data-diagram-type"]? || "no diagram"
    end

    private def check_fence(w : OracleSteps::World, fence : Fence, where : String) : Nil
      what = "#{where}, the fence at line #{fence.at}"
      body = fence.lines.reject(&.strip.empty?)
      case fence.kind
      in .source?
        raise OracleSteps::Failure.new("#{what}: a second source fence")
      in .utxt?
        OracleTranscript.picture(what, fence.lines, w.utxt.stdout)
      in .fragment?
        OracleTranscript.fragment(what, body, w.utxt.stdout)
      in .messages?
        check_messages(w, body, what)
      in .text_xy?
        got = w.svg.descendants("text").map { |t| %(text x=#{t["x"]} y=#{t["y"]} #{t.text.inspect}) }
        OracleSteps.eq("#{what}: the svg's texts", got, body)
      in .extract?
        # `05`'s grep: every text, in order, then outline elements with
        # some attributes dropped -- each must be drawn somewhere, with
        # the attributes it lists.
        svg = w.svg
        texts = svg.descendants("text").map { |t| %(text x=#{t["x"]} y=#{t["y"]} #{t.text.inspect}) }
        OracleSteps.eq("#{what}: the svg's texts", texts, body.select(&.matches?(ORACLE_TEXT_XY)))
        body.each do |l|
          next unless m = ORACLE_ELEMENT.match(l)
          attrs = {} of String => String
          m[2].scan(OracleSvg::ORACLE_SVG_ATTR) { |a| attrs[a[1]] = a[2] }
          next if svg.descendants(m[1]).any? { |e| attrs.all? { |k, v| e[k]? == v } }
          raise OracleSteps::Failure.new("#{what}: no <#{m[1]}> with #{attrs}")
        end
      in .bars?
        boxes = body.select(&.starts_with?("box "))
        full = boxes.any? { |l| (/y2=([\d.]+)/.match(l).try(&.[1]) || "").delete(".").lstrip('0').size > 4 }
        OracleSteps.eq("#{what}: the bars", OracleTranscript.bars(w.svg, full), boxes)
        OracleSteps.eq("#{what}: the shafts and labels", OracleTranscript.shafts(w.svg), body.reject(&.starts_with?("box ")))
      in .text_y?
        got = w.svg.descendants("text").map { |t| {t.text, t["y"]} }
        want = body.map do |l|
          m = /\A(.*?)\s+y=(-?[\d.]+)\z/.match(l).not_nil!
          {m[1], m[2]}
        end
        OracleSteps.eq("#{what}: the svg's texts and their y", got, want)
      in .groups?
        svg = w.svg
        span = ORACLE_GROUP_SPAN.includes?({@file, @number})
        body.each { |l| OracleTranscript.group_line(what, svg, l, span) }
      in .stderr?
        run = w.primary
        if body.first == "ERROR"
          OracleSteps.eq("#{what}: stderr", run.stderr.lines.first(body.size), body)
        else
          text = run.stdout + run.stderr
          body.each do |l|
            next if text.includes?(l.strip)
            raise OracleSteps::Failure.new("#{what}: the run never printed #{l.strip.inspect}; stderr: #{run.stderr.inspect}")
          end
        end
      end
    end

    # The transcript's entries against a fresh reading. An entry written
    # without its `"label"` (the summary line in `03`) is compared with
    # the label left off.
    private def check_messages(w : OracleSteps::World, want : Array(String), what : String) : Nil
      got = OracleTranscript.message_reading(w.svg)
      want = want.map(&.rstrip)
      got = got.map_with_index do |l, i|
        want[i]?.try(&.ends_with?('"')) ? l : l.sub(/ "[^"]*"\z/m, "")
      end
      OracleSteps.eq("#{what}: the message groups", got, want)
    end
  end

  # `04`'s `geom.pl` reduction (`04-lifelines-and-activation.md`, *How
  # to read the transcripts*). `box P x= y1= y2= fill=` is a 10-wide
  # rect under `<title>P</title>`. Its `y2` is y + height, printed `%.4g`,
  # four significant digits, in T1-T56 (T10: 72.7739 + 158.5301 = 231.304
  # prints 231.3). T57-T59, T35z and T58z print it in full, and a fence
  # whose `y2`s carry more than four digits is read that way. The classic
  # engine draws every bar twice, under the same title, and the
  # reduction lists each once.
  def self.bars(svg : OracleSvg::Node, full : Bool = false) : Array(String)
    found = [] of String
    svg.each_descendant do |g|
      next unless g.name == "g" && (t = g.children.find(&.name.==("title"))) && !t.text.empty?
      g.children.each do |r|
        next unless r.name == "rect" && r["width"]? == "10"
        found << "box #{t.text} x=#{r["x"]} y1=#{r["y"]} y2=#{(full ? "%.15g" : "%.4g") % (r.f("y") + r.f("height"))} fill=#{r["fill"]}"
      end
    end
    found.uniq
  end

  # The same reduction's `line y= x1= x2= solid|dotted w=` (a horizontal
  # width-1 shaft) and `text y= '...'` (a size-13 label), in document
  # order.
  def self.shafts(svg : OracleSvg::Node) : Array(String)
    found = [] of String
    svg.each_descendant do |n|
      case n.name
      when "line"
        next unless n["y1"] == n["y2"] && n.style("stroke-width") == "1"
        style = n.style("stroke-dasharray") ? "dotted" : "solid"
        found << "line y=#{n["y1"]} x1=#{n["x1"]} x2=#{n["x2"]} #{style} w=1"
      when "text"
        found << "text y=#{n["y"]} '#{n.text}'" if n["font-size"]? == "13"
      end
    end
    found
  end

  def self.trim_blank(lines : Array(String)) : Array(String)
    first = lines.index { |l| l != "" } || return [] of String
    last = lines.rindex { |l| l != "" }.not_nil!
    lines[first..last]
  end

  def self.nag(line : String) : String
    line.rstrip.gsub(/is \d+ days old/, "is N days old")
  end

  # A picture: segments between `[...]` lines, each matched line for line
  # and contiguously; the first segment from the first line of the
  # output, the last one to its last line, unless an elision stands
  # there.
  def self.picture(what : String, fence : Array(String), output : String) : Nil
    want = trim_blank(fence.map { |l| nag(l) })
    got = trim_blank(output.lines.map { |l| nag(l) })
    segments = [[] of String]
    want.each do |l|
      if l.matches?(ORACLE_ELISION)
        segments << [] of String
      else
        segments.last << l
      end
    end
    open_start = segments.first.empty?
    open_end = segments.last.empty?
    segments.reject!(&.empty?)
    at = 0
    segments.each_with_index do |seg, i|
      anchored = i == 0 && !open_start
      found = if anchored
                got[0, seg.size]? == seg ? 0 : nil
              else
                (at..got.size - seg.size).find { |k| got[k, seg.size] == seg }
              end
      unless found
        raise OracleSteps::Failure.new("#{what}: the utxt does not contain, in order, the lines\n" +
                                       seg.join('\n') + "\n--- the oracle drew:\n" + got.join('\n'))
      end
      at = found + seg.size
    end
    unless open_end || at == got.size
      raise OracleSteps::Failure.new("#{what}: the utxt goes on past the transcript's last line:\n" +
                                     got[at..].join('\n'))
    end
  end

  def self.fragment(what : String, fence : Array(String), output : String) : Nil
    got = output.lines.map { |l| nag(l) }
    at = 0
    fence.each do |l|
      next if l.matches?(ORACLE_ELISION)
      want = nag(l)
      k = (at...got.size).find { |j| got[j].includes?(want) }
      unless k
        raise OracleSteps::Failure.new("#{what}: no utxt line after line #{at + 1} contains #{want.inspect}:\n" +
                                       got.join('\n'))
      end
      at = k + 1
    end
  end

  # One `<class>#<id>: shape(attrs) ...` line of `07`'s reduction.
  def self.group_line(what : String, svg : OracleSvg::Node, line : String, span : Bool = false) : Nil
    m = /\A([a-z][a-z-]*)#([\w-]+): (.*)\z/.match(line).not_nil!
    klass, id, rest = m[1], m[2], m[3]
    groups = [] of OracleSvg::Node
    svg.each_descendant do |n|
      groups << n if n.name == "g" && n.classes.includes?(klass) && (n["id"]? == id || n["data-entity-uid"]? == id)
    end
    raise OracleSteps::Failure.new("#{what}: no <g class=#{klass}> for #{id}") if groups.empty?
    raise OracleSteps::Failure.new("#{what}: #{groups.size} <g class=#{klass}> for #{id}") if groups.size > 1
    # Strict: the group's own elements. Only a fence named in
    # ORACLE_GROUP_SPAN reads on past the group's `</g>` to the next group.
    elements = [] of OracleSvg::Node
    if span
      elements = message_span(groups.first)
    else
      groups.first.each_descendant { |n| elements << n unless n.name.in?("g", "title") }
    end
    at = 0
    shapes(rest).each do |name, attrs, text|
      k = (at...elements.size).find do |j|
        e = elements[j]
        e.name == name && attrs.all? { |key, value| attribute(e, key) == value } && (text.nil? || e.text == text)
      end
      unless k
        shown = elements.map { |e| "#{e.name}#{e.attrs.reject("style", "fill", "font-family", "lengthAdjust")}#{e.text.empty? ? "" : " " + e.text.inspect}" }
        raise OracleSteps::Failure.new("#{what}: #{klass}##{id} has no #{name}#{attrs}#{text ? " " + text.inspect : ""} " \
                                       "after its #{at}th element; it holds:\n#{shown.join('\n')}")
      end
      at = k + 1
    end
  end

  def self.attribute(e : OracleSvg::Node, key : String) : String?
    case key
    when "sw"  then e.style("stroke-width")
    when "pts" then e["points"]?
    else            e[key]?
    end
  end

  # `rect(x=5,y=5,sw=0.5) text(x=12,font-size=14 'Alice')` as
  # {name, attrs, text}: attributes are `key=value` separated by commas
  # or spaces (a `pts` value keeps its own commas), and a text is the
  # one quoted run, from its `'` to the last `'` before the `)`.
  def self.shapes(text : String) : Array({String, Hash(String, String), String?})
    found = [] of {String, Hash(String, String), String?}
    rest = text
    until rest.strip.empty?
      m = /\A\s*([a-z]+)\(/.match(rest) || raise Unreadable.new("unreadable shape list at #{rest.inspect}")
      after = rest[m.end..]
      quote = after.index('\'')
      close = after.index(')') || raise Unreadable.new("unclosed shape in #{rest.inspect}")
      label = nil
      if quote && quote < close
        last = after.index("')", quote + 1) || raise Unreadable.new("unclosed text in #{rest.inspect}")
        label = after[quote + 1...last]
        args = after[0...quote]
        close = last + 1
      else
        args = after[0...close]
      end
      attrs = {} of String => String
      args.scan(/([a-z][\w-]*)=([^\s,]*(?:,[-\d.]+)*)/) { |a| attrs[a[1]] = a[2] }
      found << {m[1], attrs, label}
      rest = after[close + 1..]
    end
    found
  end

  # What a message reading reads: everything inside its group, then the
  # elements drawn after the group up to the next group. The second half
  # is where the oracle draws what a message causes rather than what it
  # is: a destroy cross (T70, T129) and a created participant's head and
  # name (T69, T124).
  def self.message_span(g : OracleSvg::Node) : Array(OracleSvg::Node)
    span = [] of OracleSvg::Node
    g.each_descendant { |n| span << n unless n.name.in?("g", "a", "title") }
    if parent = g.parent
      siblings = parent.children
      i = siblings.index!(&.same?(g)) + 1
      while i < siblings.size && siblings[i].name != "g"
        span << siblings[i]
        i += 1
      end
    end
    span
  end

  # A label as the SVG spells it: the reading was taken off the source
  # text, so `->` reads `-&gt;` (T62).
  def self.escape(text : String) : String
    text.gsub('&', "&amp;").gsub('<', "&lt;").gsub('>', "&gt;")
  end

  # The message groups as `03-arrows-and-messages.md` reads them (*Every
  # probed form*, "oracle drew"): `msgN FROM -> TO STYLE [GLYPHS]
  # "LABEL"`, N counting the groups drawn (a hidden message has none,
  # T48). FROM and TO are the names the participants' head groups give
  # `data-entity-1`/`-2`, or the bare uid of one with no head group (a
  # created participant, T69); an edge message names its one participant
  # twice. STYLE is the first horizontal line's dash, then its colour
  # when it is not the default. The LABEL is every text in the message's
  # span (`message_span`), as spelled in the SVG and joined by `|`. Each
  # glyph is read off one shape and filed under `L:` or `R:` by which
  # half of that line it sits in: a filled 4-point polygon is `head`, a
  # 3-point one `half-top` or `half-bottom` by where its third point
  # lies, two stroked lines meeting at a tip `open-head`, one alone
  # `open-head(half)`, two thick crossed lines `cross`, an ellipse
  # `circle`; heads carry the way their tip points. `L:` glyphs come
  # first, and on one side they are in alphabetical order (T70 `cross`
  # before `head`, T117 `circle` before `open-head`). On a self-message the
  # loop's far leg reads as a lone barb, as the area's reading says it
  # does (T146).
  def self.message_reading(svg : OracleSvg::Node) : Array(String)
    names = {} of String => String
    svg.each_descendant do |n|
      next unless n.name == "g" && n.classes.includes?("participant-head") && (uid = n["data-entity-uid"]?)
      names[uid] ||= n["data-qualified-name"]? || uid
    end
    readings = [] of String
    svg.each_descendant do |g|
      next unless g.name == "g" && g.classes.includes?("message")
      e1 = g["data-entity-1"]? || "?"
      e2 = g["data-entity-2"]? || e1
      head = "msg#{readings.size + 1} #{names[e1]? || e1} -> #{names[e2]? || e2}"
      span = message_span(g)
      label = %("#{span.select(&.name.==("text")).join('|') { |t| escape(t.text) }}")
      lines = span.select(&.name.==("line"))
      main = lines.find { |l| l["y1"] == l["y2"] }
      unless main
        readings << "#{head} (no horizontal line) #{label}"
        next
      end
      style = (main.style("stroke-dasharray") ? "dotted" : "solid")
      colour = main.style("stroke")
      style += " #{colour}" if colour && colour != "#181818"
      mid = (main.f("x1") + main.f("x2")) / 2
      glyphs = [] of {String, String}
      file = ->(x : Float64, glyph : String) { glyphs << {x < mid ? "L" : "R", glyph} }
      span.each do |s|
        case s.name
        when "polygon"
          pts = s["points"].split(',').map(&.to_f).each_slice(2).to_a
          if pts.size == 4
            file.call(pts[1][0], "head#{pts[1][0] > pts[0][0] ? '>' : '<'}")
          elsif pts.size == 3
            tip_y = pts[1][1]
            off = pts.find { |p| p[1] != tip_y } || pts[0]
            file.call(pts[1][0], off[1] < tip_y ? "half-top" : "half-bottom")
          else
            file.call(pts.sum(&.[0]) / pts.size, "polygon#{pts.size}")
          end
        when "ellipse"
          file.call(s.f("cx"), "circle")
        end
      end
      barbs = lines.reject { |l| l["y1"] == l["y2"] }
      thick = barbs.select { |l| l.style("stroke-width") == "2" }
      thick.each_slice(2) { |pair| file.call((pair[0].f("x1") + pair[0].f("x2")) / 2, "cross") }
      thin = barbs - thick
      used = Set(Int32).new
      thin.each_with_index do |l, i|
        next if used.includes?(i)
        partner = (i + 1...thin.size).find do |j|
          !used.includes?(j) && thin[j]["x1"] == l["x1"] && thin[j]["y1"] == l["y1"]
        end
        used << i
        arrow = l.f("x1") > l.f("x2") ? '>' : '<'
        if partner
          used << partner
          file.call(l.f("x1"), "open-head#{arrow}")
        else
          file.call(l.f("x1"), "open-head#{arrow}(half)")
        end
      end
      sorted = glyphs.sort_by { |side, glyph| {side, glyph} }
      readings << "#{head} #{style} [#{sorted.join(' ') { |side, glyph| "#{side}:#{glyph}" }}] #{label}"
    end
    readings
  end
end
