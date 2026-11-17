// Package boxd is the box side of plan 1352: the gate a builder's ssh key
// is forced through, its ask, and its stat. It is nix/deskbox/deskbox.sh's
// gate, ask and stat modes and nix/buildbox/stat.sh, ported rule for rule
// in slice S2. The bash scripts stay in charge on the desktop and the box
// until the cutover; until then the parity harness runs every case of
// their specs against both.
//
// Every message is the bash script's, word for word, because nix shows
// the gate's stderr to the person whose build was refused, and the parity
// harness compares them byte for byte.
package boxd

import (
	"fmt"
	"os/exec"
	"regexp"
	"strings"
	"time"
)

// Loginctl runs loginctl with arguments and returns its stdout. It is a
// command, not a D-Bus call, so the spec's fake loginctl drives this
// exactly as it drives deskbox.sh.
type Loginctl func(args ...string) (string, error)

// Command makes a Loginctl from a command line, split on whitespace as the
// bash script's unquoted $loginctl_cmd is.
func Command(cmdline string) Loginctl {
	argv := strings.Fields(cmdline)
	return func(args ...string) (string, error) {
		out, err := exec.Command(argv[0], append(argv[1:], args...)...).Output()
		return string(out), err
	}
}

var sessionID = regexp.MustCompile(`^[0-9a-zA-Z]+$`)

// ids is the first word of every non-blank line, as `awk 'NF { print $1 }'`.
func ids(list string) []string {
	var out []string
	for _, line := range strings.Split(list, "\n") {
		if f := strings.Fields(line); len(f) > 0 {
			out = append(out, f[0])
		}
	}
	return out
}

// field is the value of the first `<name>=` line, as `sed -n 's/^Class=//p'`
// prints it when there is one.
func field(fields, name string) string {
	var vals []string
	for _, line := range strings.Split(fields, "\n") {
		if v, ok := strings.CutPrefix(line, name+"="); ok {
			vals = append(vals, v)
		}
	}
	return strings.Join(vals, "\n")
}

// LoggedIn is deskbox.sh's logged_in: whether someone counts as logged in
// at this machine, and why. A session counts when it is Class=user,
// Remote=no and in a State other than closing: the graphical session, a
// local console, or a locked screen. An ssh session does not count (the
// builder's own connections are ssh sessions of the same user), and
// neither does the greeter.
//
// It fails closed. A list that fails, an id that cannot be read, or a
// session missing a field counts as logged in. The one exception is a
// show-session that fails for a session a second, successful list no
// longer shows: that session closed between the two reads, which builder
// connections and ssh probes do all the time.
func LoggedIn(lc Loginctl) (bool, string) {
	list, err := lc("list-sessions", "--no-legend")
	if err != nil {
		return true, "loginctl list-sessions failed; counting as logged in"
	}
	for _, id := range ids(list) {
		if !sessionID.MatchString(id) { // rule:sessionid
			return true, fmt.Sprintf("unreadable session id '%s'; counting as logged in", id)
		}
		fields, err := lc("show-session", id, "-p", "Class", "-p", "Remote", "-p", "State")
		if err != nil {
			if again, err := lc("list-sessions", "--no-legend"); err == nil && !contains(ids(again), id) { // rule:vanished
				continue
			}
			return true, fmt.Sprintf("loginctl show-session %s failed; counting as logged in", id)
		}
		class, remote, st := field(fields, "Class"), field(fields, "Remote"), field(fields, "State")
		if class == "" || remote == "" || st == "" { // rule:missingfield
			return true, fmt.Sprintf("session %s has no Class, Remote or State; counting as logged in", id)
		}
		if class == "user" && remote == "no" && st != "closing" { // rule:local
			return true, fmt.Sprintf("session %s is a local login (Class=user, Remote=no, State=%s)", id, st)
		}
	}
	return false, ""
}

func contains(xs []string, x string) bool {
	for _, y := range xs {
		if y == x {
			return true
		}
	}
	return false
}

// logindTime reads a Timestamp as logind spells it ("Mon 2026-11-16
// 20:14:27 EST"), in this machine's zone, as `date -d` reads it.
func logindTime(ts string) (int64, bool) {
	for _, layout := range []string{"Mon 2006-01-02 15:04:05 MST", "Mon 2006-01-02 15:04:05.000000 MST"} {
		if t, err := time.ParseInLocation(layout, ts, time.Local); err == nil {
			return t.Unix(), true
		}
	}
	return 0, false
}

// SecondsSinceLogin is deskbox.sh's seconds_since_login: seconds since the
// newest session LoggedIn counts, from logind's Timestamp. False when
// there is none, or one cannot be read: the gate then refuses at once.
func SecondsSinceLogin(lc Loginctl, now int64) (int64, bool) {
	list, _ := lc("list-sessions", "--no-legend")
	newest, found := int64(0), false
	for _, id := range ids(list) {
		fields, err := lc("show-session", id, "-p", "Class", "-p", "Remote", "-p", "State", "-p", "Timestamp")
		if err != nil {
			return 0, false
		}
		if field(fields, "Class") != "user" || field(fields, "Remote") != "no" || field(fields, "State") == "closing" {
			continue
		}
		ts := field(fields, "Timestamp")
		if ts == "" {
			return 0, false
		}
		t, ok := logindTime(ts)
		if !ok {
			return 0, false
		}
		if !found || t > newest { // rule:newest
			newest, found = t, true
		}
	}
	if !found {
		return 0, false
	}
	// A login stamped in the future (a clock step, or logind and this host
	// disagreeing) counts as just now, so the hold is never longer than
	// HOLD_SECONDS (FUTUREHOLD, plan 1352 S3; deskbox.sh clamps the same).
	since := now - newest
	if since < 0 { // rule:futurehold
		since = 0
	}
	return since, true
}
