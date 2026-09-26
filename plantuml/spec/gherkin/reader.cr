# A minimal Gherkin reader for `../features/*.feature`.
#
# It reads the subset those files are written in and refuses the rest
# by name, rather than half-implementing it: a construct read wrongly
# would run a scenario that is not the one on the page, and nothing
# downstream could tell.
#
# Read: `Feature:` (exactly one per file; its description lines are
# ignored), `Scenario:`, tag lines (`@a @b`, accumulated onto the next
# `Scenario:`, and a tag line above `Feature:` is inherited by every
# scenario), steps under `Given` / `When` / `Then` / `And` / `But` / `*`
# (the last three take the keyword of the step before them), `"""` and
# ```` ``` ```` docstrings, and `#` comment lines.
#
# Refused, because no feature file uses them: `Background:`,
# `Scenario Outline:` / `Scenario Template:`, `Examples:` /
# `Scenarios:`, `Rule:`, and data tables (a `|` line outside a
# docstring). Grep before adding one; the day a file needs it, this is
# where it goes.
module Gherkin
  # A feature file this reader will not read, with the line that stopped it.
  class Error < Exception
    getter path : String
    getter line : Int32

    def initialize(@path, @line, message)
      super("#{@path}:#{@line}: #{message}")
    end
  end

  # One step, with its keyword resolved: an `And` or `But` carries the
  # keyword of the step before it.
  struct Step
    getter keyword : String
    getter written : String
    getter text : String
    getter line : Int32
    getter docstring : String?

    def initialize(@keyword, @written, @text, @line, @docstring = nil)
    end

    def with_docstring(doc : String) : Step
      Step.new(@keyword, @written, @text, @line, doc)
    end

    def to_s(io : IO) : Nil
      io << @written << ' ' << @text
    end
  end

  class Scenario
    getter title : String
    getter line : Int32
    getter tags : Array(String)
    getter steps = [] of Step

    def initialize(@title, @line, @tags)
    end

    def tag?(name : String) : Bool
      @tags.includes?(name)
    end
  end

  class Feature
    getter path : String
    getter title : String
    getter line : Int32
    getter tags : Array(String)
    getter scenarios = [] of Scenario

    def initialize(@path, @title, @line, @tags)
    end
  end

  STEP_KEYWORDS = {"Given", "When", "Then", "And", "But", "*"}
  REFUSED       = {
    "Background"        => "Background",
    "Scenario Outline"  => "Scenario Outline",
    "Scenario Template" => "Scenario Outline",
    "Examples"          => "Examples",
    "Scenarios"         => "Examples",
    "Rule"              => "Rule",
  }

  def self.read_file(path : String) : Feature
    parse(File.read(path), path)
  end

  def self.parse(source : String, path : String = "(string)") : Feature
    Reader.new(source, path).read
  end

  # :nodoc:
  class Reader
    DOC_OPEN = /\A(\s*)("""|```)(.*)\z/

    def initialize(@source : String, @path : String)
      @lines = @source.lines
      @feature = nil.as(Feature?)
      @scenario = nil.as(Scenario?)
      @tags = [] of String
      @previous_keyword = nil.as(String?)
    end

    def read : Feature
      index = 0
      while index < @lines.size
        raw = @lines[index]
        number = index + 1
        index += 1
        text = raw.strip
        next if text.empty? || text.starts_with?('#')

        if m = DOC_OPEN.match(raw)
          index = docstring(m, number, index)
          next
        end

        if text.starts_with?('@')
          text.split(/\s+/).each do |tag|
            refuse(number, "a tag must start with @: #{tag.inspect}") unless tag.starts_with?('@') && tag.size > 1
            @tags << tag[1..]
          end
          next
        end

        if text.starts_with?('|')
          refuse(number, "data tables are not supported by this reader (no feature file used one when it was written)")
        end

        if m = /\A([A-Za-z ]+):\s*(.*)\z/.match(text)
          keyword = m[1]
          if kind = REFUSED[keyword]?
            refuse(number, "#{kind} is not supported by this reader (no feature file used one when it was written)")
          end
          case keyword
          when "Feature"
            refuse(number, "a second Feature in one file") if @feature
            @feature = Feature.new(@path, m[2], number, take_tags)
            next
          when "Scenario", "Example"
            feature = @feature || refuse(number, "Scenario before any Feature")
            scenario = Scenario.new(m[2], number, feature.tags + take_tags)
            feature.scenarios << scenario
            @scenario = scenario
            @previous_keyword = nil
            next
          end
        end

        if m = /\A(Given|When|Then|And|But|\*)\s+(.*)\z/.match(text)
          step(m[1], m[2].rstrip, number)
          next
        end

        # Anything else is description text: legal under a Feature
        # before its first scenario, and nowhere else.
        if @scenario || @feature.nil?
          refuse(number, "not a line of Gherkin: #{text.inspect}")
        end
      end

      refuse(@lines.size, "tag line with nothing after it") unless @tags.empty?
      @feature || refuse(1, "no Feature")
    end

    private def take_tags : Array(String)
      tags = @tags
      @tags = [] of String
      tags
    end

    private def step(written : String, text : String, number : Int32)
      scenario = @scenario || refuse(number, "step outside a Scenario")
      refuse(number, "tags on a step") unless @tags.empty?
      keyword = if written.in?("And", "But", "*")
                  @previous_keyword || refuse(number, "#{written} with no step before it")
                else
                  written
                end
      @previous_keyword = keyword
      scenario.steps << Step.new(keyword, written, text, number)
    end

    # A docstring belongs to the step right before it. Each content line
    # loses up to as much leading whitespace as the opening delimiter was
    # indented by -- Gherkin's rule, which keeps any deeper indentation
    # verbatim -- and an escaped delimiter (`\"\"\"`) is unescaped.
    private def docstring(m : Regex::MatchData, number : Int32, index : Int32) : Int32
      indent = m[1].size
      delimiter = m[2]
      scenario = @scenario || refuse(number, "docstring outside a Scenario")
      last = scenario.steps.last? || refuse(number, "docstring with no step before it")
      refuse(number, "a step can carry only one docstring") if last.docstring

      body = [] of String
      loop do
        refuse(number, "docstring opened here is never closed") if index >= @lines.size
        line = @lines[index]
        index += 1
        break if line.strip == delimiter
        cut = 0
        while cut < indent && cut < line.size && line[cut].whitespace?
          cut += 1
        end
        body << line[cut..].gsub(delimiter == %(""") ? %(\\"\\"\\") : "\\`\\`\\`", delimiter)
      end
      scenario.steps[-1] = last.with_docstring(body.join('\n'))
      index
    end

    private def refuse(number : Int32, message : String) : NoReturn
      raise Error.new(@path, number, message)
    end
  end
end
