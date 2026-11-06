# Step 3: staff the support seat

**Skip this step if** a support session already exists (a `-support`
name in `ListAgents`, in tab 1). Go to step 4.

Staff it deliberately; it will not occur to you. The support seat has no
worktree, no branch and no build slot. It is consulted, never assigned.
Its whole value is owning no code, so it can try to break every lane's
work without defending any of it. If it cannot be staffed, cut a lane
rather than staff it from one.

## Launch it in tab 1

```
<skill>/scripts/fleet-launch.sh support <project>-support     # from the main checkout
```

That opens it in tab id 0 beside you, with the mod and the server. Then
add the `usage-watch` pane under it (step 2).

## Brief it

Once its socket appears (`ListAgents`), send one complete brief:

- who it is: the support seat, consulted and never assigned, reporting to
  you only, never to a lane;
- what to read first: `roles/support.md` in this skill, then
  `burl_guidance_read` on Work, and its first reply confirms its model and
  a `complete:true` read;
- the standing rules: detached verify worktrees removed after each merge,
  never commit to a lane branch, push or merge, no full check of its own,
  heavy jobs through `burl-heavyslot.sh`, real-input work on an instance
  of its own (a private Xvfb, browser profile or pty), never the owner's,
  copies of the notebook read-only and deleted after;
- where everyone is working.

## Using it

Give it a sha and ask it to **break** it: "try to break `<sha>` on
`<branch>`, tree `<tree hash>`; the lane says it does X; the check was
green with N examples." Ask for a verdict per finding and the clean reads
too. Relay what a lane claims as relayed, not verified.

When two or more units wait for a break pass, launch a second reviewer
(`fleet-launch.sh reviewer lane-<name>-review`), consulted and never
assigned, and end it when the queue drains.

Next: `steps/04-dispatch-a-lane.md`.
