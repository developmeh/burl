// burl-boxd is the box side of plan 1352: the agent each builder runs,
// with the gate, the login predicate, the idle sleep, the stats and the
// inhibitors. It is a stub until slice S2. Today nix/deskbox/deskbox.sh
// and nix/buildbox/{idle,stat}.sh do that work, and stay in charge.
package main

import (
	"fmt"
	"os"
)

func main() {
	fmt.Fprintln(os.Stderr, "burl-boxd: not implemented yet (plan 1352, slice S2); nix/deskbox/deskbox.sh and nix/buildbox/ are in charge")
	os.Exit(69)
}
