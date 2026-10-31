require "../../src/plantuml"

# The utxt pictures and fragments the area documents record, read so the
# shard's text art (`PlantUML::Txt`, plan 318 slice 11) can be matched
# against them. No oracle runs here: the transcripts are the recorded
# oracle. `../txt_transcripts_spec.cr` matches every one;
# `shard_steps.cr`'s `the shard's output matches transcript` matches one
# transcript's. Neither loads `oracle_transcript.cr`, which only
# `plantumlChecks.plantuml-oracle` may (plan 193, decision D).
#
# A transcript is the block that opens with `## T<n>` (or `###`, `####`)
# or a bold `**T<n>**` / `**<n>**` paragraph, up to the next one. Its
# first fence is the source. A later fence is a **picture** when it holds
# box-drawing characters and every line but a `[...]` elision is
# indented, and a **fragment** when some such line is not -- the rule
# `OracleTranscript.kind_of` uses. A picture is matched as
# `OracleTranscript.picture` matches one: lines compared with trailing
# space stripped, a `[...]` line standing for any run of lines. A
# fragment is matched as `OracleTranscript.fragment` matches one: each
# line contained in a line of the output, in order.
module TxtTranscripts
  DIR      = Path[__DIR__, "..", "..", "formal-spec"].normalize
  OPENER   = /\A(?:\#{2,4}\s+T?(\d+[a-z]?)\b|\*\*T?(\d+[a-z]?)\*\*(?=\s|\z))/
  BOX      = /[┌┐└┘│─═║╔╗╚╝╟╤╪┬┴┼]/
  ELISION  = /\A\s*\[\s*\.\.\..*\]\s*\z/
  NAG_DAYS = /is \d+ days old/
  # Any heading ends a transcript, as `OracleTranscript::Transcript::STOP`
  # has it: a fence under a later heading that names no transcript is not
  # the last transcript's.
  STOP = /\A(?:\#{1,4}\s|\*\*T?\d+[a-z]?\*\*(?=\s|\z))/

  # `range` is set when the prose just before the fence says which lines
  # of the output it shows (02 T65: "Lines 1-4:").
  record Picture, file : String, label : String, index : Int32, line : Int32,
    source : String?, lines : Array(String), range : {Int32, Int32}?, fragment : Bool,
    row : Bool = false

  alias Fence = {Int32, Array(String), {Int32, Int32}?}
  RANGE = /\bLines (\d+)-(\d+):\s*\z/
  # A utxt row stated in prose (`03`: ``row `─ ─>│` ``), read as
  # `OracleTranscript` reads one: some line of the output contains it.
  ROW = /\brow `([^`]*)`/

  # Transcripts whose source burl reads differently from the oracle on
  # purpose, each with the *Where burl differs* row that says so. The text
  # art draws burl's reading, so the oracle's picture is not a claim
  # about it, and the transcript is pending, citing the row.
  DIFFERS = {
    {"05-groups-notes-dividers.md", "52"} => "05 D16: burl reads `note left of  A` as a note; the oracle draws a class diagram",
  }

  def self.differs(file : String, label : String) : String?
    DIFFERS[{file, label}]?
  end

  def self.pictures : Array(Picture)
    Dir.glob((DIR / "0*.md").to_s).sort.flat_map { |path| pictures_in(path) }
  end

  BY_FILE = {} of String => Array(Picture)

  # The pictures and fragments of transcript `number` of `file`
  # (`03-arrows-and-messages.md`), in document order.
  def self.transcript(file : String, number : String) : Array(Picture)
    all = BY_FILE[file] ||= begin
      path = DIR / file
      File.exists?(path) ? pictures_in(path.to_s) : [] of Picture
    end
    all.select(&.label.==(number))
  end

  # The pictures of one document, each with its transcript's source.
  def self.pictures_in(path : String) : Array(Picture)
    file = File.basename(path)
    found = [] of Picture
    label = nil
    fences = [] of Fence
    rows = [] of {Int32, String}
    lines = File.read_lines(path)
    prose = ""
    i = 0
    while i < lines.size
      line = lines[i]
      if line.matches?(STOP)
        found.concat(of_transcript(file, label, fences, rows))
        label = OPENER.match(line).try { |m| m[1]? || m[2]? }
        fences = [] of Fence
        rows = [] of {Int32, String}
        ROW.match(line).try { |r| rows << {i + 1, r[1]} }
      elsif line.starts_with?("```")
        at = i + 1
        body = [] of String
        i += 1
        while i < lines.size && !lines[i].starts_with?("```")
          body << lines[i]
          i += 1
        end
        range = RANGE.match(prose).try { |r| {r[1].to_i, r[2].to_i} }
        fences << {at, body, range}
      elsif !line.strip.empty?
        prose = line
        ROW.match(line).try { |r| rows << {i + 1, r[1]} }
      end
      i += 1
    end
    found.concat(of_transcript(file, label, fences, rows))
    found
  end

  # One transcript's pictures, fragments and rows. Its first fence is the
  # source, unless that fence is itself a picture (a transcript whose
  # source is given in prose), and then it has none. A later fence that
  # opens with `@startuml` is the source of the pictures after it: a
  # transcript may record several diagrams, each with its picture (05
  # T112). A row is a one-line fragment, of the first source.
  def self.of_transcript(file : String, label : String?, fences : Array(Fence), rows : Array({Int32, String})) : Array(Picture)
    return [] of Picture if label.nil? || fences.empty?
    first = fences.first[1]
    source = first.any? { |x| BOX.matches?(x) } ? nil : first.join('\n')
    current = source
    result = [] of Picture
    fences.each_with_index do |(at, body, range), i|
      next if i == 0 && source
      if body.first?.try(&.strip) == "@startuml"
        current = body.join('\n')
        next
      end
      fragment = fragment?(body)
      next unless fragment || picture?(body)
      result << Picture.new(file, label, result.size + 1, at, current, body, range, fragment)
    end
    rows.each do |(at, row)|
      result << Picture.new(file, label, result.size + 1, at, source, [row], nil, true, row: true)
    end
    result
  end

  # `OracleTranscript.kind_of`'s fragment case: box-drawing characters, and
  # some line not indented -- rows quoted without their place in a picture.
  def self.fragment?(body : Array(String)) : Bool
    lines = body.reject(&.strip.empty?)
    return false if lines.empty? || lines.none? { |l| BOX.matches?(l) }
    !lines.reject(&.matches?(ELISION)).all?(&.starts_with?(' '))
  end

  # `OracleTranscript.fragment`: each line, elisions skipped, is contained
  # in some line of the drawing after the previous one's.
  def self.fragment_mismatch(want : Array(String), got_lines : Array(String)) : String?
    got = got_lines.map(&.rstrip.gsub(NAG_DAYS, "is N days old"))
    at = 0
    want.each do |l|
      next if l.matches?(ELISION)
      w = l.rstrip.gsub(NAG_DAYS, "is N days old")
      k = (at...got.size).find { |j| got[j].includes?(w) }
      return "no line after line #{at + 1} of the text art contains #{w.inspect}:\n#{got.join('\n')}" unless k
      at = k + 1
    end
    nil
  end

  # `OracleTranscript.kind_of`'s picture case.
  def self.picture?(body : Array(String)) : Bool
    lines = body.reject(&.strip.empty?)
    return false if lines.empty?
    return false unless lines.any? { |l| BOX.matches?(l) }
    lines.reject(&.matches?(ELISION)).all?(&.starts_with?(' '))
  end

  # nil when `got`, the text art's lines, holds `pic`, else why not. A
  # picture with a `range` is matched against those lines of `got`, counted
  # from its first line that is not blank, as the transcripts count them
  # (02 T62: a 4-row head band starts the output with a blank row), and a
  # range `got` does not reach is a failure: matching the whole output
  # instead would pass a picture against rows it never claimed.
  def self.compare(pic : Picture, got : Array(String)) : String?
    if r = pic.range
      got = got.skip_while(&.strip.empty?)
      if r[0] < 1 || r[0] > r[1] || r[1] > got.size
        return "the picture shows lines #{r[0]}-#{r[1]}, and the text art has #{got.size}:\n#{got.join('\n')}"
      end
      got = got[r[0] - 1, r[1] - r[0] + 1]
    end
    pic.fragment ? fragment_mismatch(pic.lines, got) : mismatch(pic.lines, got)
  end

  def self.norm(lines : Array(String)) : Array(String)
    l = lines.map(&.rstrip.gsub(NAG_DAYS, "is N days old"))
    first = l.index { |x| x != "" } || return [] of String
    l[first..l.rindex { |x| x != "" }.not_nil!]
  end

  # A fence with no box corner is an excerpt -- rows lifted out of a
  # picture, such as 01 T26's one label row -- not a whole picture: every
  # drawn diagram has a head box. Its rows must appear, contiguously and
  # in order, somewhere in the drawing, as if `[...]` stood before and
  # after them.
  def self.excerpt?(lines : Array(String)) : Bool
    lines.none? { |l| l.includes?('┌') || l.includes?('╔') }
  end

  # nil when `got` holds the picture, else why not.
  def self.mismatch(want_lines : Array(String), got_lines : Array(String)) : String?
    want = norm(want_lines)
    got = norm(got_lines)
    segments = [[] of String]
    want.each { |l| l.matches?(ELISION) ? (segments << [] of String) : (segments.last << l) }
    open_start = segments.first.empty? || excerpt?(want)
    open_end = segments.last.empty? || excerpt?(want)
    segments.reject!(&.empty?)
    at = 0
    segments.each_with_index do |seg, i|
      found = if i == 0 && !open_start
                got[0, seg.size]? == seg ? 0 : nil
              else
                (at..got.size - seg.size).find { |k| got[k, seg.size] == seg }
              end
      return "the text art does not contain, in order:\n#{seg.join('\n')}\n--- the shard drew:\n#{got.join('\n')}" unless found
      at = found + seg.size
    end
    return "the text art goes on past the picture's last line:\n#{got[at..].join('\n')}" unless open_end || at == got.size
    nil
  end
end
