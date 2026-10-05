# The numbering fold's steps (README.md, *Then, for the renderer*: the
# four `numbered` lines), over `PlantUML::AutonumberFold`.
module FeatureSteps
  class World
    # The fold's result, computed once per scenario on first use.
    property numbering_fold : Hash(Int32, PlantUML::AutonumberFold::Number)? = nil
  end

  # The number the element at 0-based `index` took, or nil.
  #
  # A diagram the parser refused part of is not laid out at all, so the
  # step pends naming the refused lines rather than asserting a number
  # burl would never draw (`newpage`, D13). One that is only incomplete
  # is a failure: nothing was refused to explain it.
  def self.numbering_number(w : World, index : Int32) : PlantUML::AutonumberFold::Number?
    raise Failure.new("no `When it is laid out` ran before this step") unless w.laid_out?
    d = w.diagram!
    unless d.renderable?
      refused = d.unsupported.map { |u| "line #{u.line_number} #{u.construct.inspect}" }
      raise Failure.new("not renderable, and nothing was refused: complete? #{d.complete?}") if refused.empty?
      pending!("not renderable: the parser refuses #{refused.join(", ")}")
    end
    fold = w.numbering_fold ||= PlantUML::AutonumberFold.fold(d)
    fold[index]?
  end

  def self.numbering_message(w : World, n : Int32) : PlantUML::AutonumberFold::Number?
    msg = message(w, n)
    numbering_number(w, w.diagram!.elements.index!(&.same?(msg)))
  end

  # A formatter refusal leaves the step pending with the feature named
  # (plan 193's ruling: a DecimalFormat subset, the rest refused).
  def self.numbering_render(what : String, &) : String
    yield
  rescue e : PlantUML::AutonumberFold::NotImplemented
    pending!("#{what}: #{e.message}")
  end

  # A `<n>` slot. The regexes take the whole slot, as README.md writes
  # it, so a typo there fails here instead of pending as a step with no
  # definition.
  def self.numbering_int(m : Regex::MatchData, i : Int32) : Int32
    m[i].to_i32? || raise Failure.new("#{m[i].inspect} is not a number (step: #{m[0]})")
  end

  def self.numbering_numbered!(what : String, number : PlantUML::AutonumberFold::Number?) : PlantUML::AutonumberFold::Number
    number || raise Failure.new("#{what} is not numbered")
  end

  renderer_step(/\Amessage (.*) is numbered "(.*)"\z/) do |w, m|
    what = "message #{m[1]}"
    number = numbering_numbered!(what, numbering_message(w, numbering_int(m, 1)))
    eq("#{what}'s number as drawn", numbering_render(what) { number.text }, m[2])
  end

  renderer_step(/\Amessage (.*) is not numbered\z/) do |w, m|
    if number = numbering_message(w, numbering_int(m, 1))
      raise Failure.new("message #{m[1]} is numbered, value #{number.value} (#{number.dotted || number.format.inspect})")
    end
  end

  renderer_step(/\Amessage (.*)'s number markup is "(.*)"\z/) do |w, m|
    what = "message #{m[1]}"
    number = numbering_numbered!(what, numbering_message(w, numbering_int(m, 1)))
    eq("#{what}'s number markup", numbering_render(what) { number.markup }, m[2])
  end

  renderer_step(/\Athe return at element (.*) is numbered "(.*)"\z/) do |w, m|
    n = numbering_int(m, 1)
    element(w, n, PlantUML::Return)
    what = "the return at element #{n}"
    number = numbering_numbered!(what, numbering_number(w, n - 1))
    eq("#{what}'s number as drawn", numbering_render(what) { number.text }, m[2])
  end
end
