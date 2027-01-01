# Releasing SibillaOS

The release is not done at the tag. This is the whole procedure, in
order, because the post-tag half is the half that gets forgotten.

## Before the PR

1. The cycle's roadmap section flips to `(released)` with a one-line
   summary and a link to `docs/releases/vX.Y.0.md`, which exists and
   follows the structure of the previous notes. A stub section for the
   next cycle carries everything that survives.
2. The catalog, if it changed this cycle, verifies in the clone:
   `gpg --verify catalog/models.json.asc catalog/models.json` says
   Good with the date of the cycle's re-sign, and the digest count is
   what the cycle left (`jq '[.models[].digests // {} | length] | add'`).

## The PR and the tag

3. Squash PR from `release/X.Y` to `main`, title
   `release: SibillaOS X.Y.0 - <the cycle's name>`. Merge on green.
4. `git checkout main && git pull && git tag vX.Y.0 && git push origin vX.Y.0`.
5. Wait for the TAG run to go fully green. Tag runs carry the real
   version into the debs and the demo; branch runs carry a fallback
   version, which is why nothing below may use a branch-run artifact.

## After the tag - the forgettable half

6. GitHub Release: draft on tag vX.Y.0, body = the full content of
   `docs/releases/vX.Y.0.md`, attach the tag run's artifacts: both
   SBOMs and installed-packages.tsv. The ISO `.part` files, the cloud
   qcow2 parts and their SHA256SUMS are NOT published while the
   Canonical trademark permission has not been granted (the images are modified
   Ubuntu; see the README's Quick start note): CI attaches them only
   when the PUBLISH_IMAGES repository variable is 'true'. Flip that
   variable, and restore this step's full 14-asset list, only when the
   permission arrives in writing. Before flipping, remember that the
   images redistribute third-party binaries: the llmd debs inside them
   carry their copyright files and llmd-install-ollama places ollama's
   MIT notice at /usr/share/doc/ollama/copyright, so a published image
   ships every notice; keep that true for anything the images grow.
7. The demo: download the TAG run's `terminal-demo` artifact, then
   verify before swapping - `grep -c "X.Y.0" demo.svg` above zero,
   `grep -c "~dev" demo.svg` exactly zero (X.Y.0~dev is the dev
   fallback version; seeing it means a branch-run artifact) - and commit it as
   `branding/demo-quickstart.svg` directly on main.
8. Confirm the apt repository answers with the new version:
   the upgrade-test job on the next push proves it end to end, and
   `https://engineering87.github.io/sibillaos/apt/InRelease` answering
   is the quick manual check.
9. Only now branch `release/X.Y+1` from the updated main. A branch cut
   before the merge is missing the whole previous cycle and must be
   deleted and recut, not rebased by hand.
10. First commit on the new branch: bump the dev fallback in
   `packages/build-debs.sh` to `X.Y+1.0~dev`. Branch builds must sort
   above every published release (the upgrade-test depends on it) and
   above any versioned Breaks/Replaces cutoff, while the tilde keeps
   them below the real tag.

## Announcing

11. The distribution pack for the release references files on main:
    publish only after the tag, and only when there is time to answer
    comments in the first hours.
