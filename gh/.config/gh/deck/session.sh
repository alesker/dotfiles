#!/usr/bin/env bash

set -euo pipefail

agent=$1
prefix=$2
title=$3
prompt=$4

printf 'Looking for session: %s\n' "$title"

params=(--param parentID=null --param "search=$title")
while true; do
  page=$(opencode api session.list "${params[@]}")
  session=$(jq -c --arg title "$title" 'first(.data[] | select(.title == $title))' <<<"$page")
  cursor=$(jq -r '.cursor.next // empty' <<<"$page")
  if [[ -n "$session" || -z "$cursor" ]]; then
    break
  fi
  params=(--param "cursor=$cursor")
done

if [[ -z "$session" ]]; then
  hash=$(printf '%s' "$title" | shasum -a 256)
  body=$(jq -n --arg id "${prefix}_${hash%% *}" --arg title "$title" --arg agent "$agent" --arg directory "$PWD" '{
    id: $id,
    title: $title,
    agent: $agent,
    location: {directory: $directory}
  }')
  session=$(opencode api session.create --data "$body" | jq -ce '.data')
fi

id=$(jq -er '.id' <<<"$session")
directory=$(jq -er '.location.directory' <<<"$session")
opencode api session.switchAgent --param "sessionID=$id" --data "{\"agent\":\"$agent\"}"

exec opencode "$directory" --session "$id" --prompt "$prompt"
