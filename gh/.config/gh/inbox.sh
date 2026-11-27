#!/usr/bin/env bash

message='Paste a PR URL to assign yourself.'

while true; do
  url=$(FZF_DEFAULT_OPTS_FILE="$HOME/.config/fzf/fzfrc" fzf \
    --style=minimal --layout=reverse --border=rounded --border-label=' Inbox ' \
    --preview='' \
    --prompt='PR URL > ' --info=hidden \
    --header="$message" \
    --footer='Enter add | Esc clear | Ctrl+C quit' \
    --bind='enter:accept-or-print-query,esc:clear-query' </dev/null) || exit $?
  [[ -n "$url" ]] || continue

  if [[ "$url" != https://*/pull/* ]]; then
    message='Paste a full PR URL: https://HOST/OWNER/REPO/pull/NUMBER'
    continue
  fi

  printf 'Assigning %s...\n' "$url"
  if output=$(gh pr edit --add-assignee '@me' -- "$url" 2>&1); then
    message="Assigned to you: $url"
  else
    message="$output"
  fi
done
