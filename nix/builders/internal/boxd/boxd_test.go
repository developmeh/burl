package boxd

import (
	"bytes"
	"fmt"
	"os"
	"os/exec"
	"os/user"
	"strconv"
	"strings"
	"testing"
	"time"
	_ "time/tzdata" // the zones above, wherever the test runs
)

// The df -h renderings coreutils prints (boxd-parity.sh part E re-reads
// each one from coreutils itself), including the unit boundary.
func TestHumanCeilIsDfH(t *testing.T) {
	data, err := os.ReadFile("../../testdata/boxd/human.tsv")
	if err != nil {
		t.Fatal(err)
	}
	n := 0
	for _, line := range strings.Split(string(data), "\n") {
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		f := strings.Split(line, "\t")
		b, _ := strconv.ParseUint(f[0], 10, 64)
		if got := HumanCeil(b); got != f[1] {
			t.Errorf("HumanCeil(%d) = %q, df -h prints %q", b, got, f[1])
		}
		n++
	}
	if n < 20 {
		t.Fatalf("only %d sizes", n)
	}
}

func TestUsedPct(t *testing.T) {
	for _, c := range []struct {
		blocks, bfree, bavail uint64
		want                  string
	}{
		{100, 50, 40, "56"}, // 50 / 90, rounded up
		{100, 100, 100, "0"},
		{100, 0, 0, "100"},
		{90, 0, 0, "100"},
		{1000, 1, 0, "100"},
		{1000, 999, 998, "1"}, // 1 / 999, rounded up
	} {
		if got, _ := UsedPct(c.blocks, c.bfree, c.bavail); got != c.want {
			t.Errorf("UsedPct(%d, %d, %d) = %s, want %s", c.blocks, c.bfree, c.bavail, got, c.want)
		}
	}
	if _, ok := UsedPct(0, 0, 0); ok {
		t.Error("an empty filesystem has no Use%")
	}
}

func TestJobs(t *testing.T) {
	h := "0123456789abcdfghijklmnpqrsvwxyz"
	lines := []string{
		"nixbld1        /nix/store/" + h + "-bash-5.3p3/bin/bash -e /nix/store/" + h + "-source-stdenv.sh",
		"root           /run/current-system/sw/bin/sshd -D",
		"nixbld1        /nix/store/" + h + "-crystal-1.17.1/bin/crystal build /nix/store/" + h + "-burl-ui-src/x.cr",
		"nixbld7        bash /nix/store/" + h + "-default-builder.sh",
		"notnixbld      /nix/store/" + h + "-other-1.0/bin/other",
		"nixbld3        /nix/store/" + h + "-burl-spec-0.1/bin/spec",
		"nixbld9        /nix/store/" + h + "-evil\"name/bin/x",
	}
	got := strings.Join(Jobs(lines), ",")
	if want := "crystal-1.17.1,building,burl-spec-0.1,building"; got != want {
		t.Fatalf("Jobs = %s, want %s", got, want)
	}
}

func TestRoute(t *testing.T) {
	for cmd, want := range map[string]string{
		"ask": "ask", "hold": "hold", "hold; id": "", "nix-daemon --stdio": "gate", "/nix/var/nix/profiles/default/bin/nix-daemon --stdio": "gate",
		"": "", "bash -c id": "", "nix-daemon --stdio; id": "", "ask now": "",
		// SSHNG-LIMITS: limits is admitted bare and only bare.
		"limits": "limits", "limits x": "", "limits;id": "", "limits\n": "", " limits": "", "LIMITS": "", "limit": "",
	} {
		if got, _ := Route(cmd); got != want {
			t.Errorf("Route(%q) = %q, want %q", cmd, got, want)
		}
	}
	if _, why := Route(""); !strings.Contains(why, "(an interactive login)") {
		t.Errorf("why = %q", why)
	}
}

// fakeLC is a loginctl over "id class remote state [login-unix-time]" lines.
func fakeLC(sessions ...string) Loginctl {
	return func(args ...string) (string, error) {
		switch args[0] {
		case "list-sessions":
			var b strings.Builder
			for _, s := range sessions {
				fmt.Fprintf(&b, "  %s 1000 user seat0 tty2 active no -\n", strings.Fields(s)[0])
			}
			return b.String(), nil
		case "show-session":
			for _, s := range sessions {
				f := strings.Fields(s)
				if f[0] == args[1] {
					out := fmt.Sprintf("Class=%s\nRemote=%s\nState=%s\n", f[1], f[2], f[3])
					if len(f) > 4 {
						n, _ := strconv.ParseInt(f[4], 10, 64)
						out += "Timestamp=" + unixToLogind(n) + "\n"
					}
					return out, nil
				}
			}
		}
		return "", fmt.Errorf("no")
	}
}

func TestLoggedIn(t *testing.T) {
	for _, c := range []struct {
		sessions []string
		busy     bool
	}{
		{[]string{"25 greeter no active", "28 user yes active"}, false},
		{nil, false},
		{[]string{"3 user no active"}, true},
		{[]string{"3 user no online"}, true}, // a locked screen
		{[]string{"3 user no closing"}, false},
		{[]string{"x-y user yes active"}, true}, // unreadable id: fails closed
	} {
		if busy, why := LoggedIn(fakeLC(c.sessions...)); busy != c.busy {
			t.Errorf("%v: busy=%v (%s), want %v", c.sessions, busy, why, c.busy)
		}
	}
	failing := func(args ...string) (string, error) { return "", fmt.Errorf("down") }
	if busy, _ := LoggedIn(failing); !busy {
		t.Error("a failing loginctl must count as logged in")
	}
}

func TestGateHoldsThenRefuses(t *testing.T) {
	now := int64(1794880000)
	var slept []string
	var errb bytes.Buffer
	g := &Gate{Loginctl: fakeLC(fmt.Sprintf("3 user no active %d", now-5)), Hold: 60, Now: now, Stderr: &errb, Stdout: &bytes.Buffer{},
		Exec: func([]string) error { t.Fatal("ran the daemon under a login"); return nil }}
	g.Sleep = "" // replaced below: record instead of sleeping
	g.sleepFn = func(s int64) { slept = append(slept, fmt.Sprint(s)) }
	if rc := g.RunGate(); rc != 1 || strings.Join(slept, ",") != "55" || !strings.Contains(errb.String(), "refusing a build") {
		t.Fatalf("rc=%d slept=%v err=%s", rc, slept, errb.String())
	}
}

func TestGateExecsUnderTwoInhibitors(t *testing.T) {
	var argv []string
	g := &Gate{Loginctl: fakeLC("25 greeter no active"), Inhibit: "/i", NixDaemon: "/d", Hold: 60, Stderr: &bytes.Buffer{}, Stdout: &bytes.Buffer{},
		Exec: func(a []string) error { argv = a; return nil }}
	if rc := g.RunGate(); rc != 0 {
		t.Fatalf("rc=%d", rc)
	}
	got := strings.Join(argv, " ")
	want := "/i --what=sleep --mode=block --who=burl --why=" + inhibitWhy + " /i --what=idle --mode=block --who=burl --why=" + inhibitWhy + " /d --stdio"
	if got != want {
		t.Fatalf("exec %s\nwant %s", got, want)
	}
}

func unixToLogind(n int64) string {
	return time.Unix(n, 0).In(time.Local).Format("Mon 2006-01-02 15:04:05 MST")
}

// DiskFields against df's formulas on fixed statfs numbers, so exactness
// does not depend on a quiet disk (boxd-parity.sh part C brackets the live
// one). Each expectation is worked by hand from df: KiB is
// ceil(bavail*frsize/1024), Use% is ceil(used*100/(used+bavail)) with used
// = blocks-bfree, and -h is human.tsv's rendering of bavail*frsize bytes.
func TestDiskFieldsFixed(t *testing.T) {
	for _, c := range []struct {
		frsize, blocks, bfree, bavail uint64
		kb                            uint64
		h, pct                        string
	}{
		{4096, 1000, 400, 300, 1200, "1.2M", "67"},                  // 600*100/900 = 66.7
		{512, 10, 4, 3, 2, "1.5K", "67"},                            // 1536 bytes: 1.5 KiB rounds UP to 2
		{1024, 100, 100, 100, 100, "100K", "0"},                     // empty
		{4096, 0, 0, 0, 0, "0", "-"},                                // df prints "-"
		{4096, 268173312, 2097152, 1048575, 4194300, "4.0G", "100"}, // 4 KiB under 4 GiB: 3.99999G rounds up to 4.0G
	} {
		kb, h, pct := DiskFields(c.frsize, c.blocks, c.bfree, c.bavail)
		if kb != c.kb || h != c.h || pct != c.pct {
			t.Errorf("DiskFields(%d, %d, %d, %d) = %d %s %s, df: %d %s %s", c.frsize, c.blocks, c.bfree, c.bavail, kb, h, pct, c.kb, c.h, c.pct)
		}
	}
}

// logind prints Timestamp in the zone loginctl runs in, which is
// burl-boxd's own, and date -d reads it there. Measured against date -d on
// 2026-11-17 for each zone below, including a numeric abbreviation
// (Asia/Dubai prints "+04") and an ambiguous one (IST).
func TestLogindTimeZones(t *testing.T) {
	defer func(l *time.Location) { time.Local = l }(time.Local)
	for zone, ts := range map[string]string{
		"America/New_York": "Mon 2026-11-16 20:46:40 EST",
		"Asia/Dubai":       "Tue 2026-11-17 05:46:40 +04",
		"Asia/Kolkata":     "Tue 2026-11-17 07:16:40 IST",
		"UTC":              "Tue 2026-11-17 01:46:40 UTC",
	} {
		loc, err := time.LoadLocation(zone)
		if err != nil {
			t.Fatal(err)
		}
		time.Local = loc
		if got, ok := logindTime(ts); !ok || got != 1794880000 {
			t.Errorf("%s: logindTime(%q) = %d %v, date -d reads 1794880000", zone, ts, got, ok)
		}
	}
}

// The /proc reader, on a fake /proc, against what `ps -eo user:14,args`
// prints for the same processes: a normal one, a kernel thread, a zombie
// ("[comm] <defunct>", which stat.sh counts as a build), and a process
// whose /proc dir is root's but whose effective uid is not (the user ps
// shows comes from status's Uid: line).
func TestProcessesReadsLikePs(t *testing.T) {
	proc := t.TempDir()
	mk := func(pid, uidLine, cmdline, stat string) {
		d := proc + "/" + pid
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
		os.WriteFile(d+"/status", []byte("Name:\tx\nUid:\t"+uidLine+"\nGid:\t0\t0\t0\t0\n"), 0o644)
		os.WriteFile(d+"/cmdline", []byte(cmdline), 0o644)
		os.WriteFile(d+"/stat", []byte(stat), 0o644)
	}
	mk("2", "0\t0\t0\t0", "", "2 (kthreadd) S 0 0")
	mk("10", "0\t0\t0\t0", "/bin/sshd\x00-D\x00", "10 (sshd) S 1 1")
	mk("31", "0\t0\t0\t0", "", "31 (we (ird) name) Z 1 1")
	mk("40", "0\t1\t0\t0", "/bin/x\x00", "40 (x) S 1 1") // real uid 0, effective uid 1
	got, err := processes(StatInputs{Proc: proc})
	if err != nil {
		t.Fatal(err)
	}
	name := func(uid string) string {
		if u, err := user.LookupId(uid); err == nil {
			return u.Username
		}
		return uid
	}
	want := []string{
		name("0") + " [kthreadd]",
		name("0") + " /bin/sshd -D",
		name("0") + " [we (ird) name] <defunct>",
		name("1") + " /bin/x",
	}
	if strings.Join(got, "\n") != strings.Join(want, "\n") {
		t.Fatalf("processes =\n%s\nwant\n%s", strings.Join(got, "\n"), strings.Join(want, "\n"))
	}
}

func TestGateExecMissingIs127(t *testing.T) {
	g := &Gate{Loginctl: fakeLC("25 greeter no active"), Inhibit: "/i", NixDaemon: "/d", Hold: 60, Stderr: &bytes.Buffer{}, Stdout: &bytes.Buffer{},
		Exec: func([]string) error { return exec.ErrNotFound }}
	if rc := g.RunGate(); rc != 127 {
		t.Fatalf("rc=%d, want 127 as bash's exec of a missing command", rc)
	}
}
