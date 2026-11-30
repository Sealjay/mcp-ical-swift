#!/usr/bin/env bash
BINARY="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/calendar-reader"

if [[ ! -x "$BINARY" ]]; then
	echo "Calendar helper is missing. Run 'bun run build' first." >&2
	exit 1
fi

if result=$("$BINARY" grant); then
	echo "Calendar access granted." >&2
else
	echo "$result" >&2
	exit 1
fi
