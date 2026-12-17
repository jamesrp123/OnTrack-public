#!/bin/bash
# Installs Personal.config (private household values: profile name, family plan seeds, timeline link,
# email account, device UDIDs) from the private repository, without committing it here.
#   - Shared/Personal.config       bundled into the iOS app and widget (gitignored)
#   - ~/Library/Application Support/OnTrack/Personal.config   read by the Tools/*.py helpers
# Source, first found: $ONTRACK_PERSONAL_SRC, a private checkout at $ONTRACK_PRIVATE (default ~/OnTrack),
# or the private GitHub repo $ONTRACK_PRIVATE_REPO (default jamesrp123/OnTrack) through `gh api`.
set -eu
cd "$(dirname "$0")/.."
FILE="personal/Personal.config"
PRIVATE="${ONTRACK_PRIVATE:-$HOME/OnTrack}"
REPO="${ONTRACK_PRIVATE_REPO:-jamesrp123/OnTrack}"
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
if [ -n "${ONTRACK_PERSONAL_SRC:-}" ]; then
  cp "$ONTRACK_PERSONAL_SRC" "$tmp"
elif [ -f "$PRIVATE/$FILE" ] && [ "$(cd "$PRIVATE" && pwd)" != "$(pwd)" ]; then
  cp "$PRIVATE/$FILE" "$tmp"
else
  gh api "repos/$REPO/contents/$FILE" -H "Accept: application/vnd.github.raw" > "$tmp"
fi
python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$tmp"
cp "$tmp" Shared/Personal.config
mkdir -p "$HOME/Library/Application Support/OnTrack"
cp "$tmp" "$HOME/Library/Application Support/OnTrack/Personal.config"
echo "Personal.config installed (Shared/ and ~/Library/Application Support/OnTrack/)."
