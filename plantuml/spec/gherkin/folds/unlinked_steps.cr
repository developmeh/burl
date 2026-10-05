require "../steps"

# The column step of `README.md`'s *Then, for the renderer*, read off
# `PlantUML::UnlinkedFold.columns`: the participants in drawing order,
# less the unlinked ones under `hide unlinked`.
module FeatureSteps
  # `the columns are, left to right: <id>, <id>, ...`, by id. The step
  # takes the whole slot, so a list it cannot read fails rather than
  # missing the pattern.
  renderer_step(/\Athe columns are, left to right: (.*)\z/) do |w, m|
    raise Failure.new("no `When it is laid out` ran before this step") unless w.laid_out?
    d = w.diagram!
    unless d.renderable?
      raise Failure.new("the layout is refused: complete? #{d.complete?}, unsupported: " +
                        d.unsupported.map { |u| "line #{u.line_number} #{u.construct.inspect}" }.join(", "))
    end
    expected = m[1].split(", ")
    if expected.any?(&.empty?)
      raise Failure.new("#{m[1].inspect} is not a list of ids separated by \", \"")
    end
    eq("columns, left to right", PlantUML::UnlinkedFold.columns(d).map(&.id), expected)
  end
end
