require "../../src/plantuml"
require "./reader"

# Step definitions for the parser half of `../../features/README.md`'s
# vocabulary: its `Given`, `When it is parsed`, and every line of
# *Then, for the parser*.
#
# Each definition is a hand-written regex over the step's text after
# its keyword, written to accept the text `features/pat.pl` accepts for
# that README line and to capture its placeholders. `features_spec.cr`
# checks the two readings agree over every step the feature files
# actually contain, in both directions.
#
# Numbering is the README's: `message <n>` counts `Message` elements
# only (`Diagram#messages`), `element <n>` counts every element, and
# both are 1-based. `participant "<id>"` is found by id.
#
# **Where the README and the parser leave a step's meaning open, the
# step raises `Undefined` naming what is open rather than picking a
# reading.** A guessed meaning would pass or fail scenarios for a reason
# nobody wrote down.
module FeatureSteps
  # The step ran and its claim is false.
  class Failure < Exception
  end

  # The step's meaning is not settled by the README or the parser.
  class Undefined < Exception
    def initialize(message : String)
      super("step meaning undefined: #{message}")
    end
  end

  # The state one scenario's steps share.
  class World
    property source : String? = nil
    property diagram : PlantUML::Diagram? = nil
    property error : Exception? = nil
    property? parsed = false
    # Set by `When it is laid out`. A fold keeps its own state here under
    # a property prefixed with its name (`activation_`, `group_`,
    # `numbering_`), in its own file: a reopened class silently replaces a
    # same-named property.
    property? laid_out = false
    property doc : String? = nil

    # The parsed diagram. A step that asserts against it cannot run
    # before `When it is parsed`, or after a parse that raised.
    def diagram! : PlantUML::Diagram
      raise Failure.new("no `When it is parsed` ran before this step") unless parsed?
      if e = error
        raise Failure.new("PlantUML.parse raised #{e.class}: #{e.message}")
      end
      diagram.not_nil!
    end

    def doc! : String
      doc || raise Failure.new("this step needs a docstring and has none")
    end
  end

  alias Body = World, Regex::MatchData -> Nil

  # Which README.md section a definition answers to.
  enum Side
    Parser
    Renderer
  end

  record Definition, pattern : Regex, body : Body, side : Side = Side::Parser

  DEFINITIONS = [] of Definition

  def self.step(pattern : Regex, &body : Body)
    DEFINITIONS << Definition.new(pattern, body)
  end

  # A step of *When it is laid out* or *Then, for the renderer*.
  def self.renderer_step(pattern : Regex, &body : Body)
    DEFINITIONS << Definition.new(pattern, body, Side::Renderer)
  end

  # Every definition whose pattern matches `text`. More than one is a bug
  # in this table, and `run` refuses it rather than taking the first.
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

  # Run one step. Raises `Failure` or `Undefined`; returns on success.
  def self.run(world : World, step : Gherkin::Step) : Nil
    found = matches(step.text)
    case found.size
    when 0
      raise Failure.new("no step definition matches `#{step}`")
    when 1
      world.doc = step.docstring
      definition, m = found.first
      definition.body.call(world, m)
    else
      raise Failure.new("#{found.size} step definitions match `#{step}`: " +
                        found.map(&.[0].pattern.source).join(", "))
    end
  end

  # ------------------------------------------------------------ helpers

  def self.eq(what : String, actual, expected) : Nil
    return if actual == expected
    raise Failure.new("#{what}: expected #{expected.inspect}, got #{actual.inspect}")
  end

  def self.short(value) : String
    value.class.name.sub("PlantUML::", "")
  end

  def self.describe(el : PlantUML::Element) : String
    "#{short(el)} from line #{el.line_number} #{el.source.strip.inspect}"
  end

  def self.listing(d : PlantUML::Diagram) : String
    d.elements.map_with_index { |el, i| "#{i + 1}=#{describe(el)}" }.join("; ")
  end

  def self.element(w : World, n : Int32) : PlantUML::Element
    d = w.diagram!
    unless 1 <= n <= d.elements.size
      raise Failure.new("element #{n}: the diagram has #{d.elements.size} elements (#{listing(d)})")
    end
    d.elements[n - 1]
  end

  def self.element(w : World, n : Int32, klass : T.class) : T forall T
    el = element(w, n)
    el.as?(T) || raise Failure.new(
      "element #{n} is a #{describe(el)}, not a #{T.name.sub("PlantUML::", "")} (#{listing(w.diagram!)})")
  end

  def self.message(w : World, n : Int32) : PlantUML::Message
    ms = w.diagram!.messages
    unless 1 <= n <= ms.size
      raise Failure.new("message #{n}: the diagram has #{ms.size} messages (#{listing(w.diagram!)})")
    end
    ms[n - 1]
  end

  def self.participant(w : World, id : String) : PlantUML::Participant
    d = w.diagram!
    d.participant?(id) || raise Failure.new(
      "no participant with id #{id.inspect}; ids are #{d.participants.map(&.id).inspect}")
  end

  def self.int(m : Regex::MatchData, i : Int32) : Int32
    m[i].to_i
  end

  # The head at the end a message points to. For an arrow that points
  # both ways it is the written right end, the `to` end (README.md,
  # "Ruled for the runner").
  def self.pointed_head(msg : PlantUML::Message) : PlantUML::Head
    case msg.arrow.direction
    in .left_to_right? then msg.arrow.right_head
    in .right_to_left? then msg.arrow.left_head
    in .bidirectional? then msg.arrow.right_head
    end
  end

  # ---------------------------------------------------------------- Given

  step(/\Athe diagram:?\z/) do |w, _|
    w.source = w.doc!
  end

  # ----------------------------------------------------------------- When

  step(/\Ait is parsed\z/) do |w, _|
    source = w.source || raise Failure.new("`When it is parsed` with no `Given the diagram:` before it")
    w.parsed = true
    begin
      w.diagram = PlantUML.parse(source)
    rescue e
      w.error = e
    end
  end

  # The parse, marked as laid out; nothing more. Each fold computes its
  # own result lazily, from its own file under `folds/`. A diagram the
  # parser refused is laid out all the same: whether that is a refused
  # layout or a step that cannot run is each Then's to say.
  renderer_step(/\Ait is laid out\z/) do |w, _|
    source = w.source || raise Failure.new("`When it is laid out` with no `Given the diagram:` before it")
    w.parsed = true
    w.laid_out = true
    begin
      w.diagram = PlantUML.parse(source)
    rescue e
      w.error = e
    end
  end

  # ---------------------------------------------- Then: the whole diagram

  step(/\Ait is renderable\z/) do |w, _|
    d = w.diagram!
    next if d.renderable?
    raise Failure.new("not renderable: complete? #{d.complete?}, unsupported: " +
                      d.unsupported.map { |u| "line #{u.line_number} #{u.construct.inspect}" }.join(", "))
  end

  step(/\Ait is not renderable\z/) do |w, _|
    d = w.diagram!
    raise Failure.new("renderable (complete, nothing unsupported): #{listing(d)}") if d.renderable?
  end

  step(/\Ait is refused naming "(.*)"\z/) do |w, m|
    d = w.diagram!
    next if d.unsupported.any? { |u| u.construct == m[1] }
    raise Failure.new("no Unsupported element names #{m[1].inspect}; constructs are " +
                      d.unsupported.map(&.construct).inspect)
  end

  step(/\Aline (\d+) is unsupported as "(.*)"\z/) do |w, m|
    d = w.diagram!
    n = int(m, 1)
    on_line = d.elements.select { |el| el.line_number == n }
    next if on_line.any? { |el| el.as?(PlantUML::Unsupported).try(&.construct) == m[2] }
    got = on_line.map { |el| el.as?(PlantUML::Unsupported).try { |u| "Unsupported #{u.construct.inspect}" } || describe(el) }
    raise Failure.new("line #{n}: expected Unsupported #{m[2].inspect}, got " +
                      (got.empty? ? "no element on that line" : got.join(", ")) +
                      " (unsupported: " + d.unsupported.map { |u| "line #{u.line_number} #{u.construct.inspect}" }.join(", ") + ")")
  end

  step(/\Aparsing raises "(.*)"\z/) do |w, m|
    raise Failure.new("no `When it is parsed` ran before this step") unless w.parsed?
    e = w.error || raise Failure.new("PlantUML.parse returned; expected it to raise #{m[1].inspect}")
    msg = e.message || ""
    raise Failure.new("PlantUML.parse raised #{e.class}: #{msg.inspect}, which does not contain #{m[1].inspect}") unless msg.includes?(m[1])
  end

  step(/\Athe diagram is titled "(.*)"\z/) do |w, m|
    eq("title", w.diagram!.title, m[1])
  end

  step(/\Athe diagram's title reads:?\z/) do |w, _|
    eq("title", w.diagram!.title, w.doc!)
  end

  step(/\Athe diagram is named "(.*)"\z/) do |w, m|
    eq("name", w.diagram!.name, m[1])
  end

  step(/\Athe diagram's (title|header|footer|caption) is empty\z/) do |w, m|
    d = w.diagram!
    value = case m[1]
            when "title"  then d.title
            when "header" then d.header
            when "footer" then d.footer
            else               d.caption
            end
    eq(m[1], value, "")
  end

  step(/\Athe diagram's (title|header|footer|caption|legend) is "(.*)"\z/) do |w, m|
    d = w.diagram!
    value = case m[1]
            when "title"  then d.title
            when "header" then d.header
            when "footer" then d.footer
            when "legend" then d.legend
            else               d.caption
            end
    eq(m[1], value, m[2])
  end

  # The legend's position words as its block opener wrote them, vertical
  # first; each word not written is nil (README.md). The step takes the
  # whole slot, so words it cannot read fail rather than missing the
  # pattern.
  step(/\Athe diagram's legend is placed (.*)\z/) do |w, m|
    d = w.diagram!
    pm = /\A(?:(top|bottom)(?: (left|right|center))?|(left|right|center))\z/.match(m[1])
    raise Failure.new("#{m[1].inspect} is not legend position words: [top|bottom] [left|right|center]") unless pm
    vertical = pm[1]?.try { |v| PlantUML::LegendVertical.parse(v) }
    horizontal = (pm[2]? || pm[3]?).try { |h| PlantUML::LegendHorizontal.parse(h) }
    eq("legend placement", {d.legend_vertical, d.legend_horizontal}, {vertical, horizontal})
  end

  step(/\Athe diagram's legend has no placement\z/) do |w, _|
    d = w.diagram!
    eq("legend placement", {d.legend_vertical, d.legend_horizontal}, {nil, nil})
  end

  step(/\Askinparam "(.*?)" is "(.*)"\z/) do |w, m|
    d = w.diagram!
    raise Failure.new("no skinparam #{m[1].inspect}; keys are #{d.skinparams.keys.inspect}") unless d.skinparams.has_key?(m[1])
    eq("skinparam #{m[1]}", d.skinparams[m[1]], m[2])
  end

  step(/\Askinparam "(.*?)" (affects|does not affect) layout\z/) do |w, m|
    d = w.diagram!
    sp = d.elements.compact_map(&.as?(PlantUML::Skinparam)).reverse.find { |s| s.key == m[1] }
    unless sp
      raise Failure.new("no Skinparam element with key #{m[1].inspect}; keys are " +
                        d.elements.compact_map(&.as?(PlantUML::Skinparam)).map(&.key).inspect)
    end
    eq("Skinparam #{m[1]} layout?", sp.layout?, m[2] == "affects")
  end

  step(/\Athe footbox is (hidden|shown)\z/) do |w, m|
    eq("footbox?", w.diagram!.footbox?, m[1] == "shown")
  end

  # --------------------------------------------------------- participants

  step(/\Athere are (\d+) participants\z/) do |w, m|
    d = w.diagram!
    eq("participant count (#{d.participants.map(&.id).inspect})", d.participants.size, int(m, 1))
  end

  step(/\Aparticipant "(.*?)" exists\z/) do |w, m|
    participant(w, m[1])
  end

  step(/\Aparticipant "(.*?)" does not exist\z/) do |w, m|
    if p = w.diagram!.participant?(m[1])
      raise Failure.new("participant #{m[1].inspect} exists (declared? #{p.declared?}, line #{p.line_number})")
    end
  end

  step(/\Aparticipant "(.*?)" is an? (\w+)\z/) do |w, m|
    kind = PlantUML::ParticipantKind.values.find { |k| k.keyword == m[2] }
    raise Failure.new("#{m[2].inspect} is not a participant kind") unless kind
    eq("kind of #{m[1].inspect}", participant(w, m[1]).kind, kind)
  end

  step(/\Aparticipant "(.*?)" is displayed as "(.*)"\z/) do |w, m|
    eq("name of #{m[1].inspect}", participant(w, m[1]).name, m[2])
  end

  step(/\Aparticipant "(.*?)" was (not )?declared\z/) do |w, m|
    eq("declared? of #{m[1].inspect}", participant(w, m[1]).declared?, m[2]?.nil?)
  end

  step(/\Aparticipant "(.*?)" is in box "(.*)"\z/) do |w, m|
    eq("box of #{m[1].inspect}", participant(w, m[1]).box, m[2])
  end

  step(/\Aparticipant "(.*?)" is in no box\z/) do |w, m|
    eq("box of #{m[1].inspect}", participant(w, m[1]).box, nil)
  end

  step(/\Aparticipant "(.*?)" has order (\d+)\z/) do |w, m|
    eq("order of #{m[1].inspect}", participant(w, m[1]).order, int(m, 2))
  end

  step(/\Aparticipant "(.*?)" has no order\z/) do |w, m|
    eq("order of #{m[1].inspect}", participant(w, m[1]).order, nil)
  end

  step(/\Aparticipant "(.*?)" has stereotype "(.*)"\z/) do |w, m|
    eq("stereotype of #{m[1].inspect}", participant(w, m[1]).stereotype, m[2])
  end

  step(/\Aparticipant "(.*?)" has colour "(.*)"\z/) do |w, m|
    eq("colour of #{m[1].inspect}", participant(w, m[1]).color, m[2])
  end

  step(/\Athe participants are ordered (.+)\z/) do |w, m|
    eq("participant order", w.diagram!.participants.map(&.id), m[1].split(", "))
  end

  # ------------------------------------------------------------- messages

  step(/\Athere are (\d+) messages\z/) do |w, m|
    eq("message count", w.diagram!.messages.size, int(m, 1))
  end

  # `from` and `to` are the parser's fields: the name written left of the
  # arrow and the name written right of it, whichever way it points.
  # That is the reading the feature files use (03's D13 scenarios).
  step(/\Amessage (\d+) goes from "(.*?)" to "(.*)"\z/) do |w, m|
    msg = message(w, int(m, 1))
    eq("message #{m[1]} from/to", {msg.from, msg.to}, {m[2], m[3]})
  end

  step(/\Amessage (\d+) is labelled "(.*)"\z/) do |w, m|
    eq("label of message #{m[1]}", message(w, int(m, 1)).label, m[2])
  end

  step(/\Amessage (\d+) has no label\z/) do |w, m|
    eq("label of message #{m[1]}", message(w, int(m, 1)).label, nil)
  end

  step(/\Amessage (\d+) is (solid|dotted)\z/) do |w, m|
    expected = m[2] == "solid" ? PlantUML::LineStyle::Solid : PlantUML::LineStyle::Dotted
    eq("style of message #{m[1]}", message(w, int(m, 1)).arrow.style, expected)
  end

  step(/\Amessage (\d+) points (right|left|both ways)\z/) do |w, m|
    expected = case m[2]
               when "right" then PlantUML::Direction::LeftToRight
               when "left"  then PlantUML::Direction::RightToLeft
               else              PlantUML::Direction::Bidirectional
               end
    eq("direction of message #{m[1]}", message(w, int(m, 1)).arrow.direction, expected)
  end

  step(/\Amessage (\d+) has an? (normal|thin|none) head\z/) do |w, m|
    expected = case m[2]
               when "normal" then PlantUML::Head::Open
               when "thin"   then PlantUML::Head::Thin
               else               PlantUML::Head::None
               end
    msg = message(w, int(m, 1))
    eq("head of message #{m[1]} (#{msg.arrow.raw})", pointed_head(msg), expected)
  end

  step(/\Amessage (\d+) has an? (top|bottom) half head\z/) do |w, m|
    expected = m[2] == "top" ? PlantUML::Head::HalfTop : PlantUML::Head::HalfBottom
    msg = message(w, int(m, 1))
    eq("head of message #{m[1]} (#{msg.arrow.raw})", pointed_head(msg), expected)
  end

  # Source and target are the arrow's written left and right ends, the
  # same ends `from` and `to` name.
  step(/\Amessage (\d+) has an? (cross|circle) at the (source|target)\z/) do |w, m|
    expected = m[2] == "cross" ? PlantUML::Head::Cross : PlantUML::Head::Circle
    msg = message(w, int(m, 1))
    actual = m[3] == "source" ? msg.arrow.left_head : msg.arrow.right_head
    eq("#{m[3]} end of message #{m[1]} (#{msg.arrow.raw})", actual, expected)
  end

  step(/\Amessage (\d+) is a self-message\z/) do |w, m|
    msg = message(w, int(m, 1))
    raise Failure.new("message #{m[1]} goes from #{msg.from.inspect} to #{msg.to.inspect}") unless msg.self_message?
  end

  # `[` is the left edge and `]` the right; a message starts at its
  # `from` and ends at its `to` (03's D13: `]<- A` starts at the right edge).
  step(/\Amessage (\d+) (starts|ends) at the (left|right) edge\z/) do |w, m|
    msg = message(w, int(m, 1))
    actual = m[2] == "starts" ? msg.from : msg.to
    eq("#{m[2] == "starts" ? "from" : "to"} of message #{m[1]}", actual, m[3] == "left" ? "[" : "]")
  end

  step(/\Amessage (\d+) (activates|deactivates|creates|destroys) the target\z/) do |w, m|
    msg = message(w, int(m, 1))
    actual = case m[2]
             when "activates"   then msg.activates?
             when "deactivates" then msg.deactivates?
             when "creates"     then msg.creates?
             else                    msg.destroys?
             end
    eq("#{m[2]} flag of message #{m[1]} (#{msg.source.strip.inspect})", actual, true)
  end

  # ------------------------------------------------------------- elements

  step(/\Aelement (\d+) is an? (\w+)\z/) do |w, m|
    el = element(w, int(m, 1))
    next if short(el) == m[2]
    raise Failure.new("element #{m[1]} is a #{describe(el)}, not a #{m[2]} (#{listing(w.diagram!)})")
  end

  step(/\Athe lifeline at element (\d+) (activates|deactivates|destroys|creates) "(.*)"\z/) do |w, m|
    l = element(w, int(m, 1), PlantUML::Lifeline)
    expected = case m[2]
               when "activates"   then PlantUML::Lifeline::Action::Activate
               when "deactivates" then PlantUML::Lifeline::Action::Deactivate
               when "destroys"    then PlantUML::Lifeline::Action::Destroy
               else                    PlantUML::Lifeline::Action::Create
               end
    eq("lifeline at element #{m[1]}", {l.action, l.target}, {expected, m[3]})
  end

  step(/\Athe lifeline at element (\d+) has colour "(.*)"\z/) do |w, m|
    eq("colour of lifeline at element #{m[1]}", element(w, int(m, 1), PlantUML::Lifeline).color, m[2])
  end

  step(/\Athe lifeline at element (\d+) has no colour\z/) do |w, m|
    eq("colour of lifeline at element #{m[1]}", element(w, int(m, 1), PlantUML::Lifeline).color, nil)
  end

  step(/\Athe return at element (\d+) is labelled "(.*)"\z/) do |w, m|
    eq("label of return at element #{m[1]}", element(w, int(m, 1), PlantUML::Return).label, m[2])
  end

  step(/\Athe return at element (\d+) has no label\z/) do |w, m|
    eq("label of return at element #{m[1]}", element(w, int(m, 1), PlantUML::Return).label, nil)
  end

  # ---------------------------------------------------------------- notes

  step(/\Athe note at element (\d+) is placed (left|right|over) "([^"]*)"\z/) do |w, m|
    note = element(w, int(m, 1), PlantUML::Note)
    expected = case m[2]
               when "left"  then PlantUML::NotePosition::LeftOf
               when "right" then PlantUML::NotePosition::RightOf
               else              PlantUML::NotePosition::Over
               end
    eq("placement of note at element #{m[1]}", {note.position, note.participants}, {expected, [m[3]]})
  end

  step(/\Athe note at element (\d+) is placed over "([^"]*)" and "([^"]*)"\z/) do |w, m|
    note = element(w, int(m, 1), PlantUML::Note)
    eq("placement of note at element #{m[1]}", {note.position, note.participants},
      {PlantUML::NotePosition::Over, [m[2], m[3]]})
  end

  step(/\Athe note at element (\d+) is placed (left|right) with no participant\z/) do |w, m|
    note = element(w, int(m, 1), PlantUML::Note)
    expected = m[2] == "left" ? PlantUML::NotePosition::Left : PlantUML::NotePosition::Right
    eq("placement of note at element #{m[1]}", {note.position, note.participants}, {expected, [] of String})
  end

  step(/\Athe note at element (\d+) reads:?\z/) do |w, m|
    eq("text of note at element #{m[1]}", element(w, int(m, 1), PlantUML::Note).text, w.doc!)
  end

  step(/\Athe note at element (\d+) is an? (rectangle|hexagon|note)\z/) do |w, m|
    expected = case m[2]
               when "rectangle" then PlantUML::NoteShape::Rectangle
               when "hexagon"   then PlantUML::NoteShape::Hexagon
               else                  PlantUML::NoteShape::Folded
               end
    eq("shape of note at element #{m[1]}", element(w, int(m, 1), PlantUML::Note).shape, expected)
  end

  step(/\Athe note at element (\d+) has colour "(.*)"\z/) do |w, m|
    eq("colour of note at element #{m[1]}", element(w, int(m, 1), PlantUML::Note).color, m[2])
  end

  step(/\Athe note at element (\d+) has (\d+) body lines?\z/) do |w, m|
    eq("body lines of note at element #{m[1]}", element(w, int(m, 1), PlantUML::Note).body_lines, int(m, 2))
  end

  step(/\Athe note at element (\d+) has link "(.*)"\z/) do |w, m|
    eq("link of note at element #{m[1]}", element(w, int(m, 1), PlantUML::Note).url, m[2])
  end

  # -------------------------------------------------------------- refs

  step(/\Athe ref at element (\d+) is over (.+)\z/) do |w, m|
    eq("participants of ref at element #{m[1]}", element(w, int(m, 1), PlantUML::Ref).participants, m[2].split(", "))
  end

  step(/\Athe ref at element (\d+) reads:?\z/) do |w, m|
    eq("text of ref at element #{m[1]}", element(w, int(m, 1), PlantUML::Ref).text, w.doc!)
  end

  step(/\Athe ref at element (\d+) has colour "(.*)"\z/) do |w, m|
    eq("colour of ref at element #{m[1]}", element(w, int(m, 1), PlantUML::Ref).color, m[2])
  end

  # --------------------------------------------------------------- groups

  step(/\Athe group at element (\d+) is an? (\S+) labelled "(.*)"\z/) do |w, m|
    kind = PlantUML::GroupKind.values.find { |k| k.keyword == m[2] }
    raise Failure.new("#{m[2].inspect} is not a group kind") unless kind
    g = element(w, int(m, 1), PlantUML::GroupStart)
    eq("group at element #{m[1]}", {g.kind, g.label}, {kind, m[3]})
  end

  step(/\Athe group at element (\d+) has second label "(.*)"\z/) do |w, m|
    eq("second label of group at element #{m[1]}", element(w, int(m, 1), PlantUML::GroupStart).secondary_label, m[2])
  end

  step(/\Athe group at element (\d+) has no label\z/) do |w, m|
    eq("label of group at element #{m[1]}", element(w, int(m, 1), PlantUML::GroupStart).label, nil)
  end

  step(/\Athe else at element (\d+) is labelled "(.*)"\z/) do |w, m|
    eq("label of else at element #{m[1]}", element(w, int(m, 1), PlantUML::GroupElse).label, m[2])
  end

  step(/\Athe else at element (\d+) has no label\z/) do |w, m|
    eq("label of else at element #{m[1]}", element(w, int(m, 1), PlantUML::GroupElse).label, nil)
  end

  step(/\Athe divider at element (\d+) reads "(.*)"\z/) do |w, m|
    eq("text of divider at element #{m[1]}", element(w, int(m, 1), PlantUML::Divider).text, m[2])
  end

  step(/\Athe divider at element (\d+) has no text\z/) do |w, m|
    eq("text of divider at element #{m[1]}", element(w, int(m, 1), PlantUML::Divider).text, "")
  end

  step(/\Athe newpage at element (\d+) is titled "(.*)"\z/) do |w, m|
    eq("title of newpage at element #{m[1]}", element(w, int(m, 1), PlantUML::Newpage).title, m[2])
  end

  step(/\Athe newpage at element (\d+) has no title\z/) do |w, m|
    eq("title of newpage at element #{m[1]}", element(w, int(m, 1), PlantUML::Newpage).title, nil)
  end

  step(/\Athe spacer at element (\d+) is an? (delay|gap) of (\d+) pixels\z/) do |w, m|
    s = element(w, int(m, 1), PlantUML::Spacer)
    kind = m[2] == "delay" ? PlantUML::Spacer::Kind::Delay : PlantUML::Spacer::Kind::Gap
    eq("spacer at element #{m[1]}", {s.kind, s.pixels}, {kind, int(m, 3)})
  end

  step(/\Athe spacer at element (\d+) is an? (delay|gap)\z/) do |w, m|
    kind = m[2] == "delay" ? PlantUML::Spacer::Kind::Delay : PlantUML::Spacer::Kind::Gap
    eq("kind of spacer at element #{m[1]}", element(w, int(m, 1), PlantUML::Spacer).kind, kind)
  end

  step(/\Athe delay at element (\d+) reads "(.*)"\z/) do |w, m|
    s = element(w, int(m, 1), PlantUML::Spacer)
    eq("delay at element #{m[1]}", {s.kind, s.text}, {PlantUML::Spacer::Kind::Delay, m[2]})
  end

  # ----------------------------------------------------------- autonumber

  step(/\Athe autonumber at element (\d+) starts at (\d+)\z/) do |w, m|
    eq("start of autonumber at element #{m[1]}", element(w, int(m, 1), PlantUML::Autonumber).start, int(m, 2))
  end

  # A dotted start (`1.1.1`, `1-2`), compared as the reference
  # implementation prints it: leading zeros gone, separators verbatim.
  step(/\Athe autonumber at element (\d+) starts at (\d+[^\d\s]\S*)\z/) do |w, m|
    eq("start of autonumber at element #{m[1]}", element(w, int(m, 1), PlantUML::Autonumber).start_number, m[2])
  end

  step(/\Athe autonumber at element (\d+) steps by (\d+)\z/) do |w, m|
    eq("increment of autonumber at element #{m[1]}", element(w, int(m, 1), PlantUML::Autonumber).increment, int(m, 2))
  end

  step(/\Athe autonumber at element (\d+) (stops|resumes)\z/) do |w, m|
    expected = m[2] == "stops" ? PlantUML::Autonumber::Action::Stop : PlantUML::Autonumber::Action::Resume
    eq("action of autonumber at element #{m[1]}", element(w, int(m, 1), PlantUML::Autonumber).action, expected)
  end

  step(/\Athe autonumber at element (\d+) is an? (start|stop|resume|inc)\z/) do |w, m|
    a = element(w, int(m, 1), PlantUML::Autonumber)
    eq("action of autonumber at element #{m[1]}", a.action.to_s.downcase, m[2])
  end

  # The last `Autonumber` element before the end of the diagram
  # (README.md, "Ruled for the runner").
  step(/\Athe autonumber format is "(.*)"\z/) do |w, m|
    last = w.diagram!.elements.compact_map(&.as?(PlantUML::Autonumber)).last?
    raise Failure.new("the diagram has no autonumber") unless last
    eq("format of the last autonumber (#{describe(last)})", last.format, m[1])
  end
end
