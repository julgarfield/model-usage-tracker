#!/bin/sh
set -eu

project=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
reconnect_gemini=false
if [ "${1:-}" = "--reconnect-gemini" ]; then
    reconnect_gemini=true
    shift
fi
app=${1:-"$project/dist/AI Usage.app"}
if [ ! -x "$app/Contents/MacOS/AIUsage" ]; then
    printf 'AI Usage was not found at %s. Run make build in the project folder first.\n' "$app" >&2
    exit 1
fi

if [ "$reconnect_gemini" = true ]; then
    resources="$app/Contents/Resources"
    config="$resources/GeminiBrowserConfig.json"
    if [ ! -f "$config" ]; then
        printf 'Set a Gemini Chrome profile and rebuild AI Usage first. See README.md.\n' >&2
        exit 1
    fi
    CODEXBAR_CONFIG="$config" "$resources/CodexBar/CodexBarCLI" \
        cookie refresh --provider gemini --allow-keychain-prompt
fi

/usr/bin/open -a "$app" 'aiusage://refresh'
printf 'Refresh requested. See AI Usage for the result of each connection.\n'
