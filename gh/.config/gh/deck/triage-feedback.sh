#!/usr/bin/env bash

set -euo pipefail

url=${1:?Usage: triage-feedback.sh PR_URL}
repository=${url%/pull/*}
repository=${repository#https://}
export GH_HOST="${repository%%/*}"

title="PR Feedback Triage: $repository [${url##*/}]"
prompt="Use the @pr-feedback-triage skill to assess feedback on $url. Fetch the latest discussion and check each substantive comment against the current PR head, including any fixes since the last assessment. Keep recommendations in chat. Do not edit files, change Git state, post to GitHub or resolve threads."

exec bash "$(dirname "$0")/session.sh" plan ses_gh_deck_triage "$title" "$prompt"
