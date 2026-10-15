require "./spec_helper"
# Everything, because `App` is reopened by sixty `app_*.cr` files and a
# spec that required only `app.cr` dies on the first constant one of the
# others declares (`DanglingLink`, measured). This is the first spec in
# `ui/spec` to compile `App` at all, which is why
# `checks.burl-ui-spec` grew raylib-cr in the same commit.
require "../src/burl_ui/*"

# #563 / ADR-0044 §1 and §3: the four spans `burl-ui` emits, and the
# rule that none of them may carry a word the person typed.
#
# ## What this file is fit for, and what it is not
#
# It drives `App` **with no window**. `Raylib.init_window` is never
# called, so nothing here draws, measures a glyph or polls input -- and
# the three seams under test touch none of those: they read and write
# SQLite and rebuild the tree's snapshot. `App#initialize` reaches raylib
# exactly once, for `GetFontDefault`, which returns a zeroed struct
# without a context rather than failing.
#
# So this is fit for *"which spans does this seam emit, and what is in
# them"* and is not fit for anything about the frame. The one frame-shaped
# claim S5 makes -- that the wiring adds no second `Fiber.yield` -- is
# asserted off `ui.cr`'s source at the bottom of this file, and that is
# named as a source assertion rather than dressed up as a behavioural one.
#
# ## Process state, and why every example restores it
#
# `Burl::Trace.tracer` is module state: whatever an example installs, the
# next example inherits. `.with_tracer` restores through an `ensure`,
# which is the only reason "nothing is emitted when tracing is off" is a
# question this file can ask at all -- and that example proves the
# restore rather than assuming it, by collecting through a live tracer
# and then collecting again with the tracer gone.

# The private seams, reached by reopening the class rather than by making
# them public.
#
# `#detect_external_change!`, `#reload_from_disk!` and `#save_or_compact!`
# are private, and they are private for reasons that have nothing to do
# with tracing -- they are the frame's own bookkeeping, and `App`'s
# surface is large enough already. A method defined in a reopening of the
# class calls them with an implicit receiver, which is all Crystal's
# `private` asks. That keeps the production visibility exactly where the
# rest of the app put it.
class Burl::UI::App
  def spec_detect_external_change! : Nil
    detect_external_change!
  end

  def spec_reload_from_disk! : Bool
    reload_from_disk!
  end

  def spec_save_or_compact! : Nil
    save_or_compact!
  end
end

# Every string a span carries, in one blob, for the assertion that none
# of them is content.
#
# Name, status description, attribute keys *and* values, and the same two
# for every event -- because ADR-0044 §3's refusal is about the span and
# not about one field of it, and a leak that arrived as an event
# attribute would pass an assertion that only walked `#attributes`.
private def span_text(span : Burl::OTel::Span) : String
  io = IO::Memory.new
  io << span.name << '\n'
  io << span.status_description << '\n'
  span.attributes.each { |key, value| io << key << '=' << value.to_s << '\n' }
  span.events.each do |event|
    io << event.name << '\n'
    event.attributes.each { |key, value| io << key << '=' << value.to_s << '\n' }
  end
  io.to_s
end

private def collecting_tracer(collected : Array(Burl::OTel::Span)) : Burl::OTel::Tracer
  Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
end

# The `burl.ui.*` names, in order.
#
# **This exists because three examples here asserted `should eq` over
# EVERY span name and went red the moment a sibling slice added spans of
# its own** -- S3b's `burl.db.*`, which a UI operation legitimately
# drives: an autosave calls `Database#save`, and opening a second
# connection runs the migration ladder. Both branches were green alone
# and red together, which is the case a post-merge check exists for.
#
# The failures were correct and **the assertions were the wrong shape**:
# an exhaustive list over a population another slice may widen for good
# reasons tests who else is instrumented, not what this file
# instruments. Every example below that wants "these and only these"
# wants it about `burl.ui.*`.
#
# **What this does NOT do is filter the interesting thing away.** The
# `eq` over this file's own namespace stays exhaustive, so a UI span
# that vanishes or arrives twice still fails. Where the composition with
# another namespace is the point -- an autosave reaching
# `Database#save` -- it is asserted explicitly rather than tolerated by
# a looser matcher. One example's comment already made that argument
# about the reload span; this generalises it instead of discarding it.
private def ui_spans(collected : Array(Burl::OTel::Span)) : Array(String)
  collected.map(&.name).select(&.starts_with?("burl.ui."))
end

# A real `.burl`, a real `App` over it, and a settings file that is not
# the person's own.
#
# `BURL_UI_SETTINGS` is redirected for the same reason the render harness
# redirects it: `App.new` loads `settings.json` from the real config
# directory otherwise, and a spec suite that reads -- or one day writes
# -- a developer's preferences is a spec suite with a side effect nobody
# asked for.
private def with_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        yield Burl::UI::App.new(notes, db), db, notes
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A write from a *second* connection, which is the only kind
# `PRAGMA data_version` notices -- the app's own writes on its own handle
# never move it. Same shape `ExternalWrite.write!` uses for the render
# harness, and for the same reason.
private def write_from_elsewhere(path : String, &)
  other = Burl::Database.open(path)
  begin
    yield Burl::Notes.new(other.db)
  ensure
    other.close
  end
end

describe "burl-ui's spans (#563, ADR-0044 §1)" do
  it "emits burl.ui.reload_from_disk when a tracer is installed" do
    with_app do |app, db, notes|
      notes.create(nil, "a note", "a body")

      collected = [] of Burl::OTel::Span
      changed = false
      Burl::Trace.with_tracer(collecting_tracer(collected)) do
        changed = app.spec_reload_from_disk!
      end

      changed.should be_true
      collected.map(&.name).should eq(["burl.ui.reload_from_disk"])
      # The span says what the reload found, which is the half of #563's
      # "the UI didn't update" that a duration cannot answer.
      collected.first.attributes["burl.ui.changed"].should eq(true)
      collected.first.attributes["burl.ui.note_count"].should eq(1_i64)
      # Ended, so the encoder will take it -- an unfinished span is
      # dropped and counted as a loss.
      collected.first.ended?.should be_true
    end
  end

  it "emits burl.ui.flush_body around the body write" do
    with_app do |app, db, notes|
      notes.create(nil, "a note", "a body")
      app.spec_reload_from_disk!

      collected = [] of Burl::OTel::Span
      Burl::Trace.with_tracer(collecting_tracer(collected)) do
        app.flush_body!
      end

      collected.map(&.name).should eq(["burl.ui.flush_body"])
      collected.first.attributes["burl.ui.body_open"].should eq(true)
    end
  end

  it "emits burl.ui.autosave for the save an Autosaver tick fires" do
    with_app do |app, db, notes|
      collected = [] of Burl::OTel::Span
      Burl::Trace.with_tracer(collecting_tracer(collected)) do
        app.spec_save_or_compact!
      end

      ui_spans(collected).should eq(["burl.ui.autosave"])
      # The composition, asserted rather than filtered away: an autosave
      # calls `Database#save`, which S3b spans, so the two arrive
      # together. Naming it here means the pair breaking is a failure
      # rather than a silence.
      collected.map(&.name).should contain("burl.db.save")
      # A fresh `.burl` has nothing to reclaim, so this save is a save.
      # The attribute is here because a VACUUM and a save are the same
      # span otherwise, and differ by an order of magnitude in duration.
      # By NAME, not by position. `collected.first` was right when this
      # file was the only instrumentation and is wrong now: the inner
      # `burl.db.save` ENDS FIRST, so it arrives at the sink first and
      # takes the front of the list. A positional accessor over a
      # population somebody else may add to is the same defect as the
      # exhaustive list above, one line along.
      autosave = collected.find! &.name.==("burl.ui.autosave")
      autosave.attributes["burl.ui.compacted"].should eq(false)
    end
  end

  # **The one that stops the collector being flooded.**
  #
  # `#detect_external_change!` is polled every frame -- ~120 a second at
  # 60fps -- and ADR-0044 §1 names it as the one conditional emitter in
  # as many words: *"a span per frame is not instrumentation, it is a
  # denial of service against the collector"*.
  #
  # **Absence, presence, absence, in one body**, because the finding is
  # a silence and a silence means nothing without a case that speaks.
  # Three idle polls first -- `App.new` has already baselined
  # `@db_data_version` through `#reset_to!`, so an unwritten file is the
  # ordinary frame; then a write from a second connection, which is the
  # only kind `PRAGMA data_version` notices; then idle polls again, to
  # show the emitter goes quiet rather than latching on.
  it "emits nothing from a poll where data_version did not move" do
    with_app do |app, db, notes|
      collected = [] of Burl::OTel::Span
      Burl::Trace.with_tracer(collecting_tracer(collected)) do
        3.times { app.spec_detect_external_change! }
        # Mapped to names rather than asserted on the spans themselves:
        # the question is whether anything was emitted, a name answers
        # it, and a failing `be_empty` over Span objects prints four
        # screens of byte arrays for a one-word answer.
        collected.map(&.name).should be_empty

        write_from_elsewhere(db.path) do |other|
          other.create(nil, "from elsewhere", "written by another connection")
        end

        app.spec_detect_external_change!
        # The reload is a child in spirit and a sibling in the trace --
        # burl propagates no context (ADR-0044 §6's last stated
        # non-conformance), so it arrives as its own root span. Named
        # here rather than filtered out, because an assertion that
        # ignored it would go on passing if the poll stopped reloading.
        ui_spans(collected).should eq([
          "burl.ui.reload_from_disk",
          "burl.ui.detect_external_change",
        ])

        3.times { app.spec_detect_external_change! }
        # Our namespace, for the reason `ui_spans` gives: the second
        # connection this example opens runs the migration ladder and
        # emits `burl.db.*` of its own, which is correct and is not what
        # a poll-does-not-emit assertion is about.
        ui_spans(collected).size.should eq(2)
      end
    end
  end

  # ADR-0044's disabled path, and the process state that makes it
  # checkable.
  #
  # The live half runs first and is the positive control: the same calls,
  # through the same collector, with a tracer installed. Then the block
  # ends -- `.with_tracer` restores through an `ensure` -- and the same
  # calls run again against `Tracer.disabled`, whose `#span` yields
  # `Span.noop` and never reaches a sink.
  #
  # Both halves in one example on purpose. Split across two, the second
  # would depend on the first having run and on nothing between them
  # having leaked a tracer, which is an assertion about spec ordering
  # rather than about burl.
  it "emits nothing at all when tracing is off" do
    with_app do |app, db, notes|
      notes.create(nil, "a note", "a body")

      collected = [] of Burl::OTel::Span
      Burl::Trace.with_tracer(collecting_tracer(collected)) do
        app.spec_reload_from_disk!
        app.flush_body!
        app.spec_save_or_compact!
      end
      ui_spans(collected).should eq(
        ["burl.ui.reload_from_disk", "burl.ui.flush_body", "burl.ui.autosave"])
      # Everything collected, not just ours, so the "nothing more
      # arrived" check below is about the WHOLE tracer rather than about
      # this namespace -- a db span leaking in after the block would be
      # the same defect and must fail the same way.
      under_tracer = collected.size

      app.spec_reload_from_disk!
      app.flush_body!
      app.spec_save_or_compact!
      # The emission assertion first, and `.active?` after it: the
      # interesting failure is a span arriving through a tracer that
      # should be gone, and an accessor checked ahead of it would report
      # the cause and never reach the effect.
      collected.size.should eq(under_tracer)
      Burl::Trace.active?.should be_false
    end
  end

  # **ADR-0044 §3, and `App` is where the note text lives.**
  #
  # The marker goes into a title, a body and the editor buffer built from
  # that body, and every seam that could reach any of the three is
  # driven: the reload that loads the buffer, the flush that writes it
  # back, the save behind it, and the poll that adopts a second writer's
  # note -- whose title carries the marker too.
  #
  # The assertion walks names, status descriptions, attribute keys and
  # values, and every event's, because §3's refusal is about the span
  # rather than about one field of it.
  it "carries no note text in any span" do
    marker = "zqxjkbvlm-secret-marker"

    with_app do |app, db, notes|
      id = notes.create(nil, "title #{marker}", "body #{marker}").id

      collected = [] of Burl::OTel::Span
      Burl::Trace.with_tracer(collecting_tracer(collected)) do
        app.spec_reload_from_disk!
        app.flush_body!
        app.spec_save_or_compact!

        write_from_elsewhere(db.path) do |notes|
          notes.set_body(id, "rewritten #{marker}")
        end
        app.spec_detect_external_change!
      end

      # The population this is a claim about, stated rather than assumed:
      # a pass over an empty array proves nothing.
      collected.size.should be > 3
      collected.each do |span|
        span_text(span).should_not contain(marker)
      end
    end
  end
end

# The wiring's own claim, asserted off the source, and **this is a source
# assertion rather than a measurement -- said plainly because a reader
# who takes it for the latter will trust it further than it goes.**
#
# What it would take to measure the real thing: count scheduler turns
# taken by a spawned fiber over N frames of the compiled binary, which
# needs a window, a display and a hook burl does not have. What is
# checkable here is the property the code has to keep -- the frame loop
# contains exactly one `Fiber.yield`, the one #394 added -- and a diff
# that breaks it breaks this line.
#
# The comment scan is deliberate and is the reason this cannot be a bare
# `includes?` count: `ui.cr` names `Fiber.yield` in prose five times,
# including in the paragraph S5 added directly above the loop.
describe "ui.cr's frame loop" do
  it "yields to Crystal's scheduler exactly once per frame" do
    source = File.read(File.join(__DIR__, "..", "src", "ui.cr")).lines
    opened = source.index { |line| line.starts_with?("until app.leave_frame_loop?") }
    opened.should_not be_nil
    first = opened.not_nil!
    # The loop is the file's only top-level `until`, so its `end` is the
    # next line that is exactly `end` at column zero. Asserted rather
    # than assumed: a nil here would make the slice empty and the count
    # zero, which is a red for the wrong reason.
    closed = (first...source.size).find { |index| source[index] == "end" }
    closed.should_not be_nil
    last = closed.not_nil!

    # `Fiber.yield` reached before any `#` on its line, which is what
    # distinguishes the call from the mentions of it in comments -- of
    # which `ui.cr` has several, including in the paragraph S5 added
    # directly above the loop.
    code_yields = ->(lines : Array(String)) do
      lines.count { |line| line.matches?(/^[^#]*\bFiber\.yield\b/) }
    end

    code_yields.call(source[first..last]).should eq(1)
    # ...and nowhere else in the file, so a yield moved *out* of the loop
    # (which would be a fiber getting no turn at all) is caught by the
    # same example rather than by nothing.
    code_yields.call(source).should eq(1)
  end

  # Plan 196 S3 (ADR-0051): results from off the frame are applied at
  # exactly one point, and it is beside the one yield, so a job that
  # finished during the yield's turn lands before this frame draws. Read
  # off the source on the yield example's terms: a second apply point is
  # a second place `App` can change underneath a frame, and an apply
  # moved away from the yield is a frame drawn one result late.
  it "applies off-frame results at exactly one point, right after the yield" do
    source = File.read(File.join(__DIR__, "..", "src", "ui.cr")).lines
    code = ->(pattern : Regex) { (0...source.size).select { |i| source[i].matches?(pattern) } }
    applies = code.call(/^[^#]*\bapply_finished_jobs!/)
    applies.size.should eq(1)
    yields = code.call(/^[^#]*\bFiber\.yield\b/)
    yields.size.should eq(1)
    # Only comments between them.
    between = source[(yields.first + 1)...applies.first]
    applies.first.should be > yields.first
    between.all? { |line| line.strip.empty? || line.strip.starts_with?('#') }.should be_true
  end
end
