package run

import (
	"bytes"
	"strings"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/route"
	"burl/builders/internal/telemetry"
)

// budgetWorld is telWorld with the desktop's starting budget from
// fleet-post note 14 (an 8 GiB floor, 4 GiB per build, a load ceiling of
// 24) and the desktop's stat_file reading as stat.
func budgetWorld(t *testing.T, stat telemetry.MachineStat) (*World, *[]*telemetry.Trace) {
	t.Helper()
	w, shipped := telWorld(t, "boxcheck", 0)
	for i := range w.Cfg.Builders {
		if b := &w.Cfg.Builders[i]; b.Name == "desktop" {
			b.MemFloorGiB, b.MemPerBuildGiB, b.LoadCeiling = 8, 4, 24
		}
	}
	w.Stat = func(b config.Builder) telemetry.MachineStat {
		if b.Name == "desktop" {
			return stat
		}
		return telemetry.MachineStat{}
	}
	return w, shipped
}

func reading(freeGiB, load float64, age time.Duration) telemetry.MachineStat {
	return telemetry.MachineStat{OK: true, MemAvailable: int64(freeGiB * (1 << 30)), MemTotal: 47 << 30, Load1: load, Age: age}
}

// routed runs w and returns the builder taken, the desktop's consider span
// and stderr.
func routed(t *testing.T, w *World, shipped *[]*telemetry.Trace) (string, map[string]any, string) {
	t.Helper()
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d: %s", rc, w.Stderr)
	}
	tr := (*shipped)[0]
	root := attrs(spansNamed(tr, "burl.route.run")[0])
	var desk map[string]any
	for _, s := range spansNamed(tr, "burl.route.consider") {
		if a := attrs(s); a["burl.route.builder"] == "desktop" {
			desk = a
		}
	}
	return root["burl.route.builder"].(string), desk, w.Stderr.(*bytes.Buffer).String()
}

// Fresh, and a build would leave 7 GiB of an 11 GiB reading: the desktop is
// passed over as over_budget, its slot left free, and the box takes the run.
// The span carries what the gate compared.
func TestBudgetFreshOverPassesTheDesktopOver(t *testing.T) {
	w, shipped := budgetWorld(t, reading(11, 2, 10*time.Second))
	got, d, out := routed(t, w, shipped)
	if got != "aws" {
		t.Fatalf("taken by %q, want aws: %s", got, out)
	}
	if d["burl.route.verdict"] != "over_budget" || d["burl.route.budget"] != "over_mem" {
		t.Fatalf("desktop span: %v", d)
	}
	if d["burl.route.budget_mem_available_bytes"] != int64(11<<30) || d["burl.route.budget_mem_floor_bytes"] != int64(8<<30) ||
		d["burl.route.budget_mem_per_build_bytes"] != int64(4<<30) || d["burl.route.budget_stat_age_s"] != int64(10) {
		t.Fatalf("desktop span numbers: %v", d)
	}
	if !strings.Contains(out, "the desktop has 11.0 GiB free") || !strings.Contains(out, "using the AWS box") {
		t.Fatalf("stderr: %s", out)
	}
	if l := try(w.slot(route.LockName("deskcheck", 1, false))); l == nil {
		t.Fatal("the desktop's slot is held after the run")
	} else {
		l.f.Close()
	}
}

// Fresh, with room: the desktop takes the run, and its span says the gate
// passed it.
func TestBudgetFreshUnderTakesTheDesktop(t *testing.T) {
	w, shipped := budgetWorld(t, reading(30, 2, 10*time.Second))
	got, d, _ := routed(t, w, shipped)
	if got != "desktop" || d["burl.route.verdict"] != "taken" || d["burl.route.budget"] != "under" {
		t.Fatalf("taken by %q: %v", got, d)
	}
}

// The same low memory read 90 s ago says nothing about now: the gate is
// skipped, and the desktop takes the run.
func TestBudgetStaleIsSkipped(t *testing.T) {
	w, shipped := budgetWorld(t, reading(1, 80, 90*time.Second))
	got, d, _ := routed(t, w, shipped)
	if got != "desktop" || d["burl.route.budget"] != "stale" || d["burl.route.budget_stat_age_s"] != int64(90) {
		t.Fatalf("taken by %q: %v", got, d)
	}
}

// No reading at all: never blocks.
func TestBudgetMissingIsSkipped(t *testing.T) {
	w, shipped := budgetWorld(t, telemetry.MachineStat{})
	got, d, _ := routed(t, w, shipped)
	if got != "desktop" || d["burl.route.budget"] != "missing" {
		t.Fatalf("taken by %q: %v", got, d)
	}
	w, shipped = budgetWorld(t, telemetry.MachineStat{})
	w.Stat = nil
	if got, _, _ := routed(t, w, shipped); got != "desktop" {
		t.Fatalf("with no reader, taken by %q", got)
	}
}

// Plenty of memory, but a load over the ceiling.
func TestBudgetLoadOverPassesTheDesktopOver(t *testing.T) {
	w, shipped := budgetWorld(t, reading(30, 24.5, 5*time.Second))
	got, d, out := routed(t, w, shipped)
	if got != "aws" || d["burl.route.verdict"] != "over_budget" || d["burl.route.budget"] != "over_load" || d["burl.route.budget_load1"] != 24.5 {
		t.Fatalf("taken by %q: %v", got, d)
	}
	if !strings.Contains(out, "the desktop's load is 24.5, over its ceiling of 24") {
		t.Fatalf("stderr: %s", out)
	}
}

// The builder that waits, over its budget, waits: it is tried again every
// 10 s, as a busy slot is, and takes the run once the reading is under.
// The wait span says why it waited.
func TestBudgetTheWaiterWaitsWhileOver(t *testing.T) {
	w, shipped := telWorld(t, "boxcheck", 0)
	w.Probes = &deskProbes{first: "busy session 3", askAt: -1, pathAt: -1, clock: newClock()}
	for i := range w.Cfg.Builders {
		if b := &w.Cfg.Builders[i]; b.Name == "aws" {
			b.MemFloorGiB, b.MemPerBuildGiB = 8, 4
		}
	}
	reads := 0
	w.Stat = func(b config.Builder) telemetry.MachineStat {
		if b.Name != "aws" {
			return telemetry.MachineStat{}
		}
		reads++
		if reads <= 3 {
			return reading(10, 1, time.Second)
		}
		return reading(60, 1, time.Second)
	}
	if rc := w.Run(); rc != 0 {
		t.Fatalf("rc %d: %s", rc, w.Stderr)
	}
	tr := (*shipped)[0]
	if r := attrs(spansNamed(tr, "burl.route.run")[0]); r["burl.route.builder"] != "aws" || r["burl.route.wait_ms"] != int64(30_000) {
		t.Fatalf("root: %v", r)
	}
	ws := spansNamed(tr, "burl.route.wait")
	if len(ws) != 1 || attrs(ws[0])["burl.route.budget"] != "over_mem" {
		t.Fatalf("wait spans: %d %v", len(ws), ws)
	}
	if out := w.Stderr.(*bytes.Buffer).String(); strings.Count(out, "over its budget") != 1 {
		t.Fatalf("want the wait announced once: %s", out)
	}
}
