#!/usr/bin/env bash
# Push main to origin with retry against the bot auto-commit race.
#
# origin/main can move between our pull and our push (the RELEASES.md sync
# bot commits between them). A plain `git push` then fails with
# "non-fast-forward", and a manual rebase can conflict on RELEASES.md.
#
# This script pulls with rebase, pushes, and retries on a rejected push.
# A rebase conflict stops the script so you can resolve it by hand.
#
# Usage: bash scripts/push-main.sh

set -euo pipefail

MAX_ATTEMPTS=5
for i in $(seq 1 "$MAX_ATTEMPTS"); do
    echo "[push-main] attempt $i/$MAX_ATTEMPTS: pulling with rebase..."
    if ! git pull --rebase origin main; then
        echo "[push-main] rebase failed. Resolve the conflict by hand, then run this script again." >&2
        exit 1
    fi
    echo "[push-main] pushing..."
    if git push origin main; then
        echo "[push-main] push succeeded on attempt $i."
        exit 0
    fi
    echo "[push-main] push rejected (remote moved). Retrying in $((i * 2))s..." >&2
    sleep $((i * 2))
done

echo "[push-main] push failed after $MAX_ATTEMPTS attempts." >&2
exit 1
