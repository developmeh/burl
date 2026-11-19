require "./spec_helper"
require "../src/burl_ui/*"

# Plan 186: decoration's telemetry (Paul, 2026-11-18). ADR-0044 §1 (no
# span per frame) and §3 (measurements, never content).
private alias DT = Burl::UI::DecorationTrace
private alias DrawRec = Burl::UI::AnimationGate::Draw

private def dt_collect(&) : Array(Burl::OTel::Span)
  collected = [] of Burl::OTel::Span
  tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
  Burl::Trace.with_tracer(tracer) { yield }
  collected
end

private def dt_draw(shader, region, ms, animated = false) : DrawRec
  DrawRec.new(shader, region, ms, animated)
end

# Every string anywhere in a span: attribute values and event values.
private def dt_strings(span : Burl::OTel::Span) : Array(String)
  values = [] of String
  span.attributes.each { |_, value| values << value.to_s }
  span.events.each { |event| event.attributes.each { |_, value| values << value.to_s } }
  values
end

private AUTHORED_NAME   = "zq-private-glow-7731" # distinctive, so a leak is findable
private AUTHORED_SOURCE = "#version 330\nout vec4 c; void main() { c = vec4(1.0); }\n"

private def dt_sources : Proc(String, String?)
  ->(name : String) do
    case name
    when AUTHORED_NAME                       then AUTHORED_SOURCE
    when Burl::UI::IconShaders::DIAMOND_NAME then Burl::UI::IconShaders::DIAMOND
    end
  end
end

describe Burl::UI::DecorationTrace do
  t0 = Time.instant - 12.seconds # in the past, so a window closing at t0 + 10 s already has

  it "sends nothing for a window in which nothing decorated" do
    spans = dt_collect do
      trace = DT.new(dt_sources)
      trace.observe!(t0, true, false, 4.0, [] of DrawRec)
      trace.observe!(t0 + 11.seconds, true, false, 4.0, [] of DrawRec)
    end
    spans.should be_empty
  end

  it "sends one span when a window closes, backdated to its start, with the window's counts" do
    spans = dt_collect do
      trace = DT.new(dt_sources)
      trace.observe!(t0, true, true, 4.0, [dt_draw("diamond", "tree", 0.3, true)])
      trace.observe!(t0 + 1.seconds, false, false, 0.0, [] of DrawRec)
      trace.observe!(t0 + 2.seconds, true, false, 5.0, [dt_draw("diamond", "tree", 0.1, true)])
      trace.observe!(t0 + 10.seconds, true, false, 4.0, [] of DrawRec) # closes the window
    end
    spans.map(&.name).should eq(["burl.ui.decoration"])
    attrs = spans.first.attributes
    attrs["burl.ui.decoration.frames"].should eq(3)
    attrs["burl.ui.decoration.redrawn"].should eq(2)
    attrs["burl.ui.decoration.forced"].should eq(1)
    attrs["burl.ui.decoration.draw_ms_total"].should eq(9.0)
    attrs["burl.ui.decoration.decoration_ms_total"].as(Float64).should be_close(0.4, 1e-9)
    attrs["burl.ui.decoration.window_s"].should eq(10.0)
    spans.first.duration_nanos.not_nil!.should be >= 9_000_000_000_i64 # backdated: the span is the window
    event = spans.first.events.first.attributes
    {event["burl.ui.shader.kind"], event["burl.ui.shader.id"], event["burl.ui.decoration.region"],
     event["burl.ui.decoration.draws"], event["burl.ui.decoration.animated"]}.should eq({"builtin", "diamond", "tree", 2, true})
  end

  it "never sends an authored shader's name: it is named by the hash of its source" do
    spans = dt_collect do
      trace = DT.new(dt_sources)
      trace.observe!(t0, true, false, 4.0, [dt_draw(AUTHORED_NAME, "divider", 0.2)])
      trace.observe!(t0 + 10.seconds, true, false, 4.0, [] of DrawRec)
    end
    spans.size.should eq(1)
    dt_strings(spans.first).none?(&.includes?("zq-private")).should be_true
    event = spans.first.events.first.attributes
    event["burl.ui.shader.kind"].should eq("authored")
    event["burl.ui.shader.id"].should eq("sha256:#{Burl::Shader.content_hash_of(AUTHORED_SOURCE)[0, 16]}")
  end

  it "calls a shipped name with other source authored, and an unknown region other" do
    DT.identify("diamond", "void main() {}").first.should eq("authored")
    DT.identify("diamond", Burl::UI::IconShaders::DIAMOND).should eq({"builtin", "diamond"})
    DT.identify("gone", nil).should eq({"authored", "unknown"})
    DT.region_name("tree").should eq("tree")
    DT.region_name("my secret note title").should eq("other")
  end

  it "keeps at most 32 pairs as events and counts the rest" do
    spans = dt_collect do
      trace = DT.new(dt_sources)
      draws = (1..40).map { |i| dt_draw("diamond", "region-#{i}", i.to_f) }
      trace.observe!(t0, true, false, 4.0, draws)
      trace.observe!(t0 + 10.seconds, true, false, 4.0, [] of DrawRec)
    end
    spans.first.events.size.should eq(32)
    spans.first.attributes["burl.ui.decoration.dropped_pairs"].should eq(8)
  end

  it "describes a compile by counts and a boolean only: no log, no line" do
    spans = dt_collect do
      Burl::Trace.tracer.span("burl.ui.shader.compile") do |span|
        DT.describe_compile(span, AUTHORED_NAME, AUTHORED_SOURCE, false)
      end
    end
    attrs = spans.first.attributes
    attrs.keys.sort.should eq(%w[burl.ui.shader.compiled burl.ui.shader.id burl.ui.shader.kind burl.ui.shader.source_bytes])
    attrs["burl.ui.shader.compiled"].should be_false
    attrs["burl.ui.shader.source_bytes"].should eq(AUTHORED_SOURCE.bytesize)
    dt_strings(spans.first).none?(&.includes?("zq-private")).should be_true
  end
end

class Burl::UI::App
  def dt_use_trace!(trace : Burl::UI::DecorationTrace) : Nil
    @decoration_trace = trace
  end
end

class Burl::UI::Composite
  def dt_count_redraw! : Nil
    @redraws += 1
  end
end

describe "Burl::UI::App#frame_ring_tick! and decoration's telemetry" do
  it "hands every frame to the trace, with what the last redraw painted" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
          app.dt_use_trace!(DT.new(dt_sources, window_s: 0.0)) # every frame closes a window
          app.animation_gate.record!("diamond", "tree", 0.3, true)
          app.animation_gate.end_draw!(0.0)
          composite = Burl::UI::Composite.new(false)
          composite.dt_count_redraw!
          spans = dt_collect do
            app.frame_ring_tick!(nil, composite) # opens a window and counts the draw
            app.frame_ring_tick!(nil, composite) # closes it
          end
          spans.map(&.name).should contain("burl.ui.decoration")
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end
