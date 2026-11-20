package reserve

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

var t0 = time.Date(2026, 11, 19, 2, 0, 0, 0, time.UTC)

func mutation() Reservation {
	return Reservation{Builder: "desktop", Owner: "burl-mutation", Reason: "#532", Start: t0, MaxAge: 8 * time.Hour}
}

func TestTakeLoadRelease(t *testing.T) {
	dir := t.TempDir()
	if err := Take(dir, mutation()); err != nil {
		t.Fatal(err)
	}
	got, err := Load(dir)
	if err != nil || len(got) != 1 {
		t.Fatalf("Load = %v, %v", got, err)
	}
	r := got[0]
	if r.Builder != "desktop" || r.Owner != "burl-mutation" || r.Reason != "#532" || !r.Start.Equal(t0) || r.MaxAge != 8*time.Hour || r.Problem != "" {
		t.Fatalf("round trip lost a field: %+v", r)
	}
	if err := Release(dir, "desktop"); err != nil {
		t.Fatal(err)
	}
	if got, _ := Load(dir); len(got) != 0 {
		t.Fatalf("released, still loaded: %v", got)
	}
}

func TestTakeRefusesAHeldBuilder(t *testing.T) {
	dir := t.TempDir()
	_ = Take(dir, mutation())
	other := mutation()
	other.Owner = "burl-perf"
	if err := Take(dir, other); !errors.Is(err, ErrHeld) {
		t.Fatalf("second Take = %v, want ErrHeld", err)
	}
	if got, _ := Load(dir); got[0].Owner != "burl-mutation" {
		t.Fatalf("second Take overwrote the first: %+v", got[0])
	}
}

func TestTakeNeedsOwnerReasonAndAge(t *testing.T) {
	for _, r := range []Reservation{
		{Builder: "desktop", Reason: "x", Start: t0, MaxAge: time.Hour},
		{Builder: "desktop", Owner: "x", Start: t0, MaxAge: time.Hour},
		{Builder: "desktop", Owner: "x", Reason: "x", Start: t0},
	} {
		if Take(t.TempDir(), r) == nil {
			t.Errorf("Take(%+v) succeeded", r)
		}
	}
}

func TestReleaseOfNothingIsAnError(t *testing.T) {
	if err := Release(t.TempDir(), "desktop"); err == nil || !strings.Contains(err.Error(), "not reserved") {
		t.Fatalf("Release = %v", err)
	}
}

func TestExpired(t *testing.T) {
	r := mutation()
	if r.Expired(t0.Add(8 * time.Hour)) {
		t.Error("expired at exactly its max age")
	}
	if !r.Expired(t0.Add(8*time.Hour + time.Second)) {
		t.Error("not expired past its max age")
	}
}

func TestAnUnreadableFileIsStillAReservation(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(Path(dir, "desktop"), []byte("owner: someone\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	got, _ := Load(dir)
	if len(got) != 1 || got[0].Problem == "" {
		t.Fatalf("a malformed file loaded as %+v", got)
	}
	if got[0].Expired(t0.Add(1000 * time.Hour)) {
		t.Error("a problem file reads as expired; it should read as a problem")
	}
}

func TestDescribeNamesOwnerReasonAndAge(t *testing.T) {
	s := mutation().Describe("the desktop", t0.Add(5*time.Hour+10*time.Minute))
	for _, want := range []string{"the desktop", "burl-mutation", "#532", "5h10m", "8h"} {
		if !strings.Contains(s, want) {
			t.Errorf("Describe = %q, missing %q", s, want)
		}
	}
}

// burl-support2's BOXONLY pass.

func TestAFileNamingNoBuilderIsAProblemWithAnRmHint(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(Path(dir, ""), []byte(""), 0o644); err != nil {
		t.Fatal(err)
	}
	got, _ := Load(dir)
	if len(got) != 1 || !strings.Contains(got[0].Problem, "rm '"+Path(dir, "")+"'") {
		t.Fatalf("Load = %+v", got)
	}
}

func TestLoadRecordsThePathAndDescribeNamesIt(t *testing.T) {
	dir := t.TempDir()
	_ = Take(dir, mutation())
	got, _ := Load(dir)
	if got[0].Path != Path(dir, "desktop") || !strings.Contains(got[0].Describe("the desktop", t0), Path(dir, "desktop")) {
		t.Fatalf("path %q, describe %q", got[0].Path, got[0].Describe("the desktop", t0))
	}
}

func TestLoadFindsFilesUnderAPathWithAGlobCharacter(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "slots[1]")
	if err := Take(dir, mutation()); err != nil {
		t.Fatal(err)
	}
	if got, err := Load(dir); err != nil || len(got) != 1 {
		t.Fatalf("Load under %q = %v, %v", dir, got, err)
	}
}

func TestAFutureStartIsFutureNotExpired(t *testing.T) {
	r := mutation()
	if !r.Future(t0.Add(-2*time.Minute)) || r.Future(t0) || r.Expired(t0.Add(-2*time.Minute)) {
		t.Fatal("Future/Expired disagree about a start two minutes ahead")
	}
}

func TestQuoteSurvivesASpaceAndAQuote(t *testing.T) {
	if got := Quote("desk top's"); got != `'desk top'\''s'` {
		t.Fatalf("Quote = %s", got)
	}
}

// RESERVESTARVE: a give-up at the deadline ends only its own reservation.
func TestReleaseIfEndsOnlyItsOwnReservation(t *testing.T) {
	dir := t.TempDir()
	mine := Reservation{Builder: "desktop", Owner: "burl-a", Reason: "perf sample", Start: time.Date(2026, 11, 20, 3, 0, 0, 123, time.UTC), MaxAge: time.Hour}
	if err := Take(dir, mine); err != nil {
		t.Fatal(err)
	}
	// Released by hand during the wait, and taken again by somebody else.
	if err := Release(dir, "desktop"); err != nil {
		t.Fatal(err)
	}
	theirs := Reservation{Builder: "desktop", Owner: "burl-b", Reason: "mutation run", Start: mine.Start.Add(time.Minute), MaxAge: time.Hour}
	if err := Take(dir, theirs); err != nil {
		t.Fatal(err)
	}
	if err := ReleaseIf(dir, mine); !errors.Is(err, ErrNotOurs) {
		t.Fatalf("ReleaseIf(mine) over theirs = %v, want ErrNotOurs", err)
	}
	if rs, _ := Load(dir); len(rs) != 1 || rs[0].Owner != "burl-b" {
		t.Fatalf("theirs did not survive: %+v", rs)
	}
	// ...and its own still goes, whatever the nanoseconds the file dropped.
	if err := ReleaseIf(dir, theirs); err != nil {
		t.Fatalf("ReleaseIf(theirs) = %v, want nil", err)
	}
	if rs, _ := Load(dir); len(rs) != 0 {
		t.Fatalf("still reserved: %+v", rs)
	}
	if err := ReleaseIf(dir, theirs); err == nil || errors.Is(err, ErrNotOurs) {
		t.Fatalf("ReleaseIf of nothing = %v, want \"not reserved\"", err)
	}
}
