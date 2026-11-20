// The rows the fixed fleet below must produce, read by hooks/mcp.ts's spec
// (tests/mcp.test.ts) and by claude-skill/selftest/fleet-mcp-parity.selftest.sh,
// which builds the same fleet for fleet-lib.sh and compares what it prints.
//
// Columns: server pid, version, notebook, kind, role, stale against 1.74.0
// ("-" for a superseded server, which is never counted).
//
// The fleet. Session 810 serves lane.burl and plant.burl: 811 is the newest
// lane.burl server (1.74.0, live and current), 812 serves plant.burl on
// 1.73.0 (live, stale), 813 is an older lane.burl server a Reconnect left
// behind (superseded), 815 is the burl mod's own server with exactly a
// burl-burl server's argv, started before everything else (a mod server is
// never superseded; here it is stale), and 814 is a bash child (not a server).
// Session 820 has 821, a current lane.burl server, and 822, a mod server on
// 1.74.0 older than 821 (still never superseded).

export const MCP_REFERENCE = '1.74.0'

export const MCP_ROWS = `
811 1.74.0 lane.burl srv live current
812 1.73.0 plant.burl srv live stale
813 1.73.0 lane.burl srv superseded -
815 1.73.0 lane.burl mod mod stale
821 1.74.0 lane.burl srv live current
822 1.74.0 lane.burl mod mod current
`
