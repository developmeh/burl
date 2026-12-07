package budget

import (
	"testing"
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/telemetry"
)

// desk is the desktop with fleet-post note 14's starting values: an 8 GiB
// floor, 4 GiB per build and a load ceiling of 24, so a slot is taken only
// with at least 12 GiB free.
func desk() config.Builder {
	return config.Builder{Name: "desktop", StatFile: "/s", MemFloorGiB: 8, MemPerBuildGiB: 4, LoadCeiling: 24}
}

func stat(freeGiB float64, load float64, age time.Duration) telemetry.MachineStat {
	return telemetry.MachineStat{OK: true, MemAvailable: int64(freeGiB * (1 << 30)), MemTotal: 47 << 30, Load1: load, Age: age}
}

func TestCheck(t *testing.T) {
	for _, c := range []struct {
		name string
		b    config.Builder
		m    telemetry.MachineStat
		want string
	}{
		// 11 GiB free: one more build leaves 7, under the floor.
		{"fresh, over the memory budget", desk(), stat(11, 2, 10*time.Second), "over_mem"},
		// 12 GiB free leaves exactly the floor: taken.
		{"fresh, at the edge of the memory budget", desk(), stat(12, 2, 10*time.Second), "under"},
		{"fresh, under the budget", desk(), stat(30, 2, 10*time.Second), "under"},
		{"fresh, over the load ceiling", desk(), stat(30, 24.5, 10*time.Second), "over_load"},
		{"fresh, load at the ceiling", desk(), stat(30, 24, 10*time.Second), "under"},
		// The same low memory, read 60 s ago or more, says nothing now.
		{"stale", desk(), stat(1, 80, 60*time.Second), "stale"},
		{"stale, from a clock ahead", desk(), stat(1, 80, -90*time.Second), "stale"},
		{"fresh, a clock a little ahead", desk(), stat(1, 2, -2*time.Second), "over_mem"},
		{"missing", desk(), telemetry.MachineStat{}, "missing"},
		{"no budget set", config.Builder{Name: "aws", StatFile: "/s"}, stat(1, 80, time.Second), "off"},
		{"a load ceiling alone", config.Builder{Name: "d", StatFile: "/s", LoadCeiling: 24}, stat(1, 2, time.Second), "under"},
		{"a floor alone", config.Builder{Name: "d", StatFile: "/s", MemFloorGiB: 8}, stat(7.5, 2, time.Second), "over_mem"},
	} {
		t.Run(c.name, func(t *testing.T) {
			v := Check(c.b, c.m)
			if v.Gate != c.want {
				t.Fatalf("gate %q, want %q", v.Gate, c.want)
			}
			if over := c.want == "over_mem" || c.want == "over_load"; v.Over() != over {
				t.Fatalf("Over() = %v for %q", v.Over(), v.Gate)
			}
		})
	}
}

// The span carries the gate, the numbers it compared and how old they
// were; a missing reading carries the limits but no reading, never zeros.
func TestPut(t *testing.T) {
	tr := telemetry.New(time.Now)
	s := tr.Start("x")
	Check(desk(), stat(11, 3.5, 12*time.Second)).Put(s)
	got := map[string]any{}
	for _, a := range s.Attrs {
		got[a.Key] = a.Val
	}
	for k, v := range map[string]any{
		"burl.route.budget":                     "over_mem",
		"burl.route.budget_mem_floor_bytes":     int64(8 << 30),
		"burl.route.budget_mem_per_build_bytes": int64(4 << 30),
		"burl.route.budget_load_ceiling":        24.0,
		"burl.route.budget_mem_available_bytes": int64(11 << 30),
		"burl.route.budget_load1":               3.5,
		"burl.route.budget_stat_age_s":          int64(12),
	} {
		if got[k] != v {
			t.Errorf("%s = %#v, want %#v", k, got[k], v)
		}
	}
	m := tr.Start("y")
	Check(desk(), telemetry.MachineStat{}).Put(m)
	for _, a := range m.Attrs {
		if a.Key == "burl.route.budget_mem_available_bytes" || a.Key == "burl.route.budget_stat_age_s" {
			t.Errorf("a missing reading put %s = %v", a.Key, a.Val)
		}
	}
	o := tr.Start("z")
	Check(config.Builder{Name: "aws"}, stat(1, 1, time.Second)).Put(o)
	if len(o.Attrs) != 1 {
		t.Errorf("a builder with no budget put %v, want only the gate", o.Attrs)
	}
}
