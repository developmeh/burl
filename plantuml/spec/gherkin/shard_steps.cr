require "spec"
require "./reader"
require "./shard_transcript"

# Step definitions for the shard half of `../../features/README.md`'s
# text-art vocabulary: `When it is run through the shard` and *Then, for
# the shard*. They draw with `PlantUML::Txt` (plan 318, slice 11), the
# shard's `-tutxt`; `../shard_features_spec.cr` is the runner.
#
# A separate table, as `OracleSteps` is: no step text is shared with the
# parser's or the oracle's, and the parser runner holds its table to the
# README's parser and renderer groups only. `When it is run through the
# shard as svg` is reserved for the SVG renderer (burl-fb) and is not
# defined here.
#
# **The shard's output is its text art's lines**, every page's, in order.
# The rule the CLI draws between pages (slice 7) is not part of it yet.
#
# A diagram the text art does not draw yet raises `PlantUML::Txt::
# NotDrawn` at the `When`, and the step is pending, naming the construct:
# the pending count is the text art's remaining work, never a failure.
module ShardSteps
  # The step ran and its claim is false.
  class Failure < Exception
  end

  # The state one scenario's steps share.
  class World
    property source : String? = nil
    property lines : Array(String)? = nil
    property doc : String? = nil

    def source! : String
      source || raise Failure.new("no `Given the diagram:` before this step")
    end

    def lines! : Array(String)
      lines || raise Failure.new("no `When it is run through the shard` before this step")
    end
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
      raise Failure.new("no shard step definition matches `#{step}`")
    when 1
      world.doc = step.docstring
      definition, m = found.first
      definition.body.call(world, m)
    else
      raise Failure.new("#{found.size} shard step definitions match `#{step}`")
    end
  end

  # The pending reason for a transcript the shard's step cannot compare,
  # or nil. Settled from the documents alone, before anything is drawn.
  def self.transcript_reason(file : String, number : String) : String?
    pics = TxtTranscripts.transcript(file, number)
    return "T#{number} of #{file} records no utxt picture, fragment or row" if pics.empty?
    return "T#{number} of #{file}: its source is not a fence of its transcript" unless pics.first.source
    if why = TxtTranscripts.differs(file, number)
      return "T#{number} of #{file}: #{why}"
    end
    nil
  end

  # ------------------------------------------------------------- steps

  step(/\Athe diagram:?\z/) do |w, _|
    w.source = w.doc || raise Failure.new("`Given the diagram:` has no docstring")
  end

  step(/\Ait is run through the shard\z/) do |w, _|
    diagram = PlantUML.parse(w.source!)
    begin
      w.lines = PlantUML::Txt.render(diagram).flatten
    rescue e : PlantUML::Txt::NotDrawn
      pending!(e.message)
    end
  end

  # Every utxt picture and fragment of the transcript, against the text
  # art, after its source against the scenario's. The transcript's other
  # claims -- exit codes, SVG reductions, stderr -- are the oracle's runs,
  # not the text art, and are not read here.
  step(/\Athe shard's output matches transcript (\d+) of (\S+\.md)\z/) do |w, m|
    if why = transcript_reason(m[2], m[1])
      pending!(why)
    end
    pics = TxtTranscripts.transcript(m[2], m[1])
    want_source = pics.first.source.not_nil!
    unless want_source == w.source!.chomp
      raise Failure.new("T#{m[1]} of #{m[2]}: its source is not the scenario's:\n#{want_source}\n--- the scenario's:\n#{w.source!}")
    end
    lines = w.lines!
    # A transcript that records several diagrams (05 T112) claims, for
    # this scenario, only the pictures of its own source.
    pics.select(&.source.==(want_source)).each do |pic|
      what = "T#{m[1]} of #{m[2]}, the #{pic.row ? "row" : pic.fragment ? "fragment" : "picture"} at line #{pic.line}"
      if why = TxtTranscripts.compare(pic, lines)
        raise Failure.new("#{what}: #{why}")
      end
    end
  end

  step(/\Athe shard's output contains "(.*)"\z/) do |w, m|
    next if w.lines!.any?(&.includes?(m[1]))
    raise Failure.new("no line of the text art contains #{m[1].inspect}:\n#{w.lines!.join('\n')}")
  end
end
