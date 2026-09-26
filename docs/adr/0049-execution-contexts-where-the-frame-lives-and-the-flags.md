# 0049. Execution contexts: which ones burl runs, where the frame lives, and the flags that allow it

## Status

**Accepted — 2026-09-25.** Paul ruled **option B**: the frame stays on
the main thread in the default context, and blocking work goes to a
context of its own. It was ruled **on the condition that Crystal is
bumped first**. Paul: "nix packages doesn't offer a new crystal
https://github.com/NixOS/nixpkgs/pull/563879 is the MR I opened so we can
create our own or screw around the problem somehow". The flake overlays
that PR's `crystal_1_21` (**1.21.0**) over the pinned nixpkgs' 1.19.1
(`nix/crystal-pr/`, `flake.nix`). The measurements below were taken on
1.19.1 and stand as the record of what was ruled on. Slice S1 re-measures
the stdlib facts on 1.21.0. Relayed by the coordinator, and recorded on
burl note 196.

**Amended 2026-09-25, on measurement of 1.21.0:** execution contexts are
Crystal 1.21's *default* runtime, and no flag is needed. `concurrent.cr:5`
requires `fiber/execution_context` unless `-Dwithout_mt` (the new opt-out)
or a bare `-Dpreview_mt` is set, and `-Dpreview_mt` alone is deprecated
(`crystal/scheduler.cr:7-12`). `@[Experimental]` is gone. The default
context is still `Parallel.default(1)`, hijacking the main thread
(`execution_context.cr:124`, `parallel.cr:86`). So the Crystal bump is
itself the runtime switch, and **"Build flags, if B is taken" below is
superseded**: burl passes no flag, and a build that passed
`-Dwithout_mt` would be the opt-out. The rest of that section (a startup
assertion, and a check that nothing resizes the default context) stands,
and it is slice S1.

**Amended again 2026-09-26: the premise of the ruling is false on 1.21,
measured.** Blocking calls are wrapped in `Fiber.syscall` (`getaddrinfo`,
`File.open`). The execution-context monitor ticks every 10 ms and hands
the scheduler of any thread still inside such a call to a pool thread
(stdlib `fiber/execution_context/monitor.cr:75-86`). The main fiber of the
default context is not exempt. Measured:

- A 12-line program doing a slow resolve on the main fiber. On 1.19.1 it
  stays on the same thread at 0, 50 and 500 ms. On 1.21.0 it migrates at
  50 and 500 ms (3 of 3 at 500 ms). In an `Isolated` context it stays on
  the same thread 9 of 9, but that thread is not the main thread.
- The render scenario `settings-font-increased` drew a blank frame in 3
  of 30 runs on 1.21 and 0 of 30 on 1.19. With `FramePin` (S1), those 3 of
  30 became `Unpinned` crashes.
- S0's resolver control on 1.21 reported no stall, while the app logged
  428 "FBO: Framebuffer object can not be created": the frame was drawing
  from a thread with no GL context. With `FramePin` it crashes at once.

So option B as written does not keep the frame on the main thread on
1.21. The choice between (i) an `Isolated` frame, (ii) `-Dwithout_mt`,
(iii) staying on 1.19.1, (iv) keeping syscalls off the frame, and (v)
keeping the monitor off the main thread's scheduler goes back to Paul
as a question. This ADR is Accepted on a premise that no longer holds
until he answers.

**Amended a third time, 2026-09-26: a correction and two citations.**

*Correction.* The lane's reports of the night before said a call must
last "longer than the monitor's 10 ms tick" to move the frame. **That is
wrong.** The monitor's `transfer_schedulers_blocked_on_syscall` takes no
time argument and checks no age (stdlib `monitor.cr:75-86`; its siblings
`increase_parallelism(now)` and `collect_stacks(now)` are the time-gated
ones). A scheduler is handed off if its thread is inside a wrapped call
(`EventLoop#open` or `getaddrinfo`, the only two on Linux) at the instant
of a tick, however short the call. Measured: 200,000 opens of `/dev/null`,
each a few microseconds, moved the main fiber in 10 of 10 runs on 1.21.0,
after between 2,134 and 68,263 opens. On 1.19.1 the same loop stayed put
in 10 of 10. So the exposure is a probability per open, roughly the time
spent inside wrapped calls divided by 10 ms, and not a list of slow calls
to audit. On one startup of the `settings-font-increased` script, about
4.5 ms inside `open` predicts a 0.36 chance of a migration, against 2 of
5 observed. That figure counts SQLite's own opens too, which are not
wrapped, so it overstates the exposure.

*Citations for the main-thread rule* (fetched 2026-09-26). GLFW's
[introduction, "Thread safety"](https://www.glfw.org/docs/latest/intro_guide.html):
"Initialization, termination, event processing and the creation and
destruction of windows, cursors and OpenGL and OpenGL ES contexts are all
restricted to the main thread due to limitations of one or several
platforms", and "all callbacks except for the error callback will only
be called on that thread". That is GLFW's contract on **every**
platform, not only macOS. So option (i), a frame in an `Isolated` context
on a non-main thread, is outside it everywhere. Apple's
[Thread Safety Summary](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/Multithreading/ThreadSafetySummary/ThreadSafetySummary.html),
"NSView Restrictions": "You should create, destroy, resize, move, and
perform other operations on `NSView` objects only from the main thread
of an application."

Crystal issue #17353 (open) is **not** a source for that rule. It
reports post-1.21 `--release` programs on macOS raising "Thread#execution_context
cannot be nil", a failure of the execution-context machinery itself, and
it is cited only as that: a darwin risk under every option that keeps
execution contexts on.

**Re-ruled 2026-09-26 (Paul, relayed by the coordinator, recorded on
#569): option (v-a).** B stands, and the frame stays in the default
context on the main thread. burl-ui reopens
`Fiber::ExecutionContext::Monitor#transfer_schedulers_blocked_on_syscall`
so that the scheduler whose thread is the main thread is never handed
off (`ui/src/burl_ui/sticky_main.cr`). It carries four guards: a
compile-time `{% raise %}` outside the tested Crystal 1.21.0; the
startup assertion that the default context has capacity 1
(`Burl::Runtime`); `FramePin`; and a spec that makes a slow
`Fiber.syscall` on the main fiber and asserts its thread is unchanged,
which is red with the reopen removed.

- *Ordering:* the main-thread skip must come before `detach_syscall?`,
  because that call is a compare-and-set that clears the scheduler's
  syscall flag. Asked first and then not acted on, the blocked thread's
  own `leave_syscall?` fails, re-enqueues the frame fiber and checks the
  thread back into the pool, leaving a scheduler with no thread, i.e. a
  hang.
- *Starvation cost:* an open or a DNS lookup made from the frame's
  context blocks every fiber of the default context for its duration,
  exactly as on 1.19. S0's resolver control on the (v-a) build stalls the
  frame 3004 ms on the main thread instead of migrating, and moving that
  work to other contexts is the rest of this plan.
- *Fail-open data race:* the main thread is written once by
  `StickyMain.record!` at startup and read by the monitor thread with no
  happens-before edge. The race fails open (a nil read skips nothing, so
  the frame could migrate as on stock 1.21) for at most the monitor's
  first pass after program start.

As proposed, 2026-09-25: This is #569's first ADR. It was written by
lane-569 at Paul's request via the coordinator and measured against
master `2a773a15`. **No option below is ruled.** The recommendation is
labelled as one, and Paul rules. ADR-0050 (SQLite) and ADR-0051 (the
boundary and scripted determinism) depend on this one. It amends
ADR-0012's "on the same thread the UI event loop runs"
(`0012-single-process-data-library.md:51`) whichever option is taken,
except option A.

## Context

burl runs every fiber on one OS thread. A fiber yields only where
Crystal's scheduler controls the wait, so anything that blocks *the
thread* blocks the frame, whichever fiber made the call. #569 lists the
members of that class: DNS, SQLite, and file I/O. Each claim below was
measured at `2a773a15` unless it says *recalled*.

**The toolchain.** The flake's pinned nixpkgs (`flake.lock`, rev
`b7c2ada9`) gives `crystal-1.19.1`. This was measured by
`nix eval .#packages.x86_64-linux.burl-ui.nativeBuildInputs`, whose
first entry is `/nix/store/7hbs2ffi…-crystal-1.19.1`. Its stdlib ships
`Fiber::ExecutionContext` with `Concurrent`, `Parallel` and `Isolated`
(`lib/crystal/fiber/execution_context/`). The stdlib marks it
`@[Experimental]` and refuses to compile without **both**
`-Dpreview_mt` and `-Dexecution_context`
(`fiber/execution_context.cr:8-9`). No burl binary sets either flag. The
builds are `ui/flake-module.nix:727` (burl-ui),
`backend/flake-module.nix:109` (burl-mcp) and `:167` (burl-backend). The
flake *does* already compile one binary with `-Dpreview_mt`:
crystalline, at `nix/crystalline/package.nix:66`. So the toolchain
builds MT code here. Whether burl's own dependency set (raylib-cr,
crystal-sqlite3 v0.23.0, cmark) builds and runs under the flags is
**not measured**. That is slice 1 of the plan.

**Three facts from the stdlib decide most of the option space**
(measured, `lib/crystal/fiber/`):

1. The default context is `Parallel.default(1)`
   (`execution_context.cr:87`), created with `hijack: true`
   (`execution_context/parallel.cr:79`). It takes over the main thread,
   and its parallelism is 1 until something calls `#resize`.
2. A `Parallel` context's fibers "can be resumed by multiple system
   threads in this context" (`execution_context.cr:46`). If the default
   context were ever resized above 1, the main fiber could move off the
   main thread.
3. `Isolated.new` "starts a new thread" (`execution_context/isolated.cr`,
   `#initialize`). It never adopts the calling thread.

**The GL context is thread-bound.** Every frame is FFI into
raylib/GLFW/OpenGL (`ui/src/ui.cr:1113-1116` enumerates it), and GL
calls must come from the thread that made the context current. That is
*recalled* GL semantics, not measured here. On macOS, GLFW also requires
window creation and event polling on the process's **main thread**.
That too is *recalled* (GLFW's own documentation) and has never been
tested in this tree. It matters because `aarch64-darwin` is a supported
system (`flake.nix:23`).

**Today's cooperative-safety arguments are written down, and each names
the flag.** These comments state that a property holds *because* the
binary is not `-Dpreview_mt`:

- `burl-otel/src/burl_otel/queue.cr:32-44`: no mutex on the span queue.
  It names the four methods that would need one.
- `backend/src/burl/serve/blobs.cr:62-65`: "under `-Dpreview_mt` it
  does not hold and this wants a lock".
- `backend/src/burl/instance.cr:611-616`: `vet` reads the database in
  the listener fiber, which is safe "only while the frame loop is parked
  at its one `Fiber.yield`".
- `ui/src/ui.cr:1113-1140` and `:912-920`: the frame loop's single yield
  and the blocking `getaddrinfo`.
- `backend/src/burl/serve/gate.cr:55-59` is the one that already carries
  a `Mutex` against the flag.

`ui/spec/app_trace_spec.cr:342-375` pins exactly one `Fiber.yield` in
the frame loop, as a source assertion, and says so. The Open line "The
fiber-safety invariant is wider than its check" records that the real
property is wider: no fiber has a SQLite statement in flight at any
yield. The same line notes that `app_serve.cr:218` spawns
`host.listen`, which can reach the database.

**Existing spawns.** There are seven `spawn` sites in `ui/src`,
`backend/src` and `burl-otel/src` (measured by
`grep -rn '\bspawn\b'`, excluding comments and `Process`):

- `app_pull.cr:231` and `:332`
- `app_serve.cr:218`
- `app_file_menu.cr:1019`
- `instance.cr:563` and `:587`
- `discovery/responder.cr:118`
- `cli.cr:1201`
- `exporter.cr:284`

Under execution contexts, `::spawn` "spawns into the execution context
of the current fiber" (`execution_context.cr:27`). So every one of them
lands in whatever context the frame is in.

## Options

**A. No threads. Chunk and yield more.**
- *Cost:* none in the build.
- *Buys:* nothing moves, and every comment above stays true.
- *Fails:* `getaddrinfo` and a single SQLite statement (a `VACUUM`, a
  checkpoint) are one C call each and cannot be split. #569's AC 1 and
  AC 2 are unreachable by construction.

**B. Flags on. The frame stays in the default context on the main
thread, and blocking work goes to a context of its own.**
- *Cost:* both flags on every burl binary. `Mutex` and `Channel` become
  their thread-safe forms everywhere, and the GC is the threaded one
  (*recalled*). A new invariant is that **the default context is never
  resized**, because fact 2 makes a resize silently move the main fiber
  off the GL thread. That wants a check, not a comment.
- *Buys:* raylib stays on the thread GLFW made it on, which is also the
  macOS main thread. Every existing `spawn` stays in the default
  context, so today's cooperative arguments keep holding **for what does
  not move**. Only work that is deliberately handed to the blocking
  context runs in parallel.
- *Fails:* every comment in the list above becomes true only "inside the
  default context". The code that moves has to be re-argued one site at
  a time. That is the point, and it is also the risk.

**C. The frame in an `Isolated` context. The default context is resized
for everything else.**
- *Cost:* `InitWindow` and the whole frame move to a new thread (fact
  3).
- *Buys:* this is the stdlib's own GUI example (`Isolated`'s doc). The
  frame thread runs no other fiber ever, so a spawned listener can never
  hold it.
- *Fails:* on macOS the window is not on the main thread (*recalled*
  GLFW constraint). A supported system (`flake.nix:23`) breaks, in a way
  nothing in this repo can witness, since no darwin runner exists.

**D. Blocking work in a second process (the burl-mcp shape), with no
thread flags.**
- *Cost:* an IPC protocol and a worker lifecycle. It overturns ADR-0012
  ("one process").
- *Buys:* no MT flags. It gives crash isolation, and it reuses
  ADR-0015's two-writer design, which `concurrency_spec.cr` already
  tests.
- *Fails:* DNS for OTel and the serve pull client stay in-process
  (`exporter.cr:61-76`, `app_pull.cr:231`), so AC 1 still needs threads
  or its own worker. The UI's own reads stay on the frame either way.

**E. `-Dpreview_mt` alone, the legacy multi-threaded scheduler.**
- *Cost:* one flag.
- *Buys:* nothing that B does not.
- *Fails:* it starts 4 worker threads by default
  (`crystal/scheduler.cr:220-235`, "currently hardcoded to 4"), and
  spawned fibers are placed across them with no way to say which work
  goes where. Every cooperative argument above breaks at once, and
  scripted scenarios lose their ordering. It is listed so that it is
  priced, not proposed.

**Inside B: what kind of context the blocking work gets.** This is a
mechanics question, priced here so the coordinator can rule it:

- *One `Concurrent` context named `blocking`* (one thread, fibers
  serial). It is cheap and ordered. But a dead resolver queues a save
  behind it.
- *One `Isolated` per job.* Nothing queues behind anything. It costs a
  thread per job (creation cost not measured) and gives no bound on how
  many run at once.
- *A small `Parallel` pool.* It bounds the count and nothing queues
  behind one slow job. But two jobs can run at once, which ADR-0050
  must then allow for SQLite.

## Decision

**Ruled 2026-09-25 (Paul): B, with Crystal bumped to 1.21.0 first.** The
recommendation below is kept as written.

*Recommended:* **B**, with the blocking work in a small number of
`Concurrent` contexts, one per kind of resource (network, and the
database per ADR-0050). The reason is that it is the only option that
keeps the GL context on the main thread on every supported system and
leaves every existing fiber exactly where it runs today.

## Build flags, if B is taken

- `-Dpreview_mt -Dexecution_context` on the burl-ui, burl-mcp and
  burl-backend builds, and on the spec builds that link the same code,
  so specs run the scheduler the binaries run.
- A startup assertion that the frame loop's fiber runs in
  `Fiber::ExecutionContext.default` and on the thread that called
  `InitWindow`, plus a source check that nothing calls `#resize` on the
  default context. `app_trace_spec.cr:342` is the precedent: a source
  assertion that says it is one.
- `CRYSTAL_WORKERS` is read by `default_workers_count`
  (`execution_context.cr:98`). It sizes nothing unless code asks for it,
  and burl would not.

## Consequences

- #569's AC 5 asks for "the rule for new code". The rule this ADR
  implies: **a call that can block the thread (a libc resolver, SQLite,
  a regular-file read or write) is made from a blocking context, never
  from the default one**. Where that rule is written (the Work guidance,
  which Paul accepts) is the plan's business.
- ADR-0012's "same thread" clause is amended rather than superseded:
  still one process, and the data layer is still a library, but not
  necessarily called from the frame's thread.
- The comments listed under *Context* each gain a qualifier ("inside
  the default context") or a lock, in the slice that moves the code they
  guard, and not before.

## What this does not decide

- SQLite's threading model (ADR-0050) and what crosses a boundary
  (ADR-0051).
- Whether burl-mcp and burl-backend move anything off their main fiber.
  They get the flags so that the shared library code compiles one way.
  Nothing in #569 asks them to change behaviour, and AC 3 is a
  regression probe.
- The macOS main-thread claim is recalled, not measured. If Paul rules
  C, it must be measured first on a Mac.
