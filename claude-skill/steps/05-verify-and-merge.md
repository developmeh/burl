# Step 5: break pass, check, merge, release

**Skip this step if** no lane has handed over a sha.

## 1. The lane's handover

A lane hands over when its unit is done: red first (each new test seen
failing before the fix), a mutant per guarded arm (break the source, watch
the named example go red, restore it), the targeted checks for what it
changed (tests, lint, format, a build of each component it touches), and a
squash to one commit on the branch point. It sends the sha, the tree hash,
each check it ran with its verdict line, and what it deliberately left
undone.

A lane runs no full check. You run one, on the combined batch (section 3),
because lanes that each pass can still break each other. Ask a lane for a
full check of its own only when its change is to the build itself, where a
targeted build cannot see the effect.

## 2. The break pass

Send the sha to the support seat (step 3) and ask it to try to break it.
Wait for a verdict per finding. A finding goes back to the **same lane
session**, which still holds the context; the fixed sha gets another
break pass on the findings.

## 3. The merge recipe

Only after a clean break pass. Merge every unit in the batch locally,
then run one full check of the combined tree before any push. The last
line prints the merged tree:

```
git checkout <main>
git merge --no-ff <squashed sha> -m "Merge lane-<name>: <what a person can now do> (<plan>, <unit>)"
git rev-parse 'HEAD^{tree}'
```

- **One full check per batch, of the combined tree**, in a detached verify
  worktree at the merged commit:
  `BURL_BUILD_KIND=check ~/.claude/burl-buildslot.sh <check> > log 2>&1`.
  Only one runs machine-wide; it waits for the check lock, and nothing
  heavy runs beside it.
- **Read the verdict off the log file yourself**: the check's own exit
  line, never a pipe's or a task notification's; no `No space left` in the
  log; and the tree it checked is the tree you push
  (`git rev-parse 'HEAD^{tree}'`). A merge or amend after the check
  started makes its verdict historical: check the new tree.
- **A red batch goes back to the lane whose unit broke it**, in its same
  session. Drop that merge or wait for the fix, then check the new
  combined tree.
- **Never push a pending verdict.** Gate the push on the check's own
  verdict line in its log, not a grep that also matches a failure:

  ```
  grep -q '<the exit-0 verdict line>' log && git push
  ```

- Trailers that close tickets go in the message's last paragraph with no
  blank line above them; check `git log -1 --format='%(trailers)'`.
- Record the slice as merged (with the sha) in the plan's Status, and
  tell the lane and the support seat.

## 4. A release

Cut it with the project's release recipe, last, from a merged and checked
main branch. Ask the owner once more before pushing the tag whether this
commit is still the release, unless they have said to go ahead.

1. **Prebuild and cache whatever CI will pull** (build inputs, toolchains,
   the release artifacts' dependencies) before tagging, so the release
   jobs fetch rather than build.
2. **Write the release notes**, including anything the release ships
   without: a check skipped, a mutation baseline not refreshed. That goes
   in the notes, where a reader sees it, never only in a flag.
3. **Push the main branch first, then the tag in a push of its own.** In
   one push, a CI service can run a single job for the branch that skips
   every step and run no job for the tag at all (measured on sourcehut
   builds, 2026-11-06).
4. **Read every CI step's status.** Each step must show as run and
   passed, not skipped: a green job whose steps were skipped is not a
   release.
5. **Read the tag message back** (`git tag -l --format='%(contents)' <tag>`)
   against the notes file.
6. **Verify what users install, the way they install it**, in a scratch
   environment that can neither read nor write the real one: the same
   download, the same install command, a scratch home folder.

Next: `steps/06-end-a-session.md`.
