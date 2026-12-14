#!/bin/sh
# amphetamine-input
# {
#   "name": "Rex activity",
#   "description": "On while a local Rex pane is working or waiting for input.",
#   "signal": "rex-active",
#   "runs": "interval",
#   "interval": 5
# }
# end-amphetamine-input

rex=/opt/homebrew/bin/rex
script="$HOME/.config/rex/amphetamine/rex-active.lua"

if [ ! -f "$rex" ] || [ ! -x "$rex" ]; then
  printf 'Rex activity: missing or non-executable Rex CLI: %s\n' "$rex" >&2
  exit 1
fi

if [ ! -f "$script" ] || [ ! -r "$script" ]; then
  printf 'Rex activity: missing or unreadable status script: %s\n' "$script" >&2
  exit 1
fi

# Always check the local server, even when invoked from inside a Rex pane.
unset REX_SERVER REX_BLOCK REX_CLIENT
if answer=$("$rex" --autostart=false --timeout 1s 'do' "$script") &&
  [ "$answer" = on ]; then
  printf '%s\n' on
else
  printf '%s\n' off
fi
