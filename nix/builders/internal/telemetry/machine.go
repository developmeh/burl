package telemetry

import (
	"bufio"
	"encoding/json"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// MachineStat is one machine's memory and load as last read. OK false is
// no reading, which puts nothing on a span (ADR-0068 §2).
type MachineStat struct {
	OK                     bool
	MemAvailable, MemTotal int64 // bytes
	Load1                  float64
	Age                    time.Duration // how old the reading was when read
}

// Put writes the reading onto a span, or nothing when there is none.
func (m MachineStat) Put(s *Span) {
	if !m.OK || s == nil { // rule:telabsent
		return
	}
	s.Set("burl.machine.mem_available_bytes", m.MemAvailable)
	s.Set("burl.machine.mem_total_bytes", m.MemTotal)
	s.Set("burl.machine.load1", m.Load1)
	s.Set("burl.machine.stat_age_s", int64(m.Age/time.Second))
}

// ReadLocal reads this machine from proc (/proc): meminfo and loadavg.
func ReadLocal(proc string) MachineStat {
	var m MachineStat
	f, err := os.Open(filepath.Join(proc, "meminfo"))
	if err != nil {
		return m
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		fs := strings.Fields(sc.Text())
		if len(fs) < 2 {
			continue
		}
		n, err := strconv.ParseInt(fs[1], 10, 64)
		if err != nil {
			continue
		}
		switch fs[0] {
		case "MemAvailable:":
			m.MemAvailable = n * 1024
		case "MemTotal:":
			m.MemTotal = n * 1024
		}
	}
	raw, err := os.ReadFile(filepath.Join(proc, "loadavg"))
	if err != nil {
		return m
	}
	fs := strings.Fields(string(raw))
	if len(fs) == 0 {
		return m
	}
	if m.Load1, err = strconv.ParseFloat(fs[0], 64); err != nil {
		return m
	}
	m.OK = m.MemAvailable > 0
	return m
}

// ReadStatFile reads a buildbox.stat event as the fleet pane's kwike
// reader keeps it on disk (stat.json): the remote machine's last
// reading, up to 30 s old, with no round trip to the machine.
func ReadStatFile(path string, now time.Time) MachineStat {
	var m MachineStat
	if path == "" {
		return m
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return m
	}
	var ev struct {
		Payload struct {
			Load1    *float64 `json:"load1"`
			MemAvail *int64   `json:"mem_available_kb"`
			MemTotal int64    `json:"mem_total_kb"`
		} `json:"payload"`
		Timestamp time.Time `json:"timestamp"`
	}
	if json.Unmarshal(raw, &ev) != nil || ev.Payload.Load1 == nil || ev.Payload.MemAvail == nil || ev.Timestamp.IsZero() {
		return m
	}
	return MachineStat{
		OK: true, MemAvailable: *ev.Payload.MemAvail * 1024, MemTotal: ev.Payload.MemTotal * 1024,
		Load1: *ev.Payload.Load1, Age: now.Sub(ev.Timestamp),
	}
}

// devIno is a file's device, as /proc/locks prints it (major, minor), and
// its inode.
func devIno(path string) (major, minor, ino uint64) {
	var st syscall.Stat_t
	if syscall.Stat(path, &st) != nil {
		return 0, 0, 0
	}
	d := uint64(st.Dev)
	major = (d>>8)&0xfff | (d>>32)&^0xfff
	minor = d&0xff | (d>>12)&^0xff
	return major, minor, st.Ino
}

// HeldCount is how many of the lock files someone holds a flock on, read
// off procLocks (/proc/locks) by device and inode. It never takes a lock:
// a run probing at that instant would read the slot as busy and go
// elsewhere. -1 is unknown.
func HeldCount(procLocks string, paths []string) int {
	raw, err := os.ReadFile(procLocks)
	if err != nil {
		return -1
	}
	want := map[string]bool{}
	for _, p := range paths {
		maj, min, ino := devIno(p)
		if ino == 0 {
			continue
		}
		want[strconv.FormatUint(maj, 16)+":"+strconv.FormatUint(min, 16)+":"+strconv.FormatUint(ino, 10)] = true
	}
	held := map[string]bool{}
	for _, line := range strings.Split(string(raw), "\n") {
		fs := strings.Fields(line)
		// "1: FLOCK ADVISORY WRITE <pid> <maj:min:ino> 0 EOF"; a blocked
		// waiter's line has "->" after the number.
		if len(fs) < 6 || fs[1] != "FLOCK" {
			continue
		}
		parts := strings.Split(fs[5], ":")
		if len(parts) != 3 {
			continue
		}
		maj, e1 := strconv.ParseUint(parts[0], 16, 64)
		min, e2 := strconv.ParseUint(parts[1], 16, 64)
		if e1 != nil || e2 != nil {
			continue
		}
		key := strconv.FormatUint(maj, 16) + ":" + strconv.FormatUint(min, 16) + ":" + parts[2]
		if want[key] {
			held[key] = true
		}
	}
	return len(held)
}
