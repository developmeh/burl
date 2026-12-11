package main

import (
	"errors"
	"fmt"
	"os"
	"strconv"
)

// nativeInt reads v as a base-10 int that fits in bitSize bits, and says
// whether it did. Callers pass strconv.IntSize, so a value too wide for
// the platform's int is reported as unusable instead of wrapping when it
// is narrowed from int64 (CodeQL go/incorrect-integer-conversion, alerts
// 1-3).
func nativeInt(v string, bitSize int) (int, bool) {
	n, err := strconv.ParseInt(v, 10, bitSize)
	if err != nil {
		return 0, false
	}
	return int(n), true
}

// envNativeInt is envInt for an int field: an unset, unparsable or
// out-of-range variable gives def.
func envNativeInt(name string, def int) int {
	if n, ok := nativeInt(os.Getenv(name), strconv.IntSize); ok {
		return n
	}
	return def
}

// portFrom reads v as a TCP port. An empty v gives def and an unparsable
// one gives def, as envNativeInt does, but a number outside 1-65535 is an
// error. idle-poweroff counts established SSH sessions on this port to
// decide whether the box is busy, and a port nothing listens on (0 or
// 70000) counts none, so the box could power off under a live session.
func portFrom(name, v string, def int) (int, error) {
	if v == "" {
		return def, nil
	}
	n, err := strconv.ParseInt(v, 10, 32)
	if err != nil {
		if errors.Is(err, strconv.ErrRange) {
			return 0, fmt.Errorf("burl-boxd: %s=%s is not a port (1-65535)", name, v)
		}
		return def, nil
	}
	if n < 1 || n > 65535 {
		return 0, fmt.Errorf("burl-boxd: %s=%s is not a port (1-65535)", name, v)
	}
	return int(n), nil
}

// envPort is portFrom on the environment.
func envPort(name string, def int) (int, error) {
	return portFrom(name, os.Getenv(name), def)
}
