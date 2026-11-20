require "./reader"
require "file_utils"
require "./oracle_svg"
require "./oracle_geometry"
require "../oracle_expected"

# Step definitions for the oracle half of `../../features/README.md`'s
# vocabulary: its oracle `When`s and every line of *Then, for the
# oracle*. They drive `../../oracle.sh`, which runs the reference
# implementation; `../oracle_features.cr` is the runner, and
# `plantumlChecks.plantuml-oracle` is the only check that loads either file
# (plan 193, decision D: the `@oracle` check may depend on the nix
# plantuml binary, and nothing else may).
#
# A separate table from `FeatureSteps`, on purpose. The parser runner
# checks its table against the README's *parser* groups in both
# directions, so an oracle definition there would read as overreach;
# and the two halves share no step text, so neither needs the other.
#
# **The instrument traps in `../../README.md` are this file's
# business**, because a step is a hand probe that runs 500 times:
#
# - `oracle.sh` is run with `Process.run`, never through a shell
#   pipeline, so its exit status is the oracle's and not `head`'s.
# - No step uses `oracle.sh check`: the exit code comes from the run
#   that produced the output, so the two cannot disagree.
# - A three-line source is always answered by the easter-egg factory
#   (`09-errors-and-refusal.md`, *The three-line mask*, Q10), so
#   `reports "<message>" on line <n>` refuses one rather than assert
#   the egg's `Syntax Error?` as the sequence grammar's message.
module OracleSteps
  # The step ran and its claim is false.
  class Failure < Exception
  end

  ORACLE_ROOT    = Path[__DIR__, "..", ".."].normalize
  ORACLE_SH      = (ORACLE_ROOT / "oracle.sh").to_s
  ORACLE_SPECDIR = ORACLE_ROOT / "formal-spec"

  # The builds the transcripts in `formal-spec/` name: text art, and
  # every mode but `svg`, on 1.2026.3; pictures on the version and build
  # `picture-oracle.pin` names (1.2026.8 from plan 318's version switch;
  # `oracle.sh`). The runner refuses to run against any other
  # (`oracle_features.cr`).
  ORACLE_VERSION         = "PlantUML version 1.2026.3 / 208af3a"
  ORACLE_PICTURE_VERSION = begin
    version, build = File.read(ORACLE_ROOT / "picture-oracle.pin").split
    "PlantUML version #{version} / #{build}"
  end

  # The modes a `When` selects, as `oracle.sh` spells them.
  #
  # `svg-classic` is 1.2026.3's own SVG (plan 318, the version-switch
  # slice, burl-fb's ruling of 2026-10-15). A source without `!pragma teoz
  # true` is drawn by 1.2026.3's classic engine, whose SVG groups each
  # message (`<g class="message">`), and 03 and 07 read the parse off
  # those groups and the classic canvas. The picture jar ignores the pragma
  # and draws teoz (measured on 1.2026.8, which drew teoz with no such
  # groups). So those scenarios run here, as parse evidence; no ruling
  # targets the classic picture, and the teoz picture is held by F1, F2 and
  # 08. Geometry steps refuse this mode.
  CLASSIC_WHEN = "it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture"
  ORACLE_WHENS = {
    "it is run through the oracle"              => "utxt",
    "it is run through the oracle as svg"       => "svg",
    CLASSIC_WHEN                                => "svg-classic",
    "it is run through the oracle in file mode" => "file",
    "it is syntax-checked by the oracle"        => "syntax",
  }

  # The svg run a scenario's svg-reading steps take: the classic one
  # when the scenario has the classic When, the picture oracle's
  # otherwise.
  def self.svg_mode(classic : Bool) : String
    classic ? "svg-classic" : "svg"
  end

  # What one run of `oracle.sh` printed. `files` is file mode's list of
  # what it wrote, sorted; empty for every other mode.
  # `pages`: under `svg-pages`, each page's SVG in page order (file mode
  # writes `diagram.svg`, `diagram_001.svg`, ...); empty for every other mode.
  record Run, mode : String, stdout : String, stderr : String, exit : Int32, files : Array(String), pages : Array(String) = [] of String

  # Every run, keyed by mode and source. The runner fills it in
  # parallel before any example runs; a step that finds its run missing
  # runs it there and then.
  RUNS = {} of {String, String} => Run

  def self.invoke(mode : String, source : String) : Run
    env = picture_env(mode)
    mode = mode.rchop(BEFORE_SUFFIX)
    stdout = IO::Memory.new
    err = IO::Memory.new
    files = [] of String
    pages = [] of String
    if mode == "file" || mode == "svg-pages"
      dir = File.tempname("oracle-file")
      Dir.mkdir_p(dir)
      begin
        status = Process.run(ORACLE_SH, [mode, dir], env: env, input: IO::Memory.new(source), output: stdout, error: err)
        outdir = File.join(dir, "out")
        files = Dir.exists?(outdir) ? Dir.children(outdir).sort : [] of String
        pages = files.select(&.ends_with?(".svg")).map { |f| File.read(File.join(outdir, f)) } if mode == "svg-pages"
      ensure
        FileUtils.rm_rf(dir)
      end
    else
      status = Process.run(ORACLE_SH, [mode], env: env, input: IO::Memory.new(source), output: stdout, error: err)
    end
    raise Failure.new("oracle.sh #{mode} did not exit normally: #{status}") unless status.normal_exit?
    Run.new(mode, stdout.to_s, err.to_s, status.exit_code, files, pages)
  end

  def self.run(mode : String, source : String) : Run
    mode += BEFORE_SUFFIX if OracleExpected.live_baseline? && PICTURE_MODES.includes?(mode)
    RUNS[{mode, source}] ||= invoke(mode, source)
  end

  # A picture run in the first pass of a listed live example
  # (`OracleExpected.check`) runs the jar before the target, which the
  # oracle check names in PLANTUML_PICTURE_BEFORE, and is cached apart from
  # the target's run of the same source by the suffix on its mode.
  BEFORE_SUFFIX = "@before"
  PICTURE_MODES = {"svg", "svg-pages"}

  def self.picture_env(mode : String) : Hash(String, String)?
    return nil unless mode.ends_with?(BEFORE_SUFFIX)
    before = ENV["PLANTUML_PICTURE_BEFORE"]? || raise Failure.new("a listed live example's first pass needs PLANTUML_PICTURE_BEFORE, the #{OracleExpected::BEFORE} jar")
    {"PLANTUML_PICTURE" => before}
  end

  # Runs every request, `workers` at a time.
  def self.prefetch(requests : Array({String, String}), workers : Int32) : Nil
    queue = Channel({String, String}).new(requests.size)
    requests.uniq.each { |r| queue.send(r) }
    queue.close
    done = Channel(Exception?).new
    workers.times do
      spawn do
        error = nil
        while request = queue.receive?
          begin
            RUNS[request] = invoke(*request) unless RUNS.has_key?(request)
          rescue e
            error ||= e
          end
        end
        done.send(error)
      end
    end
    errors = Array.new(workers) { done.receive }.compact
    raise errors.first unless errors.empty?
  end

  # The state one scenario's steps share.
  class World
    property source : String? = nil
    property mode : String? = nil
    # Whether the scenario has the classic When: its svg reads take
    # 1.2026.3's own SVG (`ORACLE_WHENS`).
    property classic : Bool = false
    property doc : String? = nil

    def source! : String
      source || raise Failure.new("no `Given the diagram:` before this step")
    end

    def mode! : String
      mode || raise Failure.new("no oracle `When` ran before this step")
    end

    # The run the scenario's `When` asked for.
    def primary : Run
      OracleSteps.run(mode!, source!)
    end

    def utxt : Run
      OracleSteps.run("utxt", source!)
    end

    def svg_run : Run
      OracleSteps.run(OracleSteps.svg_mode(classic), source!)
    end

    def svg : OracleSvg::Node
      run = svg_run
      begin
        OracleSvg.parse(run.stdout)
      rescue e : OracleSvg::Error
        raise Failure.new("the oracle's svg (exit #{run.exit}) is unreadable: #{e.message}")
      end
    end

    def doc! : String
      doc || raise Failure.new("this step needs a docstring and has none")
    end

    # The picture the geometry steps read, by which When ran: the
    # oracle's SVG under `as svg`, and no other. This is the oracle's arm
    # of the dispatch; the renderer adds `When it is laid out`'s in its
    # own world (`geometry_steps.cr`).
    def geometry : GeometrySteps::Geometry
      @geometry ||= begin
        raise Failure.new("the geometry steps read the oracle's SVG, and this scenario ran #{mode!}") unless mode! == "svg"
        OracleGeometry.new(svg, PlantUML.parse(source!))
      end
    end

    @geometry : GeometrySteps::Geometry? = nil
  end

  alias Body = World, Regex::MatchData -> Nil

  record Definition, pattern : Regex, body : Body

  DEFINITIONS = [] of Definition

  def self.step(pattern : Regex, &body : Body)
    DEFINITIONS << Definition.new(pattern, body)
  end

  def self.matches(text : String) : Array({Definition, Regex::MatchData})
    DEFINITIONS.compact_map do |d|
      if m = d.pattern.match(text)
        {d, m}
      end
    end
  end

  def self.defined?(text : String) : Bool
    !matches(text).empty?
  end

  def self.run(world : World, step : Gherkin::Step) : Nil
    found = matches(step.text)
    case found.size
    when 0
      raise Failure.new("no oracle step definition matches `#{step}`")
    when 1
      world.doc = step.docstring
      definition, m = found.first
      definition.body.call(world, m)
    else
      raise Failure.new("#{found.size} oracle step definitions match `#{step}`")
    end
  end

  # ------------------------------------------------------------ readings

  def self.eq(what : String, actual, expected) : Nil
    return if actual == expected
    raise Failure.new("#{what}: expected #{expected.inspect}, got #{actual.inspect}")
  end

  # The oracle's "output" as README.md defines it: for svg, the contents
  # of the SVG's `<text>` elements, one per line; for every other mode,
  # what it printed on stdout and then stderr; file mode adds the names
  # of the files it wrote.
  def self.output(w : World) : String
    run = w.primary
    case run.mode
    when "svg", "svg-classic"
      return "" if run.stdout.empty?
      w.svg.descendants("text").join('\n', &.text)
    when "file"
      [run.stdout, run.stderr, run.files.join('\n')].join('\n')
    else
      run.stdout + "\n" + run.stderr
    end
  end

  # The line a refusal names: the `[From string (line N) ]` banner, which
  # counts `@startuml` as line 1 (README.md, `reports ... on line`).
  def self.error_line(w : World) : Int32
    text = output(w)
    if m = /\[From string \(line (\d+)\)/.match(text)
      return m[1].to_i
    end
    if m = /Error line (\d+) in file/.match(text)
      return m[1].to_i
    end
    raise Failure.new("the oracle's output names no line: #{text.lines.first(6).inspect}")
  end

  # The message of a refusal, from pipe mode's stderr: `ERROR`, a
  # position, then the message (`09-errors-and-refusal.md`, three
  # channels). File mode prints it on its own stderr.
  def self.error_message(w : World) : String
    error_report_message(w.primary.stderr) || output(w)
  end

  # Where pipe mode's ERROR report starts in `stderr`: the index of its
  # `ERROR` line, the first one a position follows, or nil when there is
  # none. Not the first line by rule: the JVM can write before it, and
  # did in batch 22, a java.util.prefs warning (plan 1354's backlog,
  # ORACLEPREFS; `oracle_error_report_spec.cr`).
  def self.error_report_start(stderr : String) : Int32?
    lines = stderr.lines
    lines.each_index.find { |i| lines[i] == "ERROR" && lines[i + 1]?.try(&.to_i?) }
  end

  # An ERROR report's message: every line after its position.
  def self.error_report_message(stderr : String) : String?
    return unless start = error_report_start(stderr)
    stderr.lines[start + 2..]?.try(&.join('\n'))
  end

  # The 1-based source line an exit-200 report names: pipe mode's
  # position plus one, or file mode's `Error line N in file`.
  def self.error_report_line(stderr : String) : Int32?
    lines = stderr.lines
    if (start = error_report_start(stderr)) && (p = lines[start + 1]?.try(&.to_i?))
      p + 1
    elsif e = /Error line (\d+) in file/.match(stderr)
      e[1].to_i
    end
  end

  # The source lines the easter-egg factory counts: blank lines and
  # `skinparam`/`!pragma` lines after the first are dropped
  # (`09-errors-and-refusal.md`, *The three-line mask*).
  def self.egg_lines(source : String) : Int32
    lines = source.lines
    return lines.size if lines.empty?
    1 + lines[1..].count do |l|
      s = l.strip
      !(s.empty? || s.downcase.starts_with?("skinparam ") || s.downcase.starts_with?("!pragma "))
    end
  end

  def self.refusal(w : World, line : Int32) : Nil
    run = w.primary
    eq("the oracle's exit code", run.exit, 200)
    eq("the line the refusal's banner names", error_line(w), line)
  end

  # The participants as drawn, left to right: each lifeline's x, and the
  # name its head shows (the head's texts joined by a space, so a
  # two-line name reads as one). Classic SVG groups them by class; teoz
  # draws flat, and there each lifeline group's `<title>` names it.
  def self.participants(w : World) : Array({Float64, String, String})
    svg = w.svg
    lifelines = {} of String => Float64
    heads = [] of {String, String}
    svg.each_descendant do |n|
      next unless n.name == "g"
      if n.classes.includes?("participant-lifeline")
        line = n.descendants("line").first? || raise Failure.new("lifeline #{n["data-entity-uid"]} has no line")
        lifelines[n["data-entity-uid"]] = line.f("x1")
      elsif n.classes.includes?("participant-head")
        heads << {n["data-entity-uid"], n.descendants("text").join(' ', &.text)}
      end
    end
    unless heads.empty?
      return heads.map do |uid, name|
        x = lifelines[uid]? || raise Failure.new("head #{uid} has no lifeline")
        {x, name, uid}
      end.sort_by!(&.[0])
    end
    found = [] of {Float64, String, String}
    svg.each_descendant do |n|
      next unless n.name == "g"
      title = n.children.find(&.name.==("title"))
      line = n.children.find(&.name.==("line"))
      next unless title && line && !title.text.empty?
      found << {line.f("x1"), title.text, title.text}
    end
    found.sort_by!(&.[0])
  end

  # The `box` frames: a rect drawn at the top level, before the first
  # lifeline, labelled by the text that follows it if one does.
  def self.boxes(w : World) : Array({Float64, Float64, String?})
    svg = w.svg
    top = svg.children.find(&.name.==("g")) || return [] of {Float64, Float64, String?}
    found = [] of {Float64, Float64, String?}
    top.children.each_with_index do |n, i|
      break if n.name == "g"
      next unless n.name == "rect"
      after = top.children[i + 1]?
      label = after && after.name == "text" ? after.text : nil
      found << {n.f("x"), n.f("x") + n.f("width"), label}
    end
    found
  end

  def self.names(list : String) : Array(String)
    list.split(", ").map(&.strip)
  end

  # ---------------------------------------------------------------- Given

  step(/\Athe diagram:?\z/) do |w, _|
    w.source = w.doc!
  end

  # ----------------------------------------------------------------- When

  ORACLE_WHENS.each do |text, mode|
    step(Regex.new("\\A#{Regex.escape(text)}\\z")) do |w, _|
      w.source!
      if mode == "svg-classic"
        # After another When (`And it is run through the oracle as classic
        # svg ...` under a text-art run whose transcript reads the SVG), it
        # only says which SVG those reads take; alone, it is the run.
        w.classic = true
        w.mode ||= mode
      else
        w.mode = mode
      end
    end
  end

  # ----------------------------------------------------------------- Then

  step(/\Athe oracle exits (\d+)\z/) do |w, m|
    eq("the oracle's exit code", w.primary.exit, m[1].to_i)
  end

  # README.md leaves this one's meaning to the feature that uses it, and
  # `09-errors-and-refusal.feature` states it: "any exit-200 ERROR report
  # whose position plus one is N, whatever its message (S3)". The
  # position is pipe stderr's second line (0-based, counted in the
  # block); file mode prints `Error line N in file` instead, already
  # 1-based.
  step(/\Athe oracle reports a syntax error on line (\d+)\z/) do |w, m|
    run = w.primary
    eq("the oracle's exit code", run.exit, 200)
    position = error_report_line(run.stderr) ||
               raise Failure.new("no ERROR report on stderr: #{run.stderr.lines.first(3).inspect}")
    eq("the ERROR report's position plus one", position, m[1].to_i)
  end

  step(/\Athe oracle reports "(.*)" on line (\d+)\z/) do |w, m|
    if egg_lines(w.source!) == 3 && m[1] != "Syntax Error?"
      raise Failure.new("a three-line source is answered by the easter-egg factory, never by the " \
                        "sequence grammar (09-errors-and-refusal.md, Q10): give the probe a fourth line")
    end
    refusal(w, m[2].to_i)
    message = error_message(w)
    next if message.includes?(m[1])
    raise Failure.new("the refusal does not say #{m[1].inspect}: #{message.inspect}")
  end

  step(/\Athe oracle draws, left to right: (.*)\z/) do |w, m|
    eq("the participants, left to right", participants(w).map(&.[1]), names(m[1]))
  end

  step(/\Athe oracle draws box "(.*)" around (.*)\z/) do |w, m|
    want = names(m[2])
    drawn = participants(w)
    boxes = boxes(w)
    held = boxes.map do |left, right, label|
      {label, drawn.select { |x, _, _| left <= x <= right }.map(&.[1])}
    end
    next if held.any? { |label, inside| label == m[1] && inside == want }
    raise Failure.new("no box labelled #{m[1].inspect} holds exactly #{want.inspect}; boxes: #{held.inspect}")
  end

  step(/\Athe oracle draws an unlabelled box around (.*)\z/) do |w, m|
    want = names(m[1])
    drawn = participants(w)
    held = boxes(w).map do |left, right, label|
      {label, drawn.select { |x, _, _| left <= x <= right }.map(&.[1])}
    end
    next if held.any? { |label, inside| label.nil? && inside == want }
    raise Failure.new("no unlabelled box holds exactly #{want.inspect}; boxes: #{held.inspect}")
  end

  step(/\Athe oracle's output contains "(.*)"\z/) do |w, m|
    text = output(w)
    next if text.includes?(m[1])
    raise Failure.new("the output does not contain #{m[1].inspect}: #{text.lines.first(12).inspect}")
  end

  step(/\Athe oracle's output does not contain "(.*)"\z/) do |w, m|
    text = output(w)
    next unless text.includes?(m[1])
    raise Failure.new("the output contains #{m[1].inspect}: #{text.lines.select(&.includes?(m[1])).inspect}")
  end

  step(/\Athe oracle writes (\d+) files\z/) do |w, m|
    run = w.primary
    raise Failure.new("`writes` reads file mode, and this scenario ran #{run.mode}") unless run.mode == "file"
    eq("the files written", run.files.size, m[1].to_i)
  end

  step(/\Athe oracle writes a file named "(.*)"\z/) do |w, m|
    run = w.primary
    raise Failure.new("`writes` reads file mode, and this scenario ran #{run.mode}") unless run.mode == "file"
    next if run.files.includes?(m[1])
    raise Failure.new("no file named #{m[1].inspect}; it wrote #{run.files.inspect}")
  end

  step(/\Athe oracle's output matches transcript (\d+) of (\S+\.md)\z/) do |w, m|
    OracleTranscript.find(m[2], m[1].to_i).check(w)
  end

  # README.md's geometry steps, each defined once in `geometry_steps.cr`
  # and run here on the World's `geometry`.
  GeometrySteps::DEFINITIONS.each do |d|
    step(d.pattern) do |w, m|
      begin
        d.body.call(w.geometry, m)
      rescue e : GeometrySteps::Failure | GeometrySteps::Unrecoverable
        raise Failure.new(e.message)
      end
    end
  end
end

require "./oracle_transcript"
