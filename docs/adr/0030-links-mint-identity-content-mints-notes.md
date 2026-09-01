# 0030. Links mint identity; content mints notes

## Status

Accepted — 2026-08-31.

Resolves Q13 of the memory-store planning round (burl.burl: `questions
2026-08-30.txt`, note 26; the discussion thread is note 27's "Q13
elaboration" and note 30's shadow-tree exchange). Extends the MCP
surface ADR-0015 describes; leans on ADR-0016's no-guessing doctrine and
on the Q14 authorship agreement (note 29). Nothing is implemented.

## Context

burl holds two structures over the same notes and they do not touch. The
tree (`notes.parent_id`) is authored containment: somebody decided this
note lives here. The links table is association: somebody wrote
`[[that]]` in a body, and D7 resync keeps the row honest. Every
graph-shaped consumer so far reads one or the other, never both — and
the tools actively hide the seam: `burl_links_out` and `burl_backlinks`
only return links that resolve to an existing note, so a link to a note
nobody has written is invisible everywhere except the raw body text.

The memory-store work makes this a problem rather than a quirk. A memory
burl's most useful structure is containment (contexts hub → project hubs
→ notes), but a proposed `burl_links_graph` that walks only authored
links cannot see it; and the hub conventions the CONFIG workstream wants
(WS1 in the plan note) kept asking for machinery — `burl_hub_ensure`, a
registry, a kind — whose value over plain markdown nobody could name
(Q2, owed and unanswered).

Q13 asked the narrow question: do tree edges appear in the graph tool's
output? The discussion found the narrow question was hiding three wider
ones — what an unresolved link *is*, what a hub *is*, and where identity
comes from — and this ADR answers all four with one model.

## The options that were on the table

**R — read-side union.** `burl_links_graph` emits `link` edges from the
links table and `tree` edges computed from `parent_id` at query time.
Nothing stored, nothing can drift, backlinks untouched. Cost: only the
tool sees the union; the links table itself still cannot tell a hub
from an orphan, and every future consumer re-implements the union.

**W — write-side materialization.** `note_create`/`note_move`/
`note_delete` maintain parent/child as real link rows. Everything sees
hierarchy for free. Rejected on three grounds, each one this repo has
already paid for once:

- It creates derivable rows that must be kept in sync by every write
  path — the todo.txt done-state failure class, exactly.
- It silently redefines backlinks everywhere: a parent now "links to"
  every child, which changes the meaning of the CONTEXT column and every
  reachability query without any consumer opting in.
- Per Q14, rows carry authorship — and a materialized tree edge needs an
  author for an edge nobody wrote. A row that cannot be honestly
  attributed is a row that should not exist.

**S — the shadow tree (Paul, note 30).** Links create structure the
moment they are written; the tree admits a node only when it has
content. A link to a nonexistent note resolves to a *virtual* note —
visible in the graph, not navigable, zero storage — which *promotes*
into a real tree node when someone first edits its page. This dissolved
R-vs-W (it is R's epistemics with better semantics), but its first
draft left promotion with a fork: two diverged copies each promoting
the same virtual note would mint two unrelated `stable_id`s, two real
notes with one name, and ADR-0016 forbids the merge from guessing them
together.

**S with derived identity — chosen.** The fork closes if both sides
arrive at the same identity without coordinating, and the only mechanism
that guarantees that is derivation: a virtual note's `stable_id` is a
pure function of its link-resolution-normalized title. Random minting
plus storage only narrows the race (the row must sync before either side
promotes); derivation closes it.

## Decision

The model is three layers, each a pure function of the layer below until
a human writes something:

**1. Identity from derivation.** A virtual note's `stable_id` is derived
from its normalized title (hash, in a marked namespace so derived ids
are distinguishable from minted ULID-shaped ids on inspection). Any
device, any session, computes the same id for `[[beamlet]]` with zero
coordination and zero storage. Virtual notes are addressable before they
exist: tools can name them, refusals can cite the id the note would
have, and promotion invalidates nothing that pointed at one.

**2. Membership from links.** `burl_links_graph` emits three edge kinds,
labeled and never conflated:

- `link` — authored and resolved (the links table, as today);
- `tree` — derived from `parent_id` at query time, carrying the sibling
  ordinal so the graph preserves reading order;
- `shadow` — authored and unresolved: the target is a virtual note,
  reported with its derived id and `virtual: true`.

There is no `broken` category because the word stops being true: a link
to a note nobody has written is a link to a note nobody has written
*yet*. Reading an unpromoted virtual note is refused with exactly that
explanation, never answered with an empty body.

Hubs stop being a thing anyone builds. A hub is fan-in: two pages
linking `[[beamlet-design]]` participate in that hub by having written
the links, and the hub is a *lens over the graph* — group backlinks by
target, virtual targets included. It costs nothing to exist, needs no
ensure-tool, no registry, no kind, and converges across copies the
moment their links tables merge, because the identity was derived rather
than coordinated. This dissolves Q2's owed question: a hub's value over
markdown is that it *is* the markdown. `burl_hub_children` reduces to a
fan-in filter of `burl_links_graph`; `burl_hub_ensure` reduces to
writing a link.

One distinction survives: **placement hubs stay real.** CONFIG's
placement rules (session logs under Sessions, unfiled to Inbox) are
containment, and filing a child needs a real parent — a virtual note
never holds a `parent_id` and never has children. So CONFIG keeps
declaring the handful of real placement targets, and everything else —
contexts, topics, cross-project threads — is associative: born virtual,
promoted only when someone has something to say on the hub's own page.

**3. Tree position from content.** Promotion is the one state change in
the model: the first authored write to a virtual note's page creates the
real note, carrying the derived `stable_id` forward, placed by CONFIG's
unfiled rule unless placement says otherwise. That edit is the first
authored event in the note's life, and per Q14 it is what authorship
stamps — the derived id has no author because nobody wrote it, which is
the same principle that disqualified W's tree-edge rows. A promoted
note's members do not move; they were never children, only linkers.
Promotion is non-disruptive by construction.

Because identity is derived, promotion on two diverged copies converges
instead of forking: both sides mint the same `stable_id` with different
bodies, and the merge sees an ordinary content conflict on one note —
the existing diff3/resolver machinery's job, not a new mechanism.

### The storage contract

Whether shadows are ever stored is an *optimization decision*, and this
ADR deliberately leaves it reversible. The contract that is the actual
decision:

- Shadow existence is defined as fan-in: a shadow exists exactly while
  at least one link names it.
- A shadow row (if a cache table is ever added) may contain **nothing
  authored** — only fields derivable from the links table. The moment
  anything authored would attach to one, that is promotion, and the row
  leaves shadow lifecycle permanently.
- Cascade on last-link eviction applies **only** to unpromoted shadows.
  A real note whose last backlink is evicted is an orphan — an honest,
  reportable state — never a deletion candidate.
- Shadow rows are **excluded from the merkle hash**, like Q14's
  authorship: not content. Merge the links tables; re-derive shadows
  after. Two copies' shadow tables for the same links are byte-identical
  anyway.
- If stored, shadows get a **separate table**, not a flag on `notes`:
  consumers opt in, rather than every existing query (tree, search,
  counts, subtree delete) having to remember to opt out — and cascade
  deletion stays structurally away from the real subtree-delete path.

Under those invariants a stored shadow is a cache of a pure function:
drift is a repairable cache miss (re-derive), not the todo.txt class of
silent authority divergence. The first implementation computes shadows
at read time inside `burl_links_graph`; the table is added when a second
consumer (search, a UI pane, fan-in ranking) wants the same answer, and
adding it changes nothing observable but speed.

## Deliberately unresolved

Named here so they are decisions when they happen, not drift:

- **The rename-recycle collision.** Real note "beamlet" derives id
  H(beamlet); later renamed, it keeps its `stable_id` as stable ids
  must. A new `[[beamlet]]` link's shadow now derives an id occupied by
  a note with a different title. Promotion must check occupancy; the
  leaning is to refuse and queue to the resolver (honest, cheap, and the
  case is exotic) rather than invent a deterministic second derivation.
  Decide when promotion is built.
- **Normalization.** The derivation must use exactly the normalization
  link resolution uses — case, whitespace, whatever makes `[[Beamlet]]`
  and `[[beamlet]]` one target must feed the hash identically, or one
  virtual note quietly becomes two. Specify them as one function, not
  two agreeing ones.
- **Id shape audit.** Real stable_ids are ULID-shaped. Before the
  derived namespace is fixed, grep for anything reading creation order
  out of a `stable_id`; the marked prefix exists so nothing can mistake
  a derived id for a timestamped one.

## Consequences

Good:

- No broken links, anywhere, by definition — and the tools stop hiding
  unresolved links, which they do today.
- Hierarchy, association, and absence are all visible in one graph tool
  with labeled edge kinds, while the links table keeps meaning exactly
  "someone wrote this".
- Cross-copy convergence needs no new merge machinery: same links, same
  shadows, same ids; concurrent promotion is a content conflict the
  resolver already owns.
- Q2 dissolves, `burl_hub_ensure` evaporates, `burl_hub_children`
  becomes a filter, and CONFIG shrinks to placement targets — the WS1
  surface gets smaller, not larger.
- Only authored facts are ever stored (or, if cached, only re-derivable
  ones under an invariant that says so).

Bad / costs:

- Promotion is real machinery: occupancy check, placement rule,
  authorship stamp, and the resolver-queue path for the recycle
  collision. It is the M-sized piece and it earns an implementation
  ticket of its own.
- UI must learn to render shadows (faded in graph/CONTEXT surfaces,
  absent from the nav tree) — render rules and a golden.
- The derivation function becomes load-bearing and effectively frozen:
  changing the hash or the normalization after ship re-identifies every
  unpromoted shadow. Version the namespace prefix from day one.
- Virtual notes make title collisions slightly more likely over time
  (promotion mints notes from names), and link resolution across
  duplicate titles inherits whatever ambiguity it has today.

## Confirmation

- `mcp_spec.cr` asserts the three edge kinds, the ordinal on `tree`
  edges, `virtual: true` with a derived id on `shadow` edges, and the
  refusal text on reading an unpromoted virtual note.
- A derivation spec: same normalized title → same id, across processes
  and across a rename of an unrelated note; derived ids never collide
  with the minted namespace by construction.
- A playground scenario (per #221's harness rules — it must assert):
  fork a pair, write `[[same-title]]` on both sides, promote on both,
  merge — assert one note identity with a queued content conflict, not
  two notes.
- The storage contract's invariants become spec text the day a shadows
  table appears: nothing authored, hash-excluded, cascade only below
  promotion.

## More information

- ADR-0015 — the MCP surface this extends (reach, not authorship; the
  graph tool stays read-only, and promotion via MCP is a decision for
  that table's rules when it comes).
- ADR-0016 — the no-guessing doctrine that both killed W's sibling
  ("migrate anchors by diff") and shaped derivation: identity must be a
  total function.
- ADR-0026/0027 — the merge-root and resolver machinery concurrent
  promotion lands on.
- burl.burl notes 25–30 — the planning round this came out of; note 30
  holds the shadow-tree diagrams and the complexity read.
