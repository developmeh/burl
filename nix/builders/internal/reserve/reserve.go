// Package reserve is a builder held for one run's exclusive use (plan 281,
// BOXONLY): a mutation or perf run that needs the desktop quiet. While a
// builder is reserved, nix's spill-over must not reach it, and a client
// cannot stop that: the laptop's daemon hands derivations to every machine
// in /etc/nix/machines whatever the route says, and a client --builders is
// ignored for an untrusted user. Twice on 2026-11-19 builds routed to the
// AWS box ran on the desktop during the #532 mutation run that way.
//
// So a reservation changes how every other run builds. A box run pins its
// store to the builder it routed to (`store = ssh-ng://...`), so every
// derivation is built in that builder's own store and none is scheduled
// by the laptop's daemon. A local run, which nix may spill the same way,
// refuses and names the reservation.
//
// A reservation is a file, <slot_dir>/reserved-<builder>, holding who took
// it, why, when, and how long it may last. It is released explicitly. Past
// its max age it is never silently ignored: every run refuses, naming it,
// until someone releases or renews it, because a session that died holding
// one has left a question only a person can answer (was the run done?).
package reserve

import (
	"bufio"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// Prefix names a reservation's file in the slot directory.
const Prefix = "reserved-"

// Reservation is one reserved builder.
type Reservation struct {
	Builder string
	Owner   string
	Reason  string
	Start   time.Time
	MaxAge  time.Duration
	// Problem is set when the file could not be read as a reservation. It
	// is still a reservation: a run refuses on it rather than guessing.
	Problem string
}

// Path is a builder's reservation file.
func Path(slotDir, builder string) string {
	return filepath.Join(slotDir, Prefix+builder)
}

// Expired reports whether the reservation is past its max age at now.
func (r Reservation) Expired(now time.Time) bool {
	return r.Problem == "" && now.Sub(r.Start) > r.MaxAge
}

// Describe is the reservation in one clause, for a refusal or the board:
// `the desktop is reserved by burl-mutation since 02:00 (5h10m ago, for at
// most 8h): #532`. label is the builder's label ("the desktop").
func (r Reservation) Describe(label string, now time.Time) string {
	if r.Problem != "" {
		return fmt.Sprintf("%s has a reservation file that cannot be read (%s)", label, r.Problem)
	}
	return fmt.Sprintf("%s is reserved by %s since %s (%s ago, for at most %s): %s",
		label, r.Owner, r.Start.Local().Format("2006-01-02 15:04"),
		now.Sub(r.Start).Truncate(time.Minute), r.MaxAge, r.Reason)
}

// Load reads every reservation in slotDir, sorted by builder. A missing
// directory is no reservations.
func Load(slotDir string) ([]Reservation, error) {
	matches, err := filepath.Glob(filepath.Join(slotDir, Prefix+"*"))
	if err != nil {
		return nil, err
	}
	sort.Strings(matches)
	var out []Reservation
	for _, m := range matches {
		out = append(out, read(m))
	}
	return out, nil
}

func read(path string) Reservation {
	r := Reservation{Builder: strings.TrimPrefix(filepath.Base(path), Prefix)}
	f, err := os.Open(path)
	if err != nil {
		r.Problem = err.Error()
		return r
	}
	defer f.Close()
	fields := map[string]string{}
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		k, v, ok := strings.Cut(sc.Text(), ": ")
		if ok {
			fields[k] = v
		}
	}
	r.Owner, r.Reason = fields["owner"], fields["reason"]
	start, err := time.Parse(time.RFC3339, fields["start"])
	if err != nil {
		r.Problem = "no start time"
		return r
	}
	r.Start = start
	age, err := time.ParseDuration(fields["max_age"])
	if err != nil || age <= 0 {
		r.Problem = "no max age"
		return r
	}
	r.MaxAge = age
	if r.Owner == "" || r.Reason == "" {
		r.Problem = "no owner or no reason"
	}
	return r
}

// ErrHeld is Take's answer when the builder is already reserved.
var ErrHeld = errors.New("already reserved")

// Take reserves a builder. It refuses one already reserved, even by the
// same owner: renewing is Release then Take, so nobody extends a
// reservation without reading whose it is.
func Take(slotDir string, r Reservation) error {
	if r.Owner == "" || r.Reason == "" || r.MaxAge <= 0 {
		return errors.New("a reservation needs an owner, a reason and a max age")
	}
	if err := os.MkdirAll(slotDir, 0o755); err != nil {
		return err
	}
	f, err := os.OpenFile(Path(slotDir, r.Builder), os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644)
	if errors.Is(err, os.ErrExist) {
		return ErrHeld
	}
	if err != nil {
		return err
	}
	_, err = fmt.Fprintf(f, "owner: %s\nreason: %s\nstart: %s\nmax_age: %s\n",
		oneLine(r.Owner), oneLine(r.Reason), r.Start.UTC().Format(time.RFC3339), r.MaxAge)
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	return err
}

// Release ends a builder's reservation. Releasing one that is not held is
// an error, so a typo in the builder's name is not a silent success.
func Release(slotDir, builder string) error {
	err := os.Remove(Path(slotDir, builder))
	if errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("%s is not reserved", builder)
	}
	return err
}

func oneLine(s string) string { return strings.ReplaceAll(s, "\n", " ") }
