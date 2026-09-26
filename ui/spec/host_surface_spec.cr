require "./spec_helper"
require "../src/burl_ui/host_surface"
require "./recording_canvas"

# `HostSurface` declares the two offer strips through the composition kit
# (#571 slice 3). It owns their names and regions; the drawing is still
# `App`'s. A strip covers nothing, so it declares no `.border` ring,
# which is what keeps region-drawn-check's rule 5 from reading it as a
# covering panel.
private class FakeHost
  include Burl::UI::HostSurface::Host

  getter log = [] of String

  def host_surface_draw(id : Burl::UI::HostSurface::Id) : Nil
    @log << "draw #{id}"
  end

  property body_region : String? = nil

  def host_body_region_name : String?
    @body_region
  end
end

private RECT = RaylibCompose::Rect.new(0, 402, 800, 28)

describe Burl::UI::HostSurface do
  it "declares its own name and then `panel`, over exactly the rectangle it is handed" do
    got = [] of {String, {Int32, Int32, Int32, Int32}}
    Burl::UI::HostSurface.new(FakeHost.new, Burl::UI::HostSurface::Id::GuidanceOffer)
      .each_region(RECT) { |n, r| got << {n, r.to_tuple} }
    got.should eq [{"panel.guidance_offer", {0, 402, 800, 28}}, {"panel", {0, 402, 800, 28}}]
  end

  # The two in-body cards (#571 slice 4): the conflict hover card declares
  # its own name only -- `body.`, a card that covers nothing -- and the link
  # picker declares nothing, having never had a region.
  it "declares the hover card under its own name only, and nothing for the link picker" do
    got = [] of {String, {Int32, Int32, Int32, Int32}}
    Burl::UI::HostSurface.new(FakeHost.new, Burl::UI::HostSurface::Id::ConflictHover)
      .each_region(RECT) { |n, r| got << {n, r.to_tuple} }
    got.should eq [{"body.conflict_hover", {0, 402, 800, 28}}]
    none = [] of String
    Burl::UI::HostSurface.new(FakeHost.new, Burl::UI::HostSurface::Id::LinkPicker)
      .each_region(RECT) { |n, _| none << n }
    none.should be_empty
  end

  # The three panes and the divider (#571 slice 5): each declares its
  # whole rectangle under the name `#layout_regions` gave it, and the
  # body pane's name is the host's state -- `body.results`, `body`, or
  # no region at all while nothing is shown there.
  it "declares each pane and the divider under the name it had, and the body under the host's current name" do
    {
      Burl::UI::HostSurface::Id::TreePane    => "tree",
      Burl::UI::HostSurface::Id::Divider     => "divider",
      Burl::UI::HostSurface::Id::ContextPane => "context",
    }.each do |id, name|
      got = [] of {String, {Int32, Int32, Int32, Int32}}
      Burl::UI::HostSurface.new(FakeHost.new, id).each_region(RECT) { |n, r| got << {n, r.to_tuple} }
      got.should eq [{name, RECT.to_tuple}]
    end
    host = FakeHost.new
    body = Burl::UI::HostSurface.new(host, Burl::UI::HostSurface::Id::BodyPane)
    [nil, "body", "body.results"].each do |state|
      host.body_region = state
      got = [] of String
      body.each_region(RECT) { |n, _| got << n }
      got.should eq(state ? [state] : [] of String)
      # `#name` agrees with the region in every state (the support seat,
      # on slice 5), and is the pane's own `body` when it declares none.
      body.name.should eq(state || "body")
    end
  end

  it "names the shader offer as its region was named" do
    Burl::UI::HostSurface.new(FakeHost.new, Burl::UI::HostSurface::Id::ShaderOffer).name
      .should eq "panel.shader_offer"
  end

  it "declares no border ring, so it is never read as a covering panel" do
    names = [] of String
    Burl::UI::HostSurface::Id.values.each do |id|
      Burl::UI::HostSurface.new(FakeHost.new, id).each_region(RECT) { |n, _| names << n }
    end
    names.none?(&.ends_with?(".border")).should be_true
  end

  it "draws by the host's own drawer and touches no canvas" do
    host = FakeHost.new
    canvas = RecordingCanvas.new
    Burl::UI::HostSurface.new(host, Burl::UI::HostSurface::Id::ShaderOffer).draw(canvas, RECT)
    host.log.should eq ["draw ShaderOffer"]
    canvas.calls.should be_empty
  end
end
