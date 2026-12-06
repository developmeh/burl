package run

import (
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/route"
	"burl/builders/internal/telemetry"
)

// Telemetry for a run (ADR-0068). Every helper here is a no-op when
// w.Trace is nil, which is tracing off, and none of them writes to
// w.Stderr: the parity harness compares that with the bash wrapper's byte
// for byte.

// tel is a run's span state, kept beside the World's own.
type tel struct {
	root   *telemetry.Span
	ran    bool
	wakeMs atomic.Int64
	// why is willTake's verdict when it declines a builder.
	why string
}

// Run is one run. Its return is the process's exit status.
func (w *World) Run() int {
	kind := w.Kind
	if kind == "" {
		kind = "build"
	}
	w.t.root = w.Trace.Root("burl.route.run")
	w.t.root.Set("burl.route.kind", kind)
	words := w.Argv
	if len(words) > 2 {
		words = words[:2]
	}
	// Two words, never the arguments: a command line can name anything
	// (ADR-0044 §3).
	w.t.root.Set("burl.route.command", strings.Join(words, " "))
	w.t.root.Set("burl.route.worktree", filepath.Base(w.Pwd))

	rc := w.run()

	outcome := "refused"
	if w.t.ran {
		outcome = "ran"
	}
	w.t.root.Set("burl.route.outcome", outcome)
	w.t.root.Set("burl.route.exit_code", rc)
	w.t.root.Set("burl.route.wake_ms", w.t.wakeMs.Load())
	if w.t.root != nil {
		w.t.root.Error = rc != 0
	}
	w.Trace.End(w.t.root)
	if w.Trace != nil && w.Ship != nil { // rule:telship
		w.Ship(w.Trace)
	}
	return rc
}

// consider opens a builder's consider span.
func (w *World) consider(b config.Builder) *telemetry.Span {
	s := w.Trace.Start("burl.route.consider")
	s.Set("burl.route.builder", b.Name)
	return s
}

// decide closes a consider span with its verdict and the builder's
// machine as it was at that moment.
func (w *World) decide(s *telemetry.Span, b config.Builder, verdict string) {
	if w.Trace == nil {
		return
	}
	s.Set("burl.route.verdict", verdict)
	w.machine(s, b)
	w.Trace.End(s)
}

// machine puts a builder's memory, load and slots on a span.
func (w *World) machine(s *telemetry.Span, b config.Builder) {
	if w.Trace == nil {
		return
	}
	if w.Machine != nil {
		w.Machine(b).Put(s)
	}
	s.Set("burl.machine.slots", b.Slots)
	if w.SlotsHeld != nil {
		paths := make([]string, 0, b.Slots)
		for c := 1; c <= b.Slots; c++ {
			paths = append(paths, w.slot(route.LockName(b.Pool, c, false)))
		}
		if n := w.SlotsHeld(paths); n >= 0 {
			s.Set("burl.machine.slots_held", n)
		}
	}
}

// grant records the slot a run took, how long it waited for it, and the
// builder's machine at that moment, on the root span.
func (w *World) grant(b config.Builder, l *lock, waited time.Duration) {
	if w.Trace == nil {
		return
	}
	w.t.root.Set("burl.route.builder", b.Name)
	w.t.root.Set("burl.route.slot", filepath.Base(l.path))
	w.t.root.Set("burl.route.wait_ms", waited.Milliseconds())
	w.machine(w.t.root, b)
}

// waitSpan opens a wait span for a builder's locks, once: s is the span
// already open, or nil.
func (w *World) waitSpan(s *telemetry.Span, b config.Builder) *telemetry.Span {
	if s != nil || w.Trace == nil {
		return s
	}
	s = w.Trace.Start("burl.route.wait")
	s.Set("burl.route.builder", b.Name)
	return s
}

// wakeSpan opens a wake span; the returned func closes it with whether
// the builder answered afterwards, and adds its time to the run's total.
func (w *World) wakeSpan(b config.Builder) func(answered bool) {
	if w.Trace == nil {
		return func(bool) {}
	}
	s := w.Trace.Start("burl.route.wake")
	s.Set("burl.route.builder", b.Name)
	start := w.Now()
	return func(answered bool) {
		s.Set("burl.route.answered", answered)
		w.t.wakeMs.Add(w.Now().Sub(start).Milliseconds())
		w.Trace.End(s)
	}
}

// execute runs the command, timing it, and reads the local peak RSS after
// (ADR-0068 §3: the largest local process's, never the remote build's).
func (w *World) execute(argv, env []string, keep []*os.File) int {
	w.t.ran = true
	start := w.Now()
	rc := w.Exec(argv, env, keep)
	w.t.root.Set("burl.route.command_ms", w.Now().Sub(start).Milliseconds())
	if w.MaxRSS != nil && w.Trace != nil {
		w.t.root.Set("burl.route.local_maxrss_kb", w.MaxRSS())
	}
	return rc
}
