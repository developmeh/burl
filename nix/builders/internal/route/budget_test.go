package route

import (
	"strings"
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/telemetry"
)

// SLOTPLAN (plan 281): burl-route plan reads each builder's budget as
// burl-route run does, so the two name the same builder.

const gb = int64(1) << 30

// budgeted is the example with the desktop's budget switched on (8 GiB
// floor, 4 GiB a build, load ceiling 24), the starting values the example
// carries commented out.
func budgeted(t *testing.T) *config.Config {
	t.Helper()
	c := cfg(t)
	for i := range c.Builders {
		if c.Builders[i].Name == "desktop" {
			c.Builders[i].MemFloorGiB, c.Builders[i].MemPerBuildGiB, c.Builders[i].LoadCeiling = 8, 4, 24
		}
	}
	return c
}

func reading(freeGiB int64, load float64, age time.Duration) telemetry.MachineStat {
	return telemetry.MachineStat{OK: true, MemAvailable: freeGiB * gb, MemTotal: 47 * gb, Load1: load, Age: age}
}

func planWith(t *testing.T, c *config.Config, f *fake) (*Plan, string) {
	t.Helper()
	p := Decide(c, Request{Kind: "boxcheck", Argv: []string{"just", "check"}}, f)
	return p, strings.Join(p.Lines, "\n")
}

func TestPlanBudgetFreshOverPassesTheDesktopOver(t *testing.T) {
	f := free()
	f.stat = map[string]telemetry.MachineStat{"desktop": reading(11, 2, 5*time.Second)}
	p, all := planWith(t, budgeted(t), f)
	if r := line(p, "route"); !strings.HasPrefix(r, "aws pool=boxcheck") {
		t.Fatalf("route = %q\n%s", r, all)
	}
	if b := line(p, "budget"); !strings.HasPrefix(b, "desktop: over_mem: 11.0 GiB free, 4 GiB a build, 8 GiB floor; load 2.0, ceiling 24; read 5 s ago") {
		t.Fatalf("budget = %q\n%s", b, all)
	}
	if !strings.Contains(all, "why: desktop has 11.0 GiB free, and a build there (4 GiB) would leave less than its 8 GiB floor; passed over") {
		t.Fatalf("no reason:\n%s", all)
	}
	if line(p, "watch") != "" {
		t.Fatalf("a desktop passed over starts no watcher:\n%s", all)
	}
}

func TestPlanBudgetFreshUnderTakesTheDesktop(t *testing.T) {
	f := free()
	f.stat = map[string]telemetry.MachineStat{"desktop": reading(30, 2, 5*time.Second)}
	p, all := planWith(t, budgeted(t), f)
	if r := line(p, "route"); !strings.HasPrefix(r, "desktop pool=deskcheck") {
		t.Fatalf("route = %q\n%s", r, all)
	}
	if b := line(p, "budget"); !strings.HasPrefix(b, "desktop: under: 30.0 GiB free") {
		t.Fatalf("budget = %q", b)
	}
}

func TestPlanBudgetLoadOverPassesTheDesktopOver(t *testing.T) {
	f := free()
	f.stat = map[string]telemetry.MachineStat{"desktop": reading(30, 30, 5*time.Second)}
	p, all := planWith(t, budgeted(t), f)
	if r := line(p, "route"); !strings.HasPrefix(r, "aws pool=boxcheck") {
		t.Fatalf("route = %q\n%s", r, all)
	}
	if !strings.Contains(all, "why: desktop's load is 30.0, over its ceiling of 24; passed over") {
		t.Fatalf("no reason:\n%s", all)
	}
}

func TestPlanBudgetStaleIsSkipped(t *testing.T) {
	f := free()
	f.stat = map[string]telemetry.MachineStat{"desktop": reading(1, 80, 120*time.Second)}
	p, all := planWith(t, budgeted(t), f)
	if r := line(p, "route"); !strings.HasPrefix(r, "desktop pool=deskcheck") {
		t.Fatalf("route = %q\n%s", r, all)
	}
	if b := line(p, "budget"); b != "desktop: stale: read 120 s ago, and 60 s or more is too old; not checked" {
		t.Fatalf("budget = %q", b)
	}
}

func TestPlanBudgetMissingIsSkipped(t *testing.T) {
	f := free() // no reading for anyone
	p, all := planWith(t, budgeted(t), f)
	if r := line(p, "route"); !strings.HasPrefix(r, "desktop pool=deskcheck") {
		t.Fatalf("route = %q\n%s", r, all)
	}
	if b := line(p, "budget"); !strings.HasPrefix(b, "desktop: missing: no reading in ") || !strings.HasSuffix(b, "; not checked") {
		t.Fatalf("budget = %q", b)
	}
}

func TestPlanBudgetOffReadsNothing(t *testing.T) {
	f := free()
	f.stat = map[string]telemetry.MachineStat{"desktop": reading(1, 80, time.Second)}
	p, all := planWith(t, cfg(t), f)
	if r := line(p, "route"); !strings.HasPrefix(r, "desktop pool=deskcheck") || line(p, "budget") != "" {
		t.Fatalf("a builder with no budget is not read:\n%s", all)
	}
	for _, c := range f.calls {
		if c == "stat" {
			t.Fatal("a builder with no budget had its stat read")
		}
	}
}

// A login passes the desktop over before its budget is read, as in run.
func TestPlanBudgetIsReadAfterTheGate(t *testing.T) {
	f := free()
	f.ask = "busy session 3"
	f.stat = map[string]telemetry.MachineStat{"desktop": reading(1, 80, time.Second)}
	_, all := planWith(t, budgeted(t), f)
	if strings.Contains(all, "budget: ") {
		t.Fatalf("a desktop someone is logged in at had its budget read:\n%s", all)
	}
}

// The waiting builder over its budget waits, as a busy one does.
func TestPlanBudgetTheWaiterWaitsWhileOver(t *testing.T) {
	c := budgeted(t)
	for i := range c.Builders {
		if c.Builders[i].Name == "aws" {
			c.Builders[i].MemFloorGiB, c.Builders[i].MemPerBuildGiB = 4, 4
		}
	}
	f := free()
	f.ask = "busy session 3"
	f.stat = map[string]telemetry.MachineStat{"aws": reading(6, 1, 5*time.Second)}
	p, all := planWith(t, c, f)
	if r := line(p, "route"); r != "aws pool=boxcheck lock=wait" {
		t.Fatalf("route = %q\n%s", r, all)
	}
	if !strings.Contains(all, "why: aws has 6.0 GiB free, and a build there (4 GiB) would leave less than its 4 GiB floor; the wrapper would wait, reading it again every 10 s") {
		t.Fatalf("no reason:\n%s", all)
	}
	if p.Exit != 0 {
		t.Fatalf("exit %d", p.Exit)
	}
}
