#!/bin/sh
set -eu

project=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
app=${1:-"$project/dist/AI Usage.app"}
if [ ! -x "$app/Contents/MacOS/AIUsage" ]; then
    printf 'AI Usage was not found at %s. Run make build in the project folder first.\n' "$app" >&2
    exit 1
fi

/usr/bin/open -a "$app" 'aiusage://refresh'
printf 'Refresh requested. See AI Usage for the result of each connection.\n'
