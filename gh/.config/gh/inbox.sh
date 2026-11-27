#!/usr/bin/env bash

message='Paste a PR URL to add yourself as a reviewer.'
pr_url_pattern='^https://([[:alnum:].-]+)(:[0-9]+)?/([[:alnum:]_-]+/[[:alnum:]_.-]+)/pull/([0-9]+)([/?#]|$)'

while true; do
  url=$(FZF_DEFAULT_OPTS_FILE="$HOME/.config/fzf/fzfrc" fzf \
    --style=minimal --layout=reverse --border=rounded --border-label=' Inbox ' \
    --preview='' \
    --prompt='PR URL > ' --info=hidden \
    --header="$message" \
    --footer='Enter add | Esc clear | Ctrl+C quit' \
    --bind='enter:accept-or-print-query,esc:clear-query' </dev/null) || exit $?
  [[ -n "$url" ]] || continue

  if [[ ! "$url" =~ $pr_url_pattern ]]; then
    message='Paste a full PR URL: https://HOST/OWNER/REPO/pull/NUMBER'
    continue
  fi

  host=${BASH_REMATCH[1]}
  repository=${BASH_REMATCH[3]}
  number=${BASH_REMATCH[4]}
  if ! reviewer=$(gh api --hostname "$host" user --jq .login); then
    message="Could not get your GitHub login for $host."
    continue
  fi

  printf 'Requesting review for %s...\n' "$url"
  if output=$(gh api --hostname "$host" --method POST --silent \
    "repos/$repository/pulls/$number/requested_reviewers" \
    --raw-field "reviewers[]=$reviewer" 2>&1); then
    message="Review requested from you: $url"
  else
    message="$output"
  fi
done
