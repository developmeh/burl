// Package budget is a builder's memory and load budget (plan 281,
// SLOTBUDGET; fleet-post note 14, piece 7). Before a run takes one of a
// builder's slots, burl-route reads the builder's last stat (stat_file)
// and passes the builder over when one more build would leave too little
// memory free, or when its load is already over a ceiling. The builder is
// then skipped as a busy slot is: the run goes to the next builder, or the
// waiting builder waits.
//
// The budget can only hold a run back. `slots` stays the hard ceiling, and
// a reading that is missing or 60 s old or more skips the check: the run
// never waits on data it does not have.
package budget

import (
	"time"

	"burl/builders/internal/config"
	"burl/builders/internal/telemetry"
)

// Fresh is how old a reading may be and still be used. The fleet pane's
// reader rewrites stat_file about every 30 s, so a reading this old means
// the reader or the machine has stopped answering.
const Fresh = 60 * time.Second

const gib = 1 << 30

// Verdict is one check: Gate is "off" (the builder sets no budget),
// "missing" (no reading), "stale" (a reading Fresh old or more), "under",
// "over_mem" or "over_load".
type Verdict struct {
	Gate string
	b    config.Builder
	m    telemetry.MachineStat
}

// Over reports whether the builder is to be passed over.
func (v Verdict) Over() bool { return v.Gate == "over_mem" || v.Gate == "over_load" }

// Budgeted reports whether a builder sets any budget.
func Budgeted(b config.Builder) bool {
	return b.MemFloorGiB > 0 || b.MemPerBuildGiB > 0 || b.LoadCeiling > 0
}

// Check is the budget's verdict on a builder, given its reading.
func Check(b config.Builder, m telemetry.MachineStat) Verdict {
	v := Verdict{b: b, m: m}
	age := m.Age
	if age < 0 {
		age = -age // a machine whose clock runs ahead of this one's
	}
	switch {
	case !Budgeted(b):
		v.Gate = "off"
	case !m.OK:
		v.Gate = "missing"
	case age >= Fresh: // rule:budgetstale
		v.Gate = "stale"
	case (b.MemFloorGiB > 0 || b.MemPerBuildGiB > 0) && m.MemAvailable-bytes(b.MemPerBuildGiB) < bytes(b.MemFloorGiB): // rule:budgetmem
		v.Gate = "over_mem"
	case b.LoadCeiling > 0 && m.Load1 > b.LoadCeiling: // rule:budgetload
		v.Gate = "over_load"
	default:
		v.Gate = "under"
	}
	return v
}

func bytes(g float64) int64 { return int64(g * gib) }

// FreeGiB is the reading's free memory, in GiB.
func (v Verdict) FreeGiB() float64 { return float64(v.m.MemAvailable) / gib }

// Load1 is the reading's one-minute load.
func (v Verdict) Load1() float64 { return v.m.Load1 }

// Put writes the verdict onto a span: the gate, the limits it compared
// against and the reading it used, with the reading's age. A builder with
// no budget gets the gate alone, and a missing reading puts no numbers,
// never zeros (ADR-0068 §2).
func (v Verdict) Put(s *telemetry.Span) {
	if s == nil {
		return
	}
	s.Set("burl.route.budget", v.Gate)
	if v.Gate == "off" {
		return
	}
	s.Set("burl.route.budget_mem_floor_bytes", bytes(v.b.MemFloorGiB))
	s.Set("burl.route.budget_mem_per_build_bytes", bytes(v.b.MemPerBuildGiB))
	s.Set("burl.route.budget_load_ceiling", v.b.LoadCeiling)
	if !v.m.OK {
		return
	}
	s.Set("burl.route.budget_mem_available_bytes", v.m.MemAvailable)
	s.Set("burl.route.budget_load1", v.m.Load1)
	s.Set("burl.route.budget_stat_age_s", int64(v.m.Age/time.Second))
}
