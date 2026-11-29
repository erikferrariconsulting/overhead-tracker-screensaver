#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Inspect Git's index, not the user's local build products. Never delete output.
generated="$(git ls-files -- \
    ':(glob)**/.DS_Store' '.DS_Store' \
    ':(glob)build/**' ':(glob)DerivedData/**' ':(glob).build/**' \
    debug_runner ':(glob)debug_runner.dSYM/**')"
if [[ -n "$generated" ]]; then
    echo "Generated workspace artifacts are tracked in Git:" >&2
    echo "$generated" >&2
    exit 1
fi

# These paths need not exist. Check ignore coverage without creating clutter.
for artifact in build/check/probe DerivedData/check/probe .build/check/probe \
    debug_runner debug_runner.dSYM/probe .DS_Store App/.DS_Store Tests/.DS_Store; do
    if ! git check-ignore --no-index --quiet "$artifact"; then
        echo "Generated artifact is not ignored: $artifact" >&2
        exit 1
    fi
done
echo "Workspace hygiene verified: generated artifacts are untracked and ignored"
