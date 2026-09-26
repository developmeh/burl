require "./spec_helper"
require "../src/burl_ui/note_link_refusal"

# #520: a note link refused because its holder stayed silent is traced
# (Paul: "trace and log"). What the span carries is asserted here; that
# it survives the refusing process's exit is the end-to-end's to show.
describe Burl::UI::NoteLinkRefusal do
  it "emits one span naming the note, the outcome, the hashes and the waits -- and no path" do
    collected = [] of Burl::OTel::Span
    tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { collected << span; nil })
    busy = [Burl::Instance::BusySocket.new("/home/someone/.cache/burl/locks/#{"a" * 32}.sock",
      [2003.milliseconds, 10005.milliseconds])]
    Burl::Trace.with_tracer(tracer) do
      Burl::UI::NoteLinkRefusal.emit("0de00000000000000000000000000002",
        Burl::UI::NoteLinkRefusal::HOLDER_BUSY, busy, "b" * 32)
    end
    collected.map(&.name).should eq([Burl::UI::NoteLinkRefusal::SPAN])
    attributes = collected.first.attributes
    attributes["burl.note_link.note"].should eq("0de00000000000000000000000000002")
    attributes["burl.note_link.outcome"].should eq("holder_busy")
    attributes["burl.note_link.busy_count"].should eq(1_i64)
    attributes["burl.note_link.busy_hashes"].should eq(["a" * 32])
    attributes["burl.note_link.first_wait_ms"].should eq([2003_i64])
    attributes["burl.note_link.retry_wait_ms"].should eq([10005_i64])
    attributes["burl.note_link.notebook_hash"].should eq("b" * 32)
    # ADR-0044: no path in a span. The socket path above is one; only its
    # basename's hash may come through.
    attributes.keys.map { |k| attributes[k].to_s }.join(" ").should_not contain("/")
  end

  it "leaves the notebook hash out when no recent notebook was refused" do
    Burl::UI::NoteLinkRefusal.attributes("x", Burl::UI::NoteLinkRefusal::MAYBE_HELD_BUSY,
      [] of Burl::Instance::BusySocket, nil).has_key?("burl.note_link.notebook_hash").should be_false
  end

  # #577: `burl://note/<number>` names no notebook, so when nothing took
  # it the only question is whether anybody was there to ask.
  it "calls a silent running burl not answering for a numbered link, never 'no burl is running'" do
    busy = [Burl::Instance::BusySocket.new("/tmp/x/#{"a" * 32}.sock", [2000.milliseconds, 10000.milliseconds])]
    Burl::UI::NoteLinkRefusal.unnamed_outcome(busy).should eq(Burl::UI::NoteLinkRefusal::MAYBE_HELD_BUSY)
  end

  it "says nobody is running for a numbered link only when no burl was found at all" do
    Burl::UI::NoteLinkRefusal.unnamed_outcome([] of Burl::Instance::BusySocket).should be_nil
  end
end
