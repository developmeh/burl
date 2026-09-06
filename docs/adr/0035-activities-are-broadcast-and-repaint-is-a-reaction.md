# 0035. Activities are broadcast; repaint is a declarative reaction

## Status

**Accepted — 2026-09-06.** Raised by the owner as "a bus to decouple
repaint from activities", and corrected by them from a first draft that
had subsystems *requesting repaints*: repaint is a **reaction** to
broadcast activity, not something a publisher asks for. Tracked as
[#366](https://todo.sr.ht/~ninjapanzer/burl/366).

## Context

#324 made an idle frame cheap by not drawing it, and decides whether to
draw by asking two questions. `Composite#input_active?` polls raylib
for keys, pointer and resize. `App#repaint_hint?` is four predicates
over state `App` already holds. `Composite::FLOOR_SECONDS` redraws
every half second regardless, so anything neither models appears late
rather than never.

Four problems, and they are one shape.

**A frame nobody asked to draw.** Clicking a note leaves the window
stale for up to a second with **no CPU behind the delay** -- which is
what identified it, because a slow layout burns a core and a frame
nobody requested burns nothing. The click changes the selection during
frame N's `#update`, but the wrap layout is computed at the *start* of
an update, so the picture is not ready until N+1. By then the button is
up and the pointer still, both questions answer no, and the frame waits
for the floor. Held arrow keys hid it.

**Nothing could say anything.** `#repaint_hint?` is private to
`app_repaint.cr`. No other file can add a reason; every source ever
needed was added by editing that method.

**Two clocks, two mechanisms, one meaning.** User activity is *polled*
from raylib every frame. API activity -- a `burl-mcp` write, a peer's
LAN fetch (ADR-0034) -- is *inferred* by polling `PRAGMA data_version`
every frame, ~120 file-header reads a second, which `Database#save`
notes is itself what widens the checkpoint-truncate window a racing
save can land in. Two entirely different machineries for "something
happened that this window should show".

**One bit feeds two consumers.** `#input_active?` decides the redraw
*and*, through `Pacer#apply`, the frame rate. A selection settling
wants frames drawn and does not care about rate; an animated icon
(ADR-0023, dormant) wants both for its whole duration.
`shader_feature.cr` already records that as a design question.

## Decision

**Activities are broadcast as events. Repaint is a declarative reaction
to them.**

A subsystem publishes what *happened* -- `selection.changed`,
`note.written`, `shader.animating`, `import.completed` -- and knows
nothing about rendering. It does not ask for a repaint, name a
duration, or hold a handle. It reports a fact about itself.

The repaint **policy** is a declaration, separate from every publisher:
a table saying which activities imply a redraw, for how long, and
whether they also imply holding `ACTIVE_FPS`. `Composite` and `Pacer`
read that; publishers never do. Changing how burl reacts to an activity
is an edit in one place that touches no subsystem.

Three properties follow, and they are the reason for the shape:

**One vocabulary for API and user activity.** A keystroke and an
`burl-mcp` write become the same kind of fact. Today they arrive
through two unrelated mechanisms, one of which is a per-frame poll with
a known cost. An event a writer emits is strictly better than a
counter a reader watches, and it is the path by which the
`data_version` poll could eventually stop being per-frame -- see the
open problem below, because that is not free.

**Compaction over the render window.** Events arriving between two
frames coalesce into one repaint. Sixty edits in a frame are one draw;
a burst of imports is one draw. No request-based design gets this,
because a request is already a decision -- by the time you hold ten of
them the coalescing has to un-decide them. Compaction is only possible
because the events describe activity rather than intent.

**Telemetry, free.** Every event is timestamped and every draw is
timestamped, so *time from activity to the frame that shows it* is a
number the app can report about itself. That is UI latency, measured
from the inside, for every kind of activity -- which is most of what
#334's performance suite would otherwise have to reconstruct from
outside with `xdotool` and screenshots. It also makes "why is this
window awake?" answerable by name, which matters for a feature whose
whole purpose is not drawing.

**`FLOOR_SECONDS` stays.** It is what makes the design safe rather than
redundant: an activity nobody broadcasts costs half a second of
staleness instead of a region that never repaints again. A bus without
a floor trades a small recurring cost for a rare permanent one.

## Consequences

The click delay becomes impossible to write: the selection change is an
activity, and the policy says how long the window keeps drawing after
one. Animated stamps get a home that does not mean "compositing off for
the duration". And the two questions `Composite` asks today collapse
into one subscription.

**What this costs.** A vocabulary is a thing to keep coherent -- event
kinds are an API, and a badly named one outlives the code that emitted
it. Allocation in a 60fps loop has to stay near zero, which argues for
a fixed set of kinds and a ring rather than objects per event.

## Open problems, stated rather than waved at

**Cross-process activity is not solved by this on its own.** `burl-mcp`
is a *separate process*; it cannot publish onto this process's bus. So
"API activity is an event" is true within a process and aspirational
across one, and the `data_version` poll cannot simply be deleted. What
this design does is make the poll *one publisher among many* rather
than a special case -- and give an obvious seat to a real notification
if one arrives. ADR-0034's socket is the nearest candidate. Anyone
building this should not claim the poll is gone.

**Which clock.** `App#elapsed` accumulates the *pinned* frame time so
the render harness can hold it still, which is exactly wrong for
measuring real latency. Telemetry needs a monotonic wall clock
alongside it, and the two must not be confused -- the harness pins one
and cannot pin the other.

**Whether the four existing predicates convert.** They read state
already maintained for other reasons, which `Fonts::MeasureCache` and
#56's `ContextLinksKey` both argue beats a list somebody maintains.
Pull where a fact already exists and broadcast where one does not may
be the right mix.

## Alternatives considered

**Subsystems request repaints by name and duration** -- the first draft
of this ADR. Rejected by the owner, correctly: it makes every publisher
know about rendering, it cannot compact (a request is already a
decision), and it yields no telemetry, because "I want 250ms of frames"
records nothing about when anything actually happened.

**A `request_repaint!` latch on `App`.** Smaller, solves the delay,
expresses no sustained source and no intent split.

**Invert to push entirely and drop the floor** -- #324's invalidation
audit. A missed site in that design is a permanently stale region; here
it is half a second. The floor is the difference.

**Leave it and widen `#repaint_hint?` as cases appear.** What has been
happening, and why the click delay shipped.
