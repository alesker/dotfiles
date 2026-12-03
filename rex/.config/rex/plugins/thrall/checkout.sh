#!/bin/sh
set -eu

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

[ "$#" -ge 3 ] && [ "$#" -le 4 ] ||
  fail "Usage: $0 get|get-detached REPO LABEL [BASE], or $0 enter REPO LABEL LEASE_ID"

operation=$1
repo=$2
label=$3
argument=${4-}
expected_lease=
case "$operation" in
  get|get-detached)
    [ "$#" -eq 3 ] || [ -n "$argument" ] || fail "Pass a nonempty base branch"
    ;;
  enter)
    [ -n "$argument" ] || fail "Pass the original lease ID"
    expected_lease=$argument
    ;;
  *) fail "Use get, get-detached, or enter" ;;
esac
case "$label" in
  ''|-*|*[!a-z0-9-]*) fail "Use a mission label with lowercase letters, digits and hyphens" ;;
esac
[ "${#label}" -le 64 ] || fail "Use a mission label of at most 64 characters"
case "$repo" in
  /*) ;;
  *) fail "Pass an absolute checkout root" ;;
esac

cd -- "$repo"
root=$(git rev-parse --show-toplevel)
[ "$root" -ef "$repo" ] || fail "Pass the root of a Git checkout: $repo"
common=$(git rev-parse --path-format=absolute --git-common-dir)
# Resolve in-project pools from the main checkout, including for linked callers.
main_checkout=$(git worktree list --porcelain -z | jq -eRrs '
  split("\u0000")[0] | select(startswith("worktree ")) | ltrimstr("worktree ")
') || fail "Cannot find the main checkout for $repo"
cd -- "$main_checkout"
branch="mission/$label"

# Treehouse can show a lease before its setup hooks have finished. Lock both
# acquisition and lookup; Treehouse does not enforce unique holder labels.
exec 9>>"$common/rex-treehouse-$label.lock"
/usr/bin/lockf -t 15 9 || fail "Mission checkout is busy: $label in $repo"

find_lease() {
  slots=$(treehouse status --json)
  matches=$(printf '%s\n' "$slots" | jq -c --arg label "$label" '.[] | select(.lease_holder == $label)')
  lease=
  while IFS= read -r candidate; do
    [ -n "$candidate" ] || continue
    candidate_path=$(printf '%s\n' "$candidate" | jq -er '.path')
    candidate_root=$(git -C "$candidate_path" rev-parse --show-toplevel)
    [ "$candidate_root" -ef "$candidate_path" ] ||
      fail "Treehouse slot is not a Git checkout root: $candidate_path"
    # Clones of the same upstream can share one Treehouse pool.
    candidate_common=$(git -C "$candidate_path" rev-parse --path-format=absolute --git-common-dir)
    if [ "$candidate_common" -ef "$common" ]; then
      [ -z "$lease" ] || fail "Multiple Treehouse leases for $label in $repo"
      lease=$candidate
    fi
  done <<EOF
$matches
EOF
}

find_lease
if [ -z "$lease" ] && [ "$operation" != enter ]; then
  set -- get --no-fetch --lease "--lease-holder=$label" --json
  if [ "$operation" = get ]; then
    set -- "$@" "--branch=$branch"
  fi
  if [ -n "$argument" ]; then
    set -- "$@" "--base=$argument"
  fi
  allocation=$(treehouse "$@")
  expected_lease=$(printf '%s\n' "$allocation" | jq -er '.lease_id | select(length > 0)')
  find_lease
fi

[ -n "$lease" ] || fail "No Treehouse lease for $label in $repo"
lease_id=$(printf '%s\n' "$lease" | jq -er '
  select(.status == "leased" and .lock_error == null) | .lease_id | select(length > 0)
') || fail "Treehouse lease for $label is not ready; inspect it in $repo"
[ -z "$expected_lease" ] || [ "$lease_id" = "$expected_lease" ] ||
  fail "Treehouse lease changed for $label in $repo"

lease_branch=$(printf '%s\n' "$lease" | jq -er '
  if .detached == true then "" else .branch | select(length > 0) end
') || fail "Cannot determine the branch of the Treehouse lease for $label"
case "$operation:$lease_branch" in
  "get:$branch"|"get-detached:"|"enter:$branch"|"enter:") ;;
  *) fail "Treehouse lease for $label has an unexpected branch: ${lease_branch:-detached HEAD}" ;;
esac

slot=$(printf '%s\n' "$lease" | jq -er '.name')
slot_path=$(printf '%s\n' "$lease" | jq -er '.path')
checkout=$(treehouse enter --print-path "$slot")
[ "$checkout" = "$slot_path" ] || fail "Treehouse slot changed for $label in $repo"
printf '%s\n' "$lease"
