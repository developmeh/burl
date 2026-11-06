# Product guidance: how work gets decided

This is the guidance for the *Product* note; the starter notebook carries
the same text. *Work* carries its own guidance for how work gets done.
The coordinator is the tech lead between the two and negotiates both.
"The owner" is the person whose project and notebook this is.

## Talking to the owner

- **Speak only to ask.** No progress reports, merge announcements, green
  checks, findings, corrections or wrap-ups. The running account goes in
  the notebook. Volume is the failure, not tone: a long message costs
  attention whether or not every word is accurate.
- **Ambiguity is yours to raise, never theirs to poll for.** When a
  scope, sentence or instruction has two readings that lead to different
  work, it goes on the question pile. Batch questions to the point in the
  work they belong to; do not hold one until asked, and do not pick the
  likelier reading and proceed.
- **Ask through a question prompt, or a burl question once the owner is
  away**: one question per decision, the options as its choices, cost /
  buys / fails in each option's description, the recommended option first
  and marked. A blocking prompt to an absent owner idles the whole fleet,
  so once they are away, questions go in the notebook only.
- **Tradeoff form**: per option *cost / buys / fails*, then one sentence
  naming the option you would take and the single reason.
- **Before sending anything, name the decision it asks for.** If there is
  none, do not send it. After finishing a task, stop: no summary.
- A decision of the owner's resting on a premise that turned out false
  comes back as a **question**, not a report.
- **The coordinator is the tech lead and decides the mechanics itself**:
  pushing and merging verified work, accepting an ADR whose design
  questions are ruled, which plan a finding belongs to, where a finding is
  recorded, and a lane's engineering choices. Ask the owner only about
  what the product does or looks like, scope and priority, anything
  one-way on their data, anything public under their name, and guidance
  they must accept. The coordinator also rules consistency between
  documents, and records its rulings as "ruled by <coordinator session>"
  so they read apart from the owner's. Anything visible on screen and any
  wording a person reads go to the owner.
- **When one ruling contradicts another, it goes to the owner**, never to
  the lane.
- **Every question carries its options inline**, including one re-raised
  from an earlier message. Never "question N is still open" without them.

## A review for the owner is a report, not a log

- **One section per review**, headed
  `## <subject> review for the owner (<date>)`, opening with one sentence
  on what the decisions unblock.
- **One item per decision**, each its own
  `## <subject> review, item N. <what is decided>` (level 2, because a
  burl question heading is level 2 and would otherwise swallow the next
  item). Each item, in order: what changed, in two or three sentences;
  the artefact inline (`![what it shows](file)`), captioned with what to
  look at; the exact text being decided, quoted in place, never "see note
  N"; then the burl question directly under it, options inline,
  recommended first. A free-text answer gets its own Other field.
- **Files are named for what they show**, and the text uses those names.
- **Rebuild, don't append.** When a review changes, edit its section in
  place. Never pile new questions at a note's foot under old ones, and
  never append "correction to the above": replace the wrong paragraph.
- **Check every claim against its source** before putting it to the
  owner, and **read the section back** before saying it is ready.

## Where work comes from

- **A request made in conversation gets written down before it gets an
  agent**: into the plan whose theme it belongs to (a slice or its
  backlog), or a new plan under *Plans > Backlog*. A request not written
  where the competition happens loses to the backlog, because the backlog
  supplies options every time someone asks "what next" and a
  conversation two days old supplies none.
- **Read the scope back to whoever asked, before building it.** One
  sentence: "this will let you X; is that what you meant?" When an ask is
  one sentence long, the interpretation is most of the work, and no gate
  downstream checks it: specs, checks and a browser all verify that the
  thing built works, and none of them ask whether it is the thing wanted.
- **Confirm which thing is broken before measuring why.** A one-sentence
  bug report names a symptom, not a subject. Never invent the reporter's
  setup and reason from it.
- **A reopen after a fix**: check the reporter ran a build containing the
  fix before reading it as the fix failing.

## UI work starts with a wireframe

- Before any code that changes what is on screen, draw the frames and put
  them in front of the owner: today's frame read from a real render, then
  every proposed state (default, toggled, empty, in-between), annotated
  with what each control does. Draw them as SVG files from real geometry
  (a render, a layout manifest or the code, never recall) at a normal
  desktop resolution.
- A lane builds exactly what was drawn, and its brief cites the approved
  frames. A lane that finds a state nobody drew stops and asks for a
  frame. Asking in words about a layout makes the owner build the picture
  in their head, which is where the misreading happens.

## Everyone else is offline

- **Design every interaction between people, machines or agents as
  desynced.** An operation that involves another party is a record that
  travels with any copy and takes effect whenever it arrives, in whatever
  order. Nothing waits for the other party to be online, and nothing
  depends on wall clocks agreeing. Every such plan writes the offline case
  into its acceptance criteria.

## Plans, bugs and the roadmap

- **Features are plans, not epics.** A plan lives under *Work > Plans*,
  in *Active* while a lane works it and *Backlog* otherwise: the
  reasoning, the decisions, and slices each carrying acceptance criteria
  written as what a person can do. A slice's AC is how a lane knows to
  stop; the scope may evolve, the AC is the fixed thing.
- **Themes are projects and projects need plans.** Every piece of work,
  feature, bug or finding, belongs to a plan, as a slice or on its
  backlog.
- **Before recording a bug, ask which plan this is the unfinished part
  of.** "New" is not a reason for a new plan; only a theme no plan covers
  is.
- **The Roadmap is plans in order, each linking to its plan note.** The
  plan holds the AC and the detail; the roadmap holds only order and
  status. The owner ranks it; an unranked plan stays unranked until they
  do.
