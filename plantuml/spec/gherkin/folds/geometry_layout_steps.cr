require "../steps"
require "../layout_geometry"

# The renderer's arm of the geometry steps (plan 318, decision F). Each
# step in `geometry_steps.cr` is registered here once more, as a
# renderer step. It runs the same definition the oracle's arm runs,
# handing it a `LayoutGeometry` of the shard's own layout after `When it
# is laid out`.
#
# **What slice 1 does not lay out is pending, never failed**, with the
# reason named: a diagram the layout refuses (`Layout::Refused`, naming
# the construct and line), and a ref that `LayoutGeometry` cannot read
# yet (`Unrecoverable`, naming the ref kind). A claim the layout can
# answer and gets wrong is a failure.
module FeatureSteps
  class World
    property layout_geometry_cache : LayoutGeometry? = nil
  end

  def self.layout_geometry(w : World) : LayoutGeometry
    raise Failure.new("no `When it is laid out` ran before this step") unless w.laid_out?
    if g = w.layout_geometry_cache
      return g
    end
    d = w.diagram!
    begin
      w.layout_geometry_cache = LayoutGeometry.new(PlantUML::Render::Layout.compute(d), d)
    rescue e : PlantUML::Render::Refused
      pending!("the layout refuses it: #{e.message}")
    end
  end

  GeometrySteps::DEFINITIONS.each do |d|
    renderer_step(d.pattern) do |w, m|
      begin
        d.body.call(layout_geometry(w), m)
      rescue e : GeometrySteps::Unrecoverable
        pending!(e.message.not_nil!)
      rescue e : GeometrySteps::Failure
        raise Failure.new(e.message.not_nil!)
      end
    end
  end
end
