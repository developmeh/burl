require "../../src/plantuml/render"
require "./geometry_steps"

# What a `<ref>` is on the shard's own layout: the renderer's arm of the
# geometry steps (plan 318, decision F: "Both"). `OracleGeometry` reads
# refs back out of drawn SVG; this one reads them straight off the
# `Layout` the SVG is drawn from, so no recovery rule stands between a
# ref and its value -- which is also why it can read, once a slice lays
# it out, what the SVG draws nowhere (a row, a glyph head's size).
#
# **Refs are a registry, by ref kind.** This file reads the column refs
# (head, footbox, lifeline) and the diagram's edges; each tile kind's
# refs live in `layout_refs/` beside it (`message.cr`: the arrow), so a
# slice adds a ref kind without editing this file. A kind nobody has
# registered is `Unrecoverable`, naming it, and the step that asked is
# pending rather than failed.
class LayoutGeometry < GeometrySteps::Geometry
  alias Span = GeometrySteps::Span
  alias Box = GeometrySteps::Box
  alias Reader = LayoutGeometry, GeometrySteps::Ref -> GeometrySteps::Box?

  READERS = {} of String => Reader

  # A ref kind's reader: the ref's box on the canvas, or nil if the
  # layout does not draw it.
  def self.ref(kind : String, &reader : Reader) : Nil
    READERS[kind] = reader
  end

  getter layout : PlantUML::Render::Layout
  getter diagram : PlantUML::Diagram

  def initialize(@layout, @diagram)
  end

  def size : {Float64, Float64}
    {@layout.width_px.to_f, @layout.height_px.to_f}
  end

  def column(id : String) : PlantUML::Render::Column
    @layout.columns.find(&.participant.id.==(id)) || raise GeometrySteps::Failure.new("no column for #{id.inspect}")
  end

  # Message n as drawn (README.md counts `Message` elements only).
  def draw(n : Int32) : PlantUML::Render::MessageDraw
    msg = @diagram.messages[n - 1]? || raise GeometrySteps::Failure.new("message #{n}: the parser has #{@diagram.messages.size}")
    @layout.messages.find(&.message.same?(msg)) || raise GeometrySteps::Failure.new("message #{n} is not laid out")
  end

  def self.rect(r : PlantUML::Render::Rect) : Box
    Box.new(Span.new(r.x, r.right), Span.new(r.y, r.bottom))
  end

  def label_lines(n : Int32) : Int32
    msg = @diagram.messages[n - 1]? || raise GeometrySteps::Failure.new("message #{n}: the parser has #{@diagram.messages.size}")
    labels = @layout.messages.find(&.message.same?(msg)).try(&.labels) ||
             @layout.self_messages.find(&.message.same?(msg)).try(&.labels) ||
             raise GeometrySteps::Failure.new("message #{n} is not laid out")
    labels.reject(&.bold).map(&.y).uniq.size
  end

  def base_box(ref : GeometrySteps::Ref) : Box?
    reader = READERS[ref.kind]? || raise GeometrySteps::Unrecoverable.new("#{ref.text}: the layout has no #{ref.kind} yet (plan 318)")
    reader.call(self, ref)
  end

  ref("head") { |g, r| rect(g.column(r.name.not_nil!).head) }
  ref("footbox") { |g, r| g.column(r.name.not_nil!).foot.try { |f| rect(f) } }

  ref("lifeline") do |g, r|
    c = g.column(r.name.not_nil!)
    Box.new(Span.new(c.x, c.x), Span.new(c.top, c.bottom))
  end

  # The drawn content's border: the least x and y of every head and
  # message, as `OracleGeometry` reads it off the SVG.
  ref("diagram left") do |g, _|
    xs = g.layout.columns.map(&.head.x) + g.layout.messages.flat_map { |m| m.head.map(&.[0]) + [m.shaft[0], m.shaft[1]] } +
         g.layout.self_messages.flat_map { |m| m.legs.flat_map { |l| [l[0], l[2]] } }
    Box.new(Span.new(xs.min, xs.min), nil)
  end

  ref("diagram top") do |g, _|
    ys = g.layout.columns.map(&.head.y)
    Box.new(nil, Span.new(ys.min, ys.min))
  end
end

require "./layout_refs/*"
