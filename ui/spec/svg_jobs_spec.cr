require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 418, lane-svgbudget: an SVG is laid out from its root tag's size
# and parsed and rasterised off the frame, one job at a time, only once
# it is drawn. Driven without a window, so the jobs are held by a
# launcher the spec runs by hand, and the GPU upload is a stand-in.

class Burl::UI::SvgTextures
  # No GL context here: a texture with id 0 and the raster's size stands
  # in for the upload, and is never unloaded.
  private def upload(raster : SvgRaster::Raster, natural : {Float64, Float64}) : ImageEntry
    texture = Raylib::Texture2D.new(id: 0, width: raster.width, height: raster.height, mipmaps: 1, format: 7)
    ImageTexture.new(texture: texture, natural_w: natural[0].round.to_i, natural_h: natural[1].round.to_i)
  end

  # A budget a windowless pane's small rasters can exceed, set by a spec
  # and put back after it.
  class_property sj_budget : Int64? = nil

  def budget : Int64
    self.class.sj_budget || previous_def
  end
end

class Burl::UI::App
  def sj_jobs=(jobs : Jobs) : Nil
    @jobs = jobs
  end

  # These examples drive the job and landing logic in this process (the
  # child process is `svg_child_spec.cr`'s), so the spec's hooks on
  # `SvgWorker` reach the work.
  def sj_drawer=(drawer : SvgDrawer) : Nil
    @svg_drawer = drawer
  end

  def sj_open!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
    refresh_attachments
  end

  def sj_images : Array(Burl::UI::App::SpanImage)
    (structured_body_lines || [] of StyledLine).flat_map { |line| line.spans.compact_map(&.image) }
  end

  def sj_boxes : Array({Int32, Int32})
    (structured_body_lines || [] of StyledLine).flat_map do |line|
      line.spans.compact_map { |span| span.image && span.box ? {span.box.not_nil!.w, span.box.not_nil!.h} : nil }
    end
  end

  # What the body's draw does for each waiting picture it shows.
  def sj_draw_wants! : Nil
    begin_svg_wants!
    sj_images.each { |image| image.svg.try { |request| want_svg!(request) } }
  end

  # What the body's draw does for the pictures at `visible` (indices into
  # `#sj_images`): a waiting one asks for its raster, and a drawn one says
  # it is on screen.
  def sj_draw!(visible : Array(Int32)) : Nil
    begin_svg_wants!
    images = sj_images
    visible.each do |i|
      images[i].svg.try { |request| want_svg!(request) }
      images[i].raster.try { |raster| svg_drawn!(raster) }
    end
  end

  def sj_in_flight? : Bool
    !@svg_in_flight.nil?
  end
end

# Jobs held until the spec runs them, in order, on its own thread.
private class HeldJobs
  getter bodies = [] of Proc(Nil)

  def launcher : Proc(Proc(Nil), Nil)
    ->(body : Proc(Nil)) { @bodies << body; nil }
  end

  def run_next : Nil
    @bodies.shift.call
  end
end

private def sj_svg(w : Int32, h : Int32, extra : String = "") : Bytes
  %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="#{w}" height="#{h}"><rect width="#{w}" height="#{h}" fill="red"/>#{extra}</svg>).to_slice
end

private def sj_collect(&) : Array(Burl::OTel::Span)
  collected = [] of Burl::OTel::Span
  tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
  Burl::Trace.with_tracer(tracer) { yield }
  collected
end

# An app over a note whose body embeds `svgs`, each attached, with its
# jobs held. `linked` are embedded too, as links to files beside the settings.
private def sj_with_app(svgs : Array({String, Bytes}), extra_files = [] of {String, Bytes},
                        linked = [] of {String, Bytes}, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        body = (svgs + linked).map { |name, _| "![#{name}](#{name})\n\n" }.join
        note = notes.create(nil, "Frames", body, format: "markdown")
        store = Burl::Attachments.new(db.db)
        (svgs + extra_files).each { |name, bytes| store.add(note.id, name, bytes) }
        linked.each do |name, bytes|
          File.write(File.join(dir, name), bytes)
          store.add_shortcut(note.id, File.join(dir, name))
        end
        app = Burl::UI::App.new(notes, db)
        held = HeldJobs.new
        app.sj_jobs = Burl::UI::Jobs.new(held.launcher)
        app.sj_drawer = Burl::UI::SvgDrawer::InProcess.new
        app.sj_open!(note.id)
        yield app, held
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "an SVG in the body, before its raster" do
  it "is laid out at its size and waits, with nothing parsed or asked for" do
    collected = sj_collect do
      sj_with_app([{"a.svg", sj_svg(200, 100)}]) do |app, held|
        app.sj_images.map(&.state).should eq(["drawing"])
        boxes = app.sj_boxes
        boxes.size.should eq(1)
        boxes.first[0].should eq(boxes.first[1] * 2) # 200 x 100, fitted to the pane
        app.pump_svgs!
        held.bodies.should be_empty # laid out, but not drawn
      end
    end
    collected.map(&.name).should_not contain("burl.ui.svg_parse")
    collected.map(&.name).should_not contain("burl.ui.svg_rasterise")
  end

  it "is parsed and rasterised on the jobs thread once drawn, and then drawn" do
    collected = sj_collect do
      sj_with_app([{"a.svg", sj_svg(200, 100)}]) do |app, held|
        app.sj_images.map(&.state).should eq(["drawing"])
        waiting = app.sj_boxes
        app.sj_draw_wants!
        app.pump_svgs!
        held.bodies.size.should eq(1)
        held.run_next
        app.apply_finished_jobs!(drain: false)
        app.sj_images.map(&.state).should eq(["drawn"])
        app.sj_boxes.should eq(waiting) # nothing moved when it landed
      end
    end
    collected.map(&.name).should contain("burl.ui.svg_parse")
    collected.map(&.name).should contain("burl.ui.svg_rasterise")
  end
end

describe "SVG rasters for several drawn pictures" do
  it "are made one job at a time, the next submitted as the last lands" do
    svgs = (1..3).map { |i| {"f#{i}.svg", sj_svg(100 + i, 50)} }
    sj_with_app(svgs) do |app, held|
      app.sj_draw_wants!
      app.pump_svgs!
      held.bodies.size.should eq(1)
      app.pump_svgs! # still one: the first has not landed
      held.bodies.size.should eq(1)
      held.run_next
      app.apply_finished_jobs!(drain: false)
      held.bodies.size.should eq(1) # the second, submitted as the first landed
      app.sj_images.map(&.state).should eq(["drawn", "drawing", "drawing"])
    end
  end
end

# BUG SVGBLINK (plan 418): two SVGs on screen swapped with each other while
# the note sat still. One frame of the app, as the frame loop runs it: the
# update submits and lands a job, then the draw lays the body out and
# draws the pictures at `visible`. Answers each visible picture's state.
private def sj_frame!(app : Burl::UI::App, held : HeldJobs, visible : Array(Int32)) : Array(String)
  app.pump_svgs!
  held.run_next unless held.bodies.empty?
  app.apply_finished_jobs!(drain: false)
  app.sj_draw!(visible)
  images = app.sj_images
  visible.map { |i| images[i].state }
end

# Scrolls through every picture top to bottom, a frame or more each, as a
# reader does, so each one is rasterised and cached in turn.
private def sj_scroll_through!(app : Burl::UI::App, held : HeldJobs, count : Int32) : Nil
  count.times do |i|
    10.times { break if sj_frame!(app, held, [i]) == ["drawn"] }
    app.sj_images[i].state.should eq("drawn")
  end
end

# 1280x1010 frames, the size of note 1135's. On Paul's screen each raster
# is about 4 MiB and the note's thirteen are over the 32 MiB budget; a
# windowless pane rasterises them far smaller, so the budget is cut to
# hold `held` of them, as 32 MiB holds about seven of his.
SJ_RASTERS_HELD = 5

private def sj_with_frames(count : Int32, &)
  sj_with_app((1..count).map { |i| {"u#{i}.svg", sj_svg(1280, 1010)} }) do |app, held|
    Burl::UI::SvgTextures.sj_budget = nil
    # One raster's cost, off the first picture.
    sj_frame!(app, held, [0])
    sj_frame!(app, held, [0])
    per_raster = app.svg_textures.cost_held
    per_raster.should be > 0
    Burl::UI::SvgTextures.sj_budget = per_raster * SJ_RASTERS_HELD
    yield app, held, per_raster
  ensure
    Burl::UI::SvgTextures.sj_budget = nil
  end
end

describe "two SVGs on screen when the note's rasters are over budget (BUG SVGBLINK)" do
  # The predicate: after a reader scrolls to the bottom and back to the top,
  # the two pictures at the top are drawn on every frame, and no raster is
  # made again while the note sits still. Before the fix the cache's order
  # was the body's layout order, so each landing's rebuild evicted the
  # other picture on screen, which asked for its raster again: forever.
  it "both stay drawn, frame after frame, and nothing is rasterised again" do
    count = 12
    sj_with_frames(count) do |app, held, per_raster|
      sj_scroll_through!(app, held, count)
      # The setup was set up: the pictures scrolled through are over the
      # budget, and the two on screen fit in it.
      (per_raster * count).should be > app.svg_textures.budget
      (per_raster * 2).should be <= app.svg_textures.budget
      app.svg_textures.size.should be < count  # some were evicted
      3.times { sj_frame!(app, held, [0, 1]) } # back to the top; both land
      jobs = 0
      states = (1..10).map do
        jobs += held.bodies.size
        sj_frame!(app, held, [0, 1])
      end
      states.should eq([["drawn", "drawn"]] * 10)
      jobs.should eq(0)
    end
  end

  # Which arm turns it on: the same two pictures, opened at the top with
  # no scroll through the rest, were steady on master too.
  it "both stay drawn when the note was not scrolled through first" do
    sj_with_frames(12) do |app, held, _|
      3.times { sj_frame!(app, held, [0, 1]) }
      jobs = 0
      states = (1..10).map do
        jobs += held.bodies.size
        sj_frame!(app, held, [0, 1])
      end
      states.should eq([["drawn", "drawn"]] * 10)
      jobs.should eq(0)
    end
  end

  # More pictures on screen than the budget holds: all are kept while
  # shown, as #477 keeps one note's photos, and trimmed once scrolled away.
  it "keeps every picture on screen when they alone are over budget, and trims them after" do
    count = 12
    sj_with_frames(count) do |app, held, per_raster|
      shown = (0...SJ_RASTERS_HELD + 2).to_a
      (per_raster * shown.size).should be > app.svg_textures.budget
      sj_scroll_through!(app, held, count)
      (shown.size * 2).times { sj_frame!(app, held, shown) }
      jobs = 0
      states = (1..10).map do
        jobs += held.bodies.size
        sj_frame!(app, held, shown)
      end
      states.should eq([["drawn"] * shown.size] * 10)
      jobs.should eq(0)
      app.svg_textures.cost_held.should be > app.svg_textures.budget
      # Scrolled to the last picture alone: the rest are given back.
      3.times { sj_frame!(app, held, [count - 1]) }
      app.svg_textures.cost_held.should be <= app.svg_textures.budget
    end
  end

  # The control: one picture on screen, after the same scroll, is steady.
  it "one on screen alone is steady" do
    count = 12
    sj_with_frames(count) do |app, held, per_raster|
      sj_scroll_through!(app, held, count)
      (per_raster * count).should be > app.svg_textures.budget
      3.times { sj_frame!(app, held, [0]) }
      jobs = 0
      states = (1..10).map do
        jobs += held.bodies.size
        sj_frame!(app, held, [0])
      end
      states.should eq([["drawn"]] * 10)
      jobs.should eq(0)
    end
  end
end

describe "an SVG that names another attachment" do
  it "has the reference answered on the frame, then draws" do
    picture = Bytes[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] # a PNG's signature
    svg = sj_svg(120, 60, %(<image href="pic.png" width="10" height="10"/>))
    sj_with_app([{"a.svg", svg}], [{"pic.png", picture}]) do |app, held|
      app.sj_draw_wants!
      app.pump_svgs!
      held.run_next # collects the reference, and parses nothing
      app.apply_finished_jobs!(drain: false)
      app.sj_images.map(&.state).should eq(["drawing"])
      held.bodies.size.should eq(1) # asked again, with the answer
      held.run_next
      app.apply_finished_jobs!(drain: false)
      app.sj_images.map(&.state).should eq(["drawn"])
    end
  end
end

describe "an SVG job that lands after the notebook's SVGs were reset" do
  it "is dropped, and the picture is asked for again" do
    sj_with_app([{"a.svg", sj_svg(200, 100)}]) do |app, held|
      app.sj_draw_wants!
      app.pump_svgs!
      app.reset_svgs!
      held.run_next # the job from before the reset
      app.apply_finished_jobs!(drain: false)
      app.sj_in_flight?.should be_false
      app.sj_images.map(&.state).should eq(["drawing"])
    end
  end
end

describe Burl::UI::SvgSize do
  it "reads a width and height in px or with no unit" do
    Burl::UI::SvgSize.of(%(<svg width="1280" height="800px"/>).to_slice).should eq({1280.0, 800.0})
  end

  it "reads a viewBox when there is no width and height, or a percentage of it" do
    Burl::UI::SvgSize.of(%(<svg viewBox="0 0 400 300"/>).to_slice).should eq({400.0, 300.0})
    Burl::UI::SvgSize.of(%(<svg width="50%" viewBox="0,0,400,300"/>).to_slice).should eq({200.0, 150.0})
  end

  it "finds the root past a declaration, a comment and a doctype, and a quoted >" do
    source = %(<?xml version="1.0"?>\n<!-- é a comment <svg width="1"> -->\n<!DOCTYPE svg>\n<svg data-x="a>b" width="30" height="20"/>)
    Burl::UI::SvgSize.of(source.to_slice).should eq({30.0, 20.0})
  end

  it "takes a side left out from the other, by the viewBox's aspect" do
    Burl::UI::SvgSize.of(%(<svg width="300" viewBox="0 0 400 200"/>).to_slice).should eq({300.0, 150.0})
    Burl::UI::SvgSize.of(%(<svg height="50" viewBox="0 0 400 200"/>).to_slice).should eq({100.0, 50.0})
  end

  it "answers nothing for another unit, a percentage with no viewBox, a gzip, or no root" do
    Burl::UI::SvgSize.of(%(<svg width="10mm" height="10mm"/>).to_slice).should be_nil
    Burl::UI::SvgSize.of(%(<svg width="10mm" viewBox="0 0 40 40"/>).to_slice).should be_nil
    Burl::UI::SvgSize.of(%(<svg width="100%" height="50"/>).to_slice).should be_nil
    Burl::UI::SvgSize.of(Bytes[0x1f, 0x8b, 0x08, 0x00]).should be_nil
    Burl::UI::SvgSize.of(%(<html><svg width="1" height="1"/></html>).to_slice).should be_nil
  end

  it "agrees with resvg's own size wherever it answers" do
    fonts = Burl::UI::SvgRaster::Fonts.new([] of String, system: false)
    [%(<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="800"><rect width="5" height="5"/></svg>),
     %(<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 300"><rect width="5" height="5"/></svg>),
     %(<svg xmlns="http://www.w3.org/2000/svg" width="50%" viewBox="0 0 400 300"><rect width="5" height="5"/></svg>),
     %(<svg xmlns="http://www.w3.org/2000/svg" width="300" viewBox="0 0 400 200"><rect width="5" height="5"/></svg>),
     %(<svg xmlns="http://www.w3.org/2000/svg" height="50" viewBox="0 0 400 200"><rect width="5" height="5"/></svg>),
     %(<svg xmlns="http://www.w3.org/2000/svg" width="50%" height="25%" viewBox="0 0 400 200"><rect width="5" height="5"/></svg>)].each do |source|
      tree = Burl::UI::SvgRaster.parse(source.to_slice, fonts).not_nil!
      begin
        Burl::UI::SvgSize.of(source.to_slice).should eq({tree.natural_w, tree.natural_h})
      ensure
        tree.destroy
      end
    end
  end
end

# burl-ff's pass on lane-svgbudget: a job whose work RAISES (say a raster
# too big to allocate) used to re-raise on the frame at the apply point,
# before `#land_svg!` could clear the one job in flight, so every later SVG
# would wait forever. The hook raises once, from inside the worker's work.
module Burl::UI::SvgWorker
  class_property sj_raise_once = false

  def self.tree(key : InlineImages::Key, & : -> SvgRaster::Tree?) : SvgRaster::Tree?
    if sj_raise_once
      self.sj_raise_once = false
      raise "forced by the spec"
    end
    previous_def { yield }
  end
end

describe "an SVG job whose work raises" do
  # The predicate: after a job raises, nothing is left in flight, the
  # picture it was for says it is unavailable, and the next SVG is still
  # submitted and drawn.
  it "leaves nothing in flight, marks its picture unavailable, and the next SVG still lands" do
    svgs = [{"bad.svg", sj_svg(100, 50)}, {"good.svg", sj_svg(120, 60)}]
    sj_with_app(svgs) do |app, held|
      app.sj_draw_wants!
      Burl::UI::SvgWorker.sj_raise_once = true
      app.pump_svgs!
      held.run_next
      app.apply_finished_jobs!(drain: false)            # raised out of here before the fix
      Burl::UI::SvgWorker.sj_raise_once.should be_false # the hook fired
      app.sj_images.map(&.state).should eq(["not an image", "drawing"])
      held.bodies.size.should eq(1) # the next one was submitted
      held.run_next
      app.apply_finished_jobs!(drain: false)
      app.sj_in_flight?.should be_false
      app.sj_images.map(&.state).should eq(["not an image", "drawn"])
    end
  end
end

# Plan 418 slice 2 (Paul: "One new phrase for both: 'could not be drawn'"):
# a picture whose drawing child timed out or died says "could not be drawn",
# and one resvg refuses -- here a drawer answering with neither a size nor a
# failure -- keeps "not an image".
private class SjFixedDrawer < Burl::UI::SvgDrawer
  def initialize(@failure : Burl::UI::SvgWorker::Failure?)
  end

  def draw(key : Burl::UI::InlineImages::Key, width : Int32, bytes : Bytes,
           font_paths : Array(String), table : Hash(String, String?)?, puml : Bool = false,
           skin : String = "") : Burl::UI::SvgWorker::Landed
    Burl::UI::SvgWorker::Landed.new(key, width, failure: @failure)
  end

  def clear : Nil
  end
end

describe "an SVG whose drawing did not finish" do
  {
    {Burl::UI::SvgWorker::Failure::Timeout, "could not be drawn"},
    {Burl::UI::SvgWorker::Failure::Crash, "could not be drawn"},
    {nil, "not an image"},
  }.each do |failure, words|
    it "says #{words.inspect} for #{failure.inspect}" do
      sj_with_app([{"a.svg", sj_svg(100, 50)}]) do |app, held|
        app.sj_drawer = SjFixedDrawer.new(failure)
        app.sj_draw_wants!
        app.pump_svgs!
        held.run_next
        app.apply_finished_jobs!(drain: false)
        app.sj_images.map(&.state).should eq([words])
      end
    end
  end
end

# A folder stands in for a file that is there and cannot be read: reading
# one fails for every user, where a file without read permission still opens
# for root.
private def sj_make_unreadable!(name : String) : Nil
  path = File.join(File.dirname(ENV["BURL_UI_SETTINGS"]), name)
  File.delete(path)
  Dir.mkdir(path)
  expect_raises(IO::Error) { File.open(path, &.getb_to_end) } # the fixture fired
end

describe "an SVG linked from disk that is there and cannot be read" do
  it "says file missing, when it is laid out and when its raster is asked for" do
    svgs = [{"a.svg", sj_svg(100, 50)}, {"b.svg", sj_svg(120, 60)}]
    sj_with_app([] of {String, Bytes}, linked: svgs) do |app, held|
      sj_make_unreadable!("a.svg")
      app.sj_images.map(&.state).should eq(["file missing", "drawing"])
      app.sj_draw_wants!
      sj_make_unreadable!("b.svg")
      app.pump_svgs!
      held.bodies.should be_empty
      app.sj_images.map(&.state).should eq(["file missing", "file missing"])
    end
  end
end
