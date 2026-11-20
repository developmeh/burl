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
	// Path is the file it was read from, named in every message about it.
	Path string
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

// Future reports whether the reservation starts after now: a clock or a
// hand edit gone wrong, which would otherwise never expire.
func (r Reservation) Future(now time.Time) bool {
	return r.Problem == "" && r.Start.After(now.Add(time.Minute))
}

// Quote is a builder name as a shell reads it back: single-quoted, so a
// name with a space or nothing in it still names one argument.
func Quote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

// Describe is the reservation in one clause, for a refusal or the board:
// `the desktop is reserved by burl-mutation since 02:00 (5h10m ago, for at
// most 8h): #532 (/…/reserved-desktop)`. label is the builder's label ("the
// desktop"). The file's path is always named, so a refusal that persists
// because the file cannot be removed says what to look at.
func (r Reservation) Describe(label string, now time.Time) string {
	if r.Problem != "" {
		return fmt.Sprintf("%s has a reservation file that cannot be read (%s; %s)", label, r.Problem, r.Path)
	}
	return fmt.Sprintf("%s is reserved by %s since %s (%s ago, for at most %s): %s (%s)",
		label, r.Owner, r.Start.Local().Format("2006-01-02 15:04"),
		now.Sub(r.Start).Truncate(time.Minute), r.MaxAge, r.Reason, r.Path)
}

// Load reads every reservation in slotDir, sorted by builder. A missing
// directory is no reservations. It lists the directory rather than
// globbing it, so a slot directory whose path holds a glob character
// (`[`) still finds every file (burl-support2, BOXONLY pass).
func Load(slotDir string) ([]Reservation, error) {
	entries, err := os.ReadDir(slotDir)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var names []string
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), Prefix) {
			names = append(names, e.Name())
		}
	}
	sort.Strings(names)
	var out []Reservation
	for _, n := range names {
		out = append(out, read(filepath.Join(slotDir, n)))
	}
	return out, nil
}

func read(path string) Reservation {
	r := Reservation{Builder: strings.TrimPrefix(filepath.Base(path), Prefix), Path: path}
	if r.Builder == "" { // rule:reserveemptyname
		r.Problem = "it names no builder; remove it: rm " + Quote(path)
		return r
	}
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
	if err := sc.Err(); err != nil {
		r.Problem = "unreadable: " + err.Error()
		return r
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
		return fmt.Errorf("%s is not reserved", Quote(builder))
	}
	return err
}

func oneLine(s string) string { return strings.ReplaceAll(s, "\n", " ") }

// ErrNotOurs is ReleaseIf's answer when the builder's reservation is no
// longer the one it was asked to end.
var ErrNotOurs = errors.New("the reservation there is not this one; left in place")

// ReleaseIf ends r's reservation only while the file still holds r: the
// same owner, reason and start (plan 281, RESERVESTARVE). `reserve` gives
// up on its own reservation at a deadline that can be an hour off, and in
// that hour the one it took may have been released and the builder taken
// again by somebody else; Release, which goes by the builder's name,
// would delete theirs.
func ReleaseIf(slotDir string, r Reservation) error {
	path := Path(slotDir, r.Builder)
	if _, err := os.Stat(path); errors.Is(err, os.ErrNotExist) {
		return fmt.Errorf("%s is not reserved", Quote(r.Builder))
	}
	held := read(path)
	ours := held.Problem == "" && held.Owner == oneLine(r.Owner) && held.Reason == oneLine(r.Reason) &&
		held.Start.Equal(r.Start.UTC().Truncate(time.Second))
	if !ours { // rule:releaseifours
		return ErrNotOurs
	}
	return Release(slotDir, r.Builder)
}
