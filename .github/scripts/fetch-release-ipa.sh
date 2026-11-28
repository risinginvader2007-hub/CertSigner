#!/usr/bin/env bash
# Downloads the published release IPA for the self-update signing tests.
#
#   fetch-release-ipa.sh <owner/repo> <output .ipa>
#
# Exit 0 + "required"  : the IPA was downloaded; the tests must sign it.
# Exit 0 + "bootstrap" : this repository has never published a release (no published release now,
#                        and no Build IPA run on main ever completed its "Publish to Releases"
#                        step, all runs checked): the tests may skip.
# Exit 1               : anything else (API or auth error, release without the IPA, download
#                        failure, or a release that existed but didn't come back in time).
#
# The only release is "latest", which build.yml deletes and re-creates on every publish, so
# "no release right now" alone is not proof of a new repository: when main has published before,
# this waits for the release to come back instead of skipping.
#
# Test hooks: GH (the gh command), FETCH_WAIT_TRIES / FETCH_WAIT_SECONDS (polling).
set -uo pipefail

REPO="$1"
OUT="$2"
GH="${GH:-gh}"
TRIES="${FETCH_WAIT_TRIES:-12}"
WAIT="${FETCH_WAIT_SECONDS:-15}"

fail() { echo "ERROR: $*" >&2; exit 1; }

published_count() {
  # Published (non-draft) releases. Fails the script on any API error.
  local count
  count=$("$GH" api "repos/$REPO/releases?per_page=100" --jq '[.[] | select(.draft | not)] | length') \
    || fail "couldn't list releases (API or authentication error)"
  [[ "$count" =~ ^[0-9]+$ ]] || fail "unexpected answer listing releases: $count"
  echo "$count"
}

count=$(published_count) || exit 1
if [ "$count" -eq 0 ]; then
  # Did any Build IPA run on main ever complete its "Publish to Releases" step? That step runs
  # before the web, relay and pages jobs, so a run can publish and still fail overall: the run's
  # conclusion is not evidence either way, the step's is.
  runs=$("$GH" api "repos/$REPO/actions/workflows/build.yml/runs?branch=main&per_page=100" \
           --jq '"\(.total_count) \([.workflow_runs[].id] | join(" "))"') \
    || fail "couldn't read the Build IPA run history (API or authentication error)"
  total="${runs%% *}"
  ids="${runs#"$total"}"
  [[ "$total" =~ ^[0-9]+$ ]] || fail "unexpected answer reading the run history: $runs"
  inspected=0
  published_before=no
  for id in $ids; do
    [[ "$id" =~ ^[0-9]+$ ]] || fail "unexpected run id in the history: $id"
    steps=$("$GH" api "repos/$REPO/actions/runs/$id/jobs?per_page=100" \
              --jq '[.jobs[].steps[]? | select(.name == "Publish to Releases" and .conclusion == "success")] | length') \
      || fail "couldn't read the jobs of Build IPA run $id (API or authentication error)"
    [[ "$steps" =~ ^[0-9]+$ ]] || fail "unexpected answer reading run $id: $steps"
    inspected=$((inspected + 1))
    if [ "$steps" -gt 0 ]; then published_before=yes; break; fi
  done
  if [ "$published_before" = no ] && [ "$inspected" -ge "$total" ]; then
    echo "bootstrap"
    echo "No Build IPA run on main has ever published a release ($total run(s) checked): the self-update tests will skip." >&2
    exit 0
  fi
  if [ "$published_before" = yes ]; then
    echo "Build IPA run $id published a release before; waiting for the release to be re-created." >&2
  else
    echo "Only $inspected of $total Build IPA runs could be checked; treating the history as published." >&2
  fi
  # A release existed before (or may have): it is being re-created right now. Wait for it.
  for _ in $(seq 1 "$TRIES"); do
    sleep "$WAIT"
    count=$(published_count) || exit 1
    [ "$count" -gt 0 ] && break
  done
  [ "$count" -gt 0 ] || fail "main has published releases before, but none is published now (checked for $((TRIES * WAIT)) s)"
fi

assets=$("$GH" api "repos/$REPO/releases/tags/latest" --jq '[.assets[].name] | join(",")') \
  || fail "$count published release(s), but the 'latest' release can't be read (missing tag or API error)"
case ",$assets," in
  *,CertSigner.ipa,*) ;;
  *) fail "the 'latest' release has no CertSigner.ipa (assets: ${assets:-none})" ;;
esac

"$GH" release download latest -R "$REPO" -p CertSigner.ipa -O "$OUT" --clobber || fail "downloading CertSigner.ipa failed"
[ -s "$OUT" ] || fail "the downloaded CertSigner.ipa is empty"
echo "required"
