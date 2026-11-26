#!/usr/bin/env bash

op account get >/dev/null

# The first argument is a JSON registry: vault -> array of item objects ->
# array of { "name": "<keychain service>", "value": "<1Password field>" }.
# Example: { "op://vault": [{ "item": [{ "name": "API_KEY", "value": "credential" }] }] }
# Each entry reads op://vault/item/credential into the named Keychain service.
mapfile -t SECRETS < <(
  jq -r '
    to_entries[] as $vault
    | $vault.value[]
    | to_entries[] as $item
    | $item.value[]
    | "\(.name)|\($vault.key)/\($item.key)/\(.value)"
  ' "$1"
)

for item in "${SECRETS[@]}"; do
  key="${item%%|*}"
  reference="${item#*|}"
  secret="$(op read "$reference")"

  security add-generic-password \
    -a "$USER" \
    -s "$key" \
    -w "$secret" \
    -U \
    >/dev/null

  echo "Keychained: $key"
done

echo "Finished bootstrapping secrets."
