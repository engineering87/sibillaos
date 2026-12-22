#!/usr/bin/env bash
# catalog-freshness.sh: read-only drift detector for the signed model
# catalog. For every entry it asks the SOURCE whether the world still
# matches what the catalog records: Hugging Face LFS oids against the
# digests map and the files[] pins, ollama.com registry manifests
# against registry digests, repo availability and license tags for
# every HF-backed entry. It never modifies the catalog and never
# touches the signature: a recorded pin that stops matching upstream
# is a decision for the maintainer, not for a script - re-pin after
# review (tools/update-digests.sh or a jq edit, then the signing
# round) or remove the entry.
#
# Exit 0: everything verified. Exit 1: at least one DRIFT / MISSING /
# GONE / UNREACHABLE line in the report. Run monthly by the
# catalog-freshness workflow, runnable by hand anywhere curl and jq
# exist.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CATALOG="${1:-$DIR/../catalog/models.json}"

for dep in jq curl; do
  command -v "$dep" >/dev/null 2>&1 \
    || { echo "$dep is required and not in PATH" >&2; exit 1; }
done

PROBLEMS=0
problem() { echo "$*"; PROBLEMS=$((PROBLEMS + 1)); }

hf_api() {
  # one retry keeps a single network hiccup from crying drift
  curl -fsSL --retry 2 --retry-delay 5 "$1" 2>/dev/null
}

# --- 1. HF-hosted single-file quants: the digests map ---------------
while IFS= read -r id; do
  id="${id//$'\r'/}"
  [[ "$id" == hf.co/* ]] || continue
  repo="${id#hf.co/}"
  tree=$(hf_api "https://huggingface.co/api/models/$repo/tree/main") || {
    problem "UNREACHABLE $id: tree API did not answer"
    continue
  }
  # same key derivation as update-digests.sh: quant after the last
  # dash or dot, mmproj companions and shards excluded
  live=$(echo "$tree" | jq '[ .[]
      | select(.path | test("\\.gguf$"))
      | select(.path | test("(^|/)mmproj-") | not)
      | select(.path | test("-[0-9]{5}-of-[0-9]{5}\\.gguf$") | not)
      | select(.lfs.oid != null)
      | {key: (.path | sub("\\.gguf$"; "") | sub("^.*[-.]"; "")),
         value: ("sha256:" + .lfs.oid)} ]
    | from_entries')
  while IFS=$'\t' read -r quant recorded; do
    now=$(echo "$live" | jq -r --arg q "$quant" '.[$q] // empty')
    if [[ -z "$now" ]]; then
      problem "MISSING $id:$quant - the quant is no longer published upstream"
    elif [[ "$now" != "$recorded" ]]; then
      problem "DRIFT $id:$quant - recorded $recorded, upstream now $now"
    fi
  done < <(jq -r --arg id "$id" \
    '.models[] | select(.id == $id) | .digests | to_entries[] | [.key, .value] | @tsv' "$CATALOG")
done < <(jq -r '.models[] | select(.digests) | select(.id | startswith("hf.co/")) | .id' "$CATALOG")

# --- 2. registry-backed entries: the manifest model layer -----------
while IFS= read -r id; do
  id="${id//$'\r'/}"
  name="${id%%:*}"
  tag="${id##*:}"
  manifest=$(curl -fsSL --retry 2 --retry-delay 5 \
    -H "Accept: application/vnd.docker.distribution.manifest.v2+json" \
    "https://registry.ollama.ai/v2/library/$name/manifests/$tag" 2>/dev/null) || {
    problem "UNREACHABLE $id: registry manifest did not answer"
    continue
  }
  now=$(echo "$manifest" | jq -r \
    '.layers[] | select(.mediaType == "application/vnd.ollama.image.model") | .digest')
  recorded=$(jq -r --arg id "$id" --arg t "$tag" \
    '.models[] | select(.id == $id) | .digests[$t] // empty' "$CATALOG")
  if [[ -z "$now" ]]; then
    problem "GONE $id - the manifest no longer carries a model layer"
  elif [[ "$now" != "$recorded" ]]; then
    problem "DRIFT $id - recorded $recorded, registry now $now"
  fi
done < <(jq -r '.models[] | select(.source? == "registry") | .id' "$CATALOG")

# --- 3. files[] entries: every pinned file, by path ------------------
while IFS= read -r entry; do
  entry="${entry//$'\r'/}"
  id=$(echo "$entry" | jq -r '.id')
  repo="${id#hf.co/}"
  while IFS=$'\t' read -r name sha url; do
    # the HF path is whatever follows resolve/main/ in the pinned URL
    path="${url#*resolve/main/}"
    info=$(curl -fsSL --retry 2 --retry-delay 5 \
      -X POST -H "Content-Type: application/json" \
      -d "{\"paths\":[\"$path\"]}" \
      "https://huggingface.co/api/models/$repo/paths-info/main" 2>/dev/null) || {
      problem "UNREACHABLE $id/$name: paths-info API did not answer"
      continue
    }
    now=$(echo "$info" | jq -r '.[0].lfs.oid // empty')
    if [[ -z "$now" ]]; then
      problem "MISSING $id/$name - the file is no longer published upstream"
    elif [[ "$now" != "$sha" ]]; then
      problem "DRIFT $id/$name - recorded $sha, upstream now $now"
    fi
  done < <(echo "$entry" | jq -r '.files[] | [.name, .sha256, .url] | @tsv')
done < <(jq -c '.models[] | select(.files)' "$CATALOG")

# --- 4. every HF-backed entry: still there, still open, same license -
while IFS= read -r line; do
  line="${line//$'\r'/}"
  id="${line%%$'\t'*}"
  license="${line#*$'\t'}"
  repo="$id"
  [[ "$id" == hf.co/* ]] && repo="${id#hf.co/}"
  meta=$(hf_api "https://huggingface.co/api/models/$repo") || {
    problem "GONE $id - the HF repository does not answer (removed or renamed?)"
    continue
  }
  gated=$(echo "$meta" | jq -r '.gated')
  disabled=$(echo "$meta" | jq -r '.disabled')
  [[ "$gated" == "false" ]] || problem "DRIFT $id - repository became gated ($gated)"
  [[ "$disabled" == "false" ]] || problem "DRIFT $id - repository is disabled"
  live_license=$(echo "$meta" | jq -r '.cardData.license // empty')
  if [[ -n "$live_license" ]]; then
    rec=$(echo "$license" | tr '[:upper:]' '[:lower:]')
    liv=$(echo "$live_license" | tr '[:upper:]' '[:lower:]')
    [[ "$rec" == "$liv" ]] \
      || problem "DRIFT $id - license tag changed: recorded $license, upstream now $live_license"
  fi
done < <(jq -r '.models[] | select(.source? != "registry") | [.id, .license] | @tsv' "$CATALOG")

echo
if [[ "$PROBLEMS" -eq 0 ]]; then
  count=$(jq '.models | length' "$CATALOG")
  echo "catalog freshness: all $count entries verified against their sources"
  exit 0
fi
echo "catalog freshness: $PROBLEMS problem(s) found - review and re-pin after"
echo "the signing round, or remove the entry (docs/supply-chain.md)"
exit 1
