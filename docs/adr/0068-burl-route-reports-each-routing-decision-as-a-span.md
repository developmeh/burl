# 0068. burl-route reports each routing decision as a span

## Status

Proposed — 2026-12-05.

## Context

On the night of 2026-12-04 the desktop builder sat at load 8 on 32
threads with 29 GB of memory free, while all six of its build slots were
held and ten lanes queued behind them. The slot count was a number a
person had set by hand in `builders.toml`, after measuring one mix of
builds on one day. Nothing recorded how often that number turned work
away from a machine that had room for it, so the mismatch was found by
someone looking at the desktop, not by data.

Paul wants every tool that makes a decision to report it, "so we can
measure the quality of my assumptions". `burl-route run` decides more
than anything else in the fleet: every build any lane runs goes through
it. For each run it

- skips a builder that lacks a feature the run needs, or that is
  reserved;
- asks the desktop whether someone is logged in, and wakes it when it
  does not answer, unless a recent wake already missed;
- takes the desktop only when it answers free and its build path works;
- tries each of a builder's slots once and moves on when all are held;
- waits for one of the AWS box's slots, and wakes the box when it is
  stopped;
- refuses the run when a builder nix may spill work onto is wedged;
- for a local run, waits for a check lock and then a build slot.

Each of these rests on a hand-set number: slot counts, the ask and wake
timeouts, the no-answer TTL. A span per run, with one child per builder
considered, gives each of those numbers a record to be tested against.

## Decision

### 1. One trace per run, one child span per decision

`burl-route run` emits one trace per run. Its root span is
`burl.route.run`, from the moment the run starts to the moment it
returns its exit status. Under it:

- **`burl.route.consider`**, one per builder the run looked at, in the
  order it looked. It covers the time spent deciding about that builder,
  including any ask and wake. Its `burl.route.verdict` says what was
  decided: `taken`, or the reason it was passed over.
- **`burl.route.wake`**, one per wake attempted, with the builder and
  whether it answered afterwards.
- **`burl.route.wait`**, one per wait for a lock, from the first busy
  try to the grant.

The verdicts are a fixed vocabulary, so a query can count them:

| verdict | meaning |
|---|---|
| `taken` | the run took one of this builder's slots |
| `slots_busy` | every slot was held when the run tried them |
| `logged_in` | the desktop answered busy: someone is logged in |
| `no_answer` | it did not answer, and a wake did not bring its build path up |
| `noanswer_cached` | a wake missed within `noanswer_ttl`, so it was not asked again |
| `path_fails` | it answered free, but `nix store ping` failed |
| `no_key` | its ssh key is not readable here |
| `not_answering` | a gateless builder's answers check failed |
| `missing_feature` | it lacks a feature in `BURL_NEEDS` |
| `reserved` | it is reserved for another run |
| `over_budget` | its reading was fresh, and one more build would leave less memory free than its floor, or its load was over its ceiling |
| `wait_timeout` | the run waited `wait_timeout` seconds for one of the builder's locks and was refused (plan 281, DESK-WAIT); `logged_in` also ends a wait on the desktop when someone logs in there |

A builder can set a budget in `builders.toml`: `mem_floor_gib`,
`mem_per_build_gib` and `load_ceiling` (plan 281, SLOTBUDGET). Each
`consider` span for such a builder carries `burl.route.budget`, the
budget's own verdict: `under`, `over_mem`, `over_load`, `stale` (a reading
60 s old or more, which skips the check) or `missing` (no reading, which
also skips it). A builder with no budget gets `off`. Beside the verdict
go the limits the check used, `burl.route.budget_mem_floor_bytes`,
`burl.route.budget_mem_per_build_bytes` and
`burl.route.budget_load_ceiling`, and the reading it compared them with,
`burl.route.budget_mem_available_bytes`, `burl.route.budget_load1` and
`burl.route.budget_stat_age_s`. A missing reading puts no reading
attributes. When the builder that waits is over its budget, the run waits
for it as it waits for a busy slot, and the `wait` span carries the same
attributes. `burl-route plan` reads the same budget at the same point and
shows it as a `budget:` line, so a plan and a run name the same builder
(SLOTPLAN). A plan makes no span.

### 2. Every builder considered carries what its machine looked like

A verdict alone cannot test a slot count. "All six desk slots busy" is
only a wrong number when the desktop had memory and CPU to spare at that
moment. So each `consider` span, and the root span for the builder that
was taken, carries the machine's state as it was read at that moment:

- `burl.machine.mem_available_bytes` and `burl.machine.mem_total_bytes`;
- `burl.machine.load1`;
- `burl.machine.slots`, the configured count, and
  `burl.machine.slots_held`, read off `/proc/locks` without taking a lock
  (on the root span it counts the run's own slot);
- `burl.machine.stat_age_s`, how old the reading was.

**The reading must cost the run nothing it would not otherwise spend.**
The laptop is read from `/proc/meminfo` and `/proc/loadavg`. A remote
builder is never asked: the desktop's ssh key runs only `ask`, `hold` and
the daemon, and a new remote verb would mean another round trip of up to
`ask_timeout` on every run. Instead, a remote builder may name a
`stat_file` in `builders.toml`: a `buildbox.stat` event the fleet pane's
kwike reader already keeps current, up to 30 seconds old. With no
`stat_file`, or an unreadable one, the memory and load attributes are
absent, never zero, so a query cannot mistake a missing reading for an
idle machine. `stat_age_s` lets a query drop stale readings.

### 3. The root span carries the outcome

`burl.route.kind`, `burl.route.builder` (the one taken, or empty),
`burl.route.slot` (the lock file's name), `burl.route.wait_ms`,
`burl.route.wake_ms`, `burl.route.command_ms`, `burl.route.exit_code`,
`burl.route.outcome` (`ran` or `refused`), `burl.route.pinned`,
`burl.route.command` (the first two words of the command, such as
`nix build` or `just check`) and `burl.route.worktree` (the working
directory's last path component, such as `burl-lane-routetel`). A run
that exits non-zero has span status error; a refusal is error too.

**Peak memory is measured only where it can be measured honestly.**
`burl.route.local_maxrss_kb` is `getrusage(RUSAGE_CHILDREN)`'s
`ru_maxrss` after the command ends: the peak resident set of the largest
single process the command started on the laptop. It is not the build's
memory. For a remote build the derivations run under the builder's
nix-daemon, and their peak is in a cgroup there that this process cannot
see, so the attribute measures only the local client. A per-build peak on
the builder needs the daemon side, and is left for a later change.

### 4. Settings and transport follow ADR-0044

The endpoint, the CA file and the switch are resolved exactly as
ADR-0044 §4 resolves them for burl-ui and burl-mcp: `BURL_TRACE`,
`BURL_TRACE_ENDPOINT` and `BURL_TRACE_CA_FILE`, then the `OTEL_*`
variables, then `settings.json`'s three tracing keys, then off. So the
machine that has tracing on in burl-ui's panel exports burl-route's spans
too, to the same collector. The encoding is the OTLP/JSON that ADR-0044
§6 specifies, with hex ids, integer enums and quoted 64-bit integers. The
resource carries `service.name` = `burl-route`, `host.name`, and
`telemetry.sdk.language` = `go`. It is written with Go's standard
library, so `go.mod` gains no module.

§3 of ADR-0044 applies unchanged: the span holds no content. The command
is cut to its first two words, the working directory to its last
component, and a desktop's `busy` reason, which can name a user, is
reduced to the verdict `logged_in`.

### 5. Telemetry never slows or fails a build

A run builds its spans in memory while it works. When it ends, after its
locks are released, it starts a copy of itself as `burl-route export`,
in a new session, with the spans on its standard input, and returns
without waiting for it. The export posts once, with a 5-second timeout,
and exits. Its standard output and error are `/dev/null`; a failure is
written to `~/.cache/burl-route/last-export-error`, and the next success
removes that file, so a collector that stopped taking spans can be found
without a log. So the run's own exit is delayed only by writing a
few kilobytes to a pipe, and a stall watchdog that kills the run's
process group cannot reach the export.

With tracing off, nothing is built and nothing is started. No telemetry
path writes to the run's standard error, which the parity harness
compares with the bash wrapper's byte for byte.

## Consequences

- The question that started this, "how often did a run find every desk
  slot busy while the desktop had more than 10 GB free", becomes one
  TraceQL query over `burl.route.consider` spans.
- A `stat_file` key in `builders.toml` is new, and the config parser
  refuses unknown keys, so an older `burl-route` refuses a file that has
  one. Install the new binary before adding the key.
- A remote builder's memory and load come from the fleet pane's kwike
  reader. When that pane is not running, the readings go stale, and
  `stat_age_s` says so.
- Per-machine samples arrive only when a run happens. A machine that no
  run touches has no record, which is the time its numbers matter least.
- Peak memory of a remote build is not measured, as §3 says.

## References

- **ADR-0044.** `docs/adr/0044-a-span-carries-measurements-and-never-content.md`;
  §3 content rules, §4 endpoint precedence, §6 OTLP/JSON encoding.
- **burl-route.** `nix/builders/cmd/burl-route`, `nix/builders/internal/run`;
  plan 1352.
- **The fleet pane's kwike reader.** `nix/fleetwatch/claude-buildbox-watch.sh`;
  `~/.cache/claude-buildbox-watch/deskbox-stream/stat.json`.
- **This change.** burl.burl todo note 2158 (ROUTETEL).
