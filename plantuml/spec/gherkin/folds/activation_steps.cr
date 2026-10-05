require "../steps"

# Step definitions for the activation fold's half of `README.md`'s
# *Then, for the renderer*: depth, bars, which message a `return`
# answers, create and destroy, and the layout's refusal. Each reads
# `PlantUML::ActivationFold.fold` over the parsed elements.
#
# Numbering is the README's: `message <n>` counts `Message` elements
# only, a `return` is named by its element index, both 1-based.
module FeatureSteps
  # The fold of a diagram that can be laid out. A refused diagram has no
  # bars and no answers to read, so a step that wants them fails, naming
  # the refusal.
  def self.activation_layout(w : World) : PlantUML::ActivationFold::Result
    raise Failure.new("no `When it is laid out` ran before this step") unless w.laid_out?
    d = w.diagram!
    unless d.renderable?
      raise Failure.new("the layout is refused: complete? #{d.complete?}, unsupported: " +
                        d.unsupported.map { |u| "line #{u.line_number} #{u.construct.inspect}" }.join(", "))
    end
    result = PlantUML::ActivationFold.fold(d.elements)
    if r = result.refusal
      raise Failure.new("the activation fold refuses element #{r.index + 1} as #{r.construct.inspect}: #{r.message}")
    end
    result
  end

  # A README `<n>` slot. The step takes the whole slot, so a typo in it
  # fails here, naming the text, rather than missing the pattern.
  def self.activation_int(m : Regex::MatchData, i : Int32) : Int32
    text = m[i]
    raise Failure.new("#{text.inspect} is not a number") unless text.matches?(/\A\d+\z/)
    text.to_i
  end

  # The 0-based element index of message `n`.
  def self.activation_message_index(w : World, n : Int32) : Int32
    msg = message(w, n)
    w.diagram!.elements.index!(&.same?(msg))
  end

  # The 0-based element index of the `return` at element `n`.
  def self.activation_return_index(w : World, n : Int32) : Int32
    element(w, n, PlantUML::Return)
    n - 1
  end

  # A README `<point>` as the fold's place: an element index, or nil for
  # `the start` and `the end`.
  def self.activation_point(w : World, text : String) : Int32?
    case text
    when "the start", "the end" then nil
    when /\Amessage (\d+)\z/    then activation_message_index(w, $1.to_i)
    when /\Athe return at element (\d+)\z/
      activation_return_index(w, $1.to_i)
    else
      raise Failure.new("#{text.inspect} is not a <point>: message <n>, the return at element <n>, the start or the end")
    end
  end

  # How a fold place reads in the README's terms, for a failure message.
  def self.activation_place(w : World, index : Int32?, open_end : String) : String
    return open_end unless index
    el = w.diagram!.elements[index]
    if el.is_a?(PlantUML::Message)
      "message #{w.diagram!.messages.index!(&.same?(el)) + 1}"
    elsif el.is_a?(PlantUML::Return)
      "the return at element #{index + 1}"
    else
      "element #{index + 1} (detached)"
    end
  end

  def self.activation_bars(w : World, bars : Array(PlantUML::ActivationFold::Bar)) : String
    return "none" if bars.empty?
    bars.map { |b|
      "#{activation_place(w, b.from, "the start")} to #{activation_place(w, b.to, "the end")}"
    }.join("; ")
  end

  renderer_step(/\Aparticipant "(.*)" has activation depth (.*) at message (.*)\z/) do |w, m|
    fold = activation_layout(w)
    participant(w, m[1])
    eq("activation depth of #{m[1]} at message #{m[3]}",
      fold.depth(m[1], activation_message_index(w, activation_int(m, 3))), activation_int(m, 2))
  end

  # One bar: it opens at the first point, and the event that closes it
  # is attached to the second (README.md, `<point>`).
  renderer_step(/\Aparticipant "(.*)" is active from (.*) to (.*)\z/) do |w, m|
    fold = activation_layout(w)
    participant(w, m[1])
    raise Failure.new("a bar cannot open at the end") if m[2] == "the end"
    raise Failure.new("a bar cannot close at the start") if m[3] == "the start"
    from = activation_point(w, m[2])
    to = activation_point(w, m[3])
    bars = fold.bars(m[1])
    next if bars.any? { |b|
              !b.from_detached && !b.to_detached &&
              b.from == from && b.to == to
            }
    raise Failure.new("#{m[1]} has no bar from #{m[2]} to #{m[3]}; its bars: #{activation_bars(w, bars)}")
  end

  renderer_step(/\Athe return at element (.*) answers message (.*)\z/) do |w, m|
    fold = activation_layout(w)
    got = fold.answers[activation_return_index(w, activation_int(m, 1))]?
    eq("what the return at element #{m[1]} answers",
      activation_place(w, got, "nothing"), "message #{activation_int(m, 2)}")
  end

  renderer_step(/\Athe return at element (.*) answers the return at element (.*)\z/) do |w, m|
    fold = activation_layout(w)
    activation_return_index(w, activation_int(m, 2))
    got = fold.answers[activation_return_index(w, activation_int(m, 1))]?
    eq("what the return at element #{m[1]} answers",
      activation_place(w, got, "nothing"), "the return at element #{activation_int(m, 2)}")
  end

  renderer_step(/\Aparticipant "(.*)" is created at message (.*)\z/) do |w, m|
    fold = activation_layout(w)
    participant(w, m[1])
    at = fold.creations.select { |_, p| p == m[1] }.keys
    eq("where #{m[1]} is created", at.map { |i| activation_place(w, i, "") },
      ["message #{activation_int(m, 2)}"])
  end

  renderer_step(/\Aparticipant "(.*)" is destroyed at message (.*)\z/) do |w, m|
    fold = activation_layout(w)
    participant(w, m[1])
    at = fold.events.select { |e| e.participant == m[1] && e.action.destroy? && e.attachment.anchored? }
    eq("where #{m[1]} is destroyed", at.map { |e| activation_place(w, e.attached_to, "") },
      ["message #{activation_int(m, 2)}"])
  end

  # The renderer's refusal: the activation fold refuses the diagram,
  # naming the construct. The parser turns that refusal into an
  # `Unsupported` whose detail starts with `REFUSAL_DETAIL`
  # (`Parser#refuse_activation_errors`). The refusal is read off that
  # element, or off a fold of the diagram in case one remains, and never
  # off another `Unsupported` that only happens to name the same
  # construct: `activate B-C` is a syntax refusal named "activate".
  renderer_step(/\Athe layout is refused naming "(.*)"\z/) do |w, m|
    d = w.diagram!
    named = d.unsupported
      .select(&.detail.try(&.starts_with?(PlantUML::ActivationFold::REFUSAL_DETAIL)))
      .map(&.construct)
    if r = PlantUML::ActivationFold.fold(d.elements).refusal
      named << r.construct
    end
    next if named.includes?(m[1])
    raise Failure.new("the layout is not refused naming #{m[1].inspect}; refusals name #{named.inspect}")
  end
end
