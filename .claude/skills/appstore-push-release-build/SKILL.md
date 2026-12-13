---
name: appstore-push-release-build
description: Build and upload the App Store release-candidate build — confirms the release checklist has been worked through, prompts for the new App Store version number, bumps MARKETING_VERSION on a release branch, then runs `fastlane ios beta` so the candidate lands in TestFlight (auto-bumps build number from ASC, archives, uploads, auto-commits the build-number bump), then hands the commit to `/create-pr` (gate, push, PR) and stops; `/merge-pr` lands it on a later turn. The same binary is then manually tested via TestFlight and attached to the App Store version in ASC — one build serves both. Does NOT submit for review — that stays a manual App Store Connect step. Use when the release checklist reaches the release-candidate build step, or when asked to push a release build. Invoked via /appstore-push-release-build.
---

# Push the App Store release-candidate build

Produces the one binary that serves both the final TestFlight test and the
App Store submission: version bump → branch → build → upload to TestFlight →
commit → `/create-pr`. TestFlight builds and App Store submissions share
one build pool in ASC, so the build the user tests is the one attached to the
version and submitted; there is no separate App Store archive.
Submitting for review stays a manual ASC click.

This wraps the same `fastlane ios beta` lane as `appstore-push-testflight-build`,
adding the release-checklist confirmation and the `MARKETING_VERSION` bump.
The dormant `fastlane ios release` lane (separate full-binary upload via deliver)
is NOT used here.

The `beta` lane verifies ship secrets
(`scripts/verify_release_secrets.sh`), queries ASC for the next build number,
bumps `CURRENT_PROJECT_VERSION` in `project.xcproj`, archives and exports the
`.ipa`, uploads to TestFlight, and auto-commits the project-file change.

## Preconditions

Normally invoked from `/appstore-prepare-for-release` with the checklist's
Phases 0–3 complete. Either way, step 1 always asks the user to confirm the
checklist has been worked through; never build against unfinished release prep:

- Metadata already pushed and current (`python3
  scripts/translate_metadata/check_metadata.py` exits 0).
- Screenshots already pushed and current (or deliberately unchanged).
- The latest CI run on `main` is green (`gh run list --branch main --event push --limit 1`).

## Progress checklist

Print this unchecked at the start; re-print with `- [x]` as each step completes.

1. **Prep + version** — user confirmed checklist prep and the new version number
2. **Pre-flight** — clean working tree, on `main`, up-to-date with `origin`
3. **Branch** — create `u/jimmyho/claude-code/release-vX.Y.Z`
4. **Version bump** — `MARKETING_VERSION` set + committed
5. **Build & upload** — `fastlane ios beta` running in background (~10–15 min)
6. **Verify commit** — lane auto-committed `chore(release): set build number to N`
7. **PR** — `/create-pr` run (gate, push, PR opened); record PR number
8. **Hand back** — report the PR; `/merge-pr <PR>` on a later turn

## Recipe

### 1. Confirm prep + version number — always prompt, never assume

Read the current value:

```bash
grep MARKETING_VERSION simple-recurring-budgets.xcodeproj/project.xcproj | head -2
```

Then ask the user (one AskUserQuestion call, three questions):

1. **"Have you worked through the release checklist —
   `/appstore-prepare-for-release`, or manually through
   `docs/app-store-release-checklist.md` Phases 0–3?"** If an in-flight
   snapshot exists in `releases/`, cite its state alongside the question. A
   no (or "not sure") means stop and route to
   `/appstore-prepare-for-release` instead of building.
2. **The new App Store version number**, showing the current
   `MARKETING_VERSION` and, if known, the version ASC expects. The version is
   a product decision: confirm it here even if the checklist snapshot names one.
3. **"Are screenshots and metadata for this release already pushed (or
   deliberately unchanged)?"** A no means stop and finish the checklist's
   Phase 2 first; a candidate built before the listing is final invites a
   mismatched submission.

### 2. Pre-flight

```bash
git status --porcelain
git branch --show-current
git fetch origin
git log HEAD..origin/main --oneline
```

- **Dirty working tree**: stop and ask the user to commit or stash first.
  (Exception: an in-flight release-checklist snapshot in `releases/` is fine.)
- **Not on `main`**: stop and confirm before building a release candidate
  from a non-main branch.
- **Behind `origin/main`**: `git pull --ff-only`.

### 3. Create the release branch

```bash
git checkout -b u/jimmyho/claude-code/release-vX.Y.Z
```

### 4. Bump MARKETING_VERSION and commit

Update every `"MARKETING_VERSION": "…",` occurrence (one per target) in
`simple-recurring-budgets.xcodeproj/project.xcproj` with the Edit tool
(`replace_all`), then verify:

```bash
grep MARKETING_VERSION simple-recurring-budgets.xcodeproj/project.xcproj
```

Commit it separately from the lane's build-number auto-commit. Write the message to `tmp/commit-msg.txt` with the Write tool
(never heredoc):

```
chore(release): bump version to X.Y.Z

Co-Authored-By: <standard Claude co-author footer>
```

```bash
git add simple-recurring-budgets.xcodeproj/project.xcproj
git commit -F tmp/commit-msg.txt
```

### 5. Build & upload — `fastlane ios beta`

Run in the background (`run_in_background: true`):

```bash
fastlane ios beta 2>&1 | tee tmp/release-build.log
```

The lane (~10–15 min) verifies ship secrets → sets the real next build
number from ASC → archives and exports with `-allowProvisioningUpdates` →
uploads to TestFlight (`skip_waiting_for_build_processing: true`) →
auto-commits `chore(release): set build number to <N>`.

Do not use the Monitor tool for ticks (it prompts on each re-arm). Track
progress on 5-minute background sleep ticks instead (memory
`feedback_no_prompt_periodic_progress`): launch `sleep 300` in the background;
on its completion, read the last 10 lines of `tmp/release-build.log`, report a
one-line status, re-arm; stop when the fastlane task exits.

### 6. Verify the auto-commit

```bash
git log --oneline -3
tail -60 tmp/release-build.log
```

**Auto-commit present**: record N; go to step 7.

**Failure branches** (no auto-commit + error in the log): surface the last 80
lines and stop; the version-bump commit stays on the branch, so re-run after the fix.
- *Ship-secrets guard tripped* — configure `config/Secrets.local.xcconfig`
  per `CONTRIBUTING.md § B`, then re-run.
- *Signing failure* — `fastlane ios verify_auth`; check the distribution cert
  and profile in Xcode / ASC.
- *Archive or export failure* — the lane stops naming `fastlane/build/logs/archive.log` or `export.log` and quoting its first `error:` lines; fix and re-run from step 5.
- *Upload failure (ASC HTTP 500)* — transient; wait a few minutes and re-run.

**Upload succeeded but no commit** (rare): stage
`simple-recurring-budgets.xcodeproj/project.xcproj`, read N from the file,
and commit `chore(release): set build number to <N>` manually via
`tmp/commit-msg.txt`.

### 7–8. PR, then hand back

Same flow as `appstore-push-testflight-build` steps 5–6: invoke `create-pr`
(gate, push, PR) and stop. `/merge-pr <PR>` merges it on a later turn, once
CI's full run is green.

- **Title:** `chore(release): vX.Y.Z — bump version and upload build <N>`
- **Body** (`tmp/pr-body.md`, Write tool): What = version bump to X.Y.Z +
  release-candidate build <N> uploaded to TestFlight for App Store submission;
  cross-cutting concerns section all N/A (build infrastructure only).

### After the version/build PR merges

Run this once `/merge-pr` has landed the PR (normally driven from
`/appstore-prepare-for-release` at P4.1). It resolves the **release commit**,
which P6.3 later tags: normally the PR's squash-merge commit on `main`, whose
app tree matches the shipped binary. In the step 4 fallback it is the PR's head
commit instead, which is not on `main`. If a later build replaces this one
(failed test, rejection), resolve it again for the new PR and overwrite the
field.

The lane bumps the build number, archives that tree, then commits only the
bump as `chore(release): set build number to <N>`, so that **build-number
commit** is exactly what was uploaded. Files under `releases/` are left out of
the check, because snapshot edits don't affect the binary.

1. Confirm the PR merged and resolve its squash-merge commit:
   `gh pr view <PR> --json state,mergeCommit --jq '.state + " " + .mergeCommit.oid'`.
   Anything but `MERGED` means stop: there is no release commit yet.
2. Find the build-number commit in
   `gh pr view <PR> --json commits --jq '.commits[] | .oid + " " + .messageHeadline'`.
   It and the PR head may exist only on the deleted release branch, so run
   `git fetch origin pull/<PR>/head` before the checks.
3. Run `git diff --quiet <build-number commit> <merge commit> -- . ':!releases'`.
   Exit 0 means the trees match, and the merge commit is the release commit.
   (Swap `--quiet` for `--stat` to see what differs; `--stat` exits 0 either
   way, so don't judge by its exit code.)
4. Exit 1 means the squash holds changes that aren't in the binary. Run the
   same check against the PR's head commit
   (`gh pr view <PR> --json headRefOid --jq .headRefOid`):
   - Exit 0: `main` moved while the PR was open. Use the head commit as the
     release commit and note why in the snapshot; the tag will then sit off
     `main`, so P0.2's `git log vLAST..main` also lists `main` commits from
     while the PR was open.
   - Exit 1: the branch changed app files after the upload (for example
     `/create-pr` fixes), so the uploaded binary doesn't match the reviewed
     code. Stop and report what differs. Don't record a release commit; the
     candidate needs re-cutting, since a different binary is never relabelled
     as tested.
5. Record it in the snapshot header as `Release commit: <short-sha>` and in
   the P4.1 Note.

When P4.1 reuses an existing candidate instead of cutting one, run the same
steps against the PR that landed that candidate's build-number commit.

### Done — hand back to the checklist

Report: **"Release candidate build <N> (vX.Y.Z) is uploaded and PR #<PR> is
open (merge it with `/merge-pr <PR>` once CI is green). Apple takes ~30 min to process it; then install build <N> via
TestFlight for the final manual test (Settings must show vX.Y.Z (<N>) with no
'Debug' badge). That exact build is what you attach to the version in ASC and
submit for review — nothing has been submitted yet."** If running under
`/appstore-prepare-for-release`, mark the corresponding snapshot items and
continue the checklist.
