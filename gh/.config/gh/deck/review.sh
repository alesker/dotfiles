#!/usr/bin/env bash

set -euo pipefail

url=${1:?Usage: review.sh PR_URL}
repository=${url%/pull/*}
repository=${repository#https://}
export GH_HOST="${repository%%/*}"

title="PR Review: $repository [${url##*/}]"
prompt="Review $url. Fetch the latest PR diff and discussion. Continue any earlier review in this session, checking which findings are fixed and what changed. Report actionable findings with severity and file/line references here. Do not edit files or change Git/GitHub state."

exec bash "$(dirname "$0")/session.sh" review ses_gh_deck_review "$title" "$prompt"
