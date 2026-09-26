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
end

private RECT = RaylibCompose::Rect.new(0, 402, 800, 28)

describe Burl::UI::HostSurface do
  it "declares its own name and then `panel`, over exactly the rectangle it is handed" do
    got = [] of {String, {Int32, Int32, Int32, Int32}}
    Burl::UI::HostSurface.new(FakeHost.new, Burl::UI::HostSurface::Id::GuidanceOffer)
      .each_region(RECT) { |n, r| got << {n, r.to_tuple} }
    got.should eq [{"panel.guidance_offer", {0, 402, 800, 28}}, {"panel", {0, 402, 800, 28}}]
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
