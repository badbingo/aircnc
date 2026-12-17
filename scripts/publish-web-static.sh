#!/usr/bin/env bash
# Publish only the production web build to the public GitHub Pages repository.
# Run explicitly from a local machine. This never adds a remote to the source repo.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ ! -f apps/web/.env.local && -z "${VITE_SUPABASE_URL:-}" ]]; then
  echo "Missing public VITE_SUPABASE_URL configuration; refusing an unintended build." >&2
  exit 1
fi

npx --yes pnpm@12.26.0 build:web

if find apps/web/dist -name '*.map' -type f | grep -q .; then
  echo "Refusing to publish source maps." >&2
  exit 1
fi

PUBLISH_DIR="$(mktemp -d /tmp/aircnc-static-pages.XXXXXX)"
git clone --depth 1 https://github.com/badbingo/aircnc.git "$PUBLISH_DIR"

# Use checksums because openrsync's size+mtime quick check can skip an
# index.html whose hashed asset references changed without changing size.
rsync -a --delete --checksum \
  --exclude=.git --exclude=README.md --exclude=.DS_Store --exclude='._*' \
  "$ROOT/apps/web/dist/" "$PUBLISH_DIR/"
printf 'aircnc.cc\n' > "$PUBLISH_DIR/CNAME"
touch "$PUBLISH_DIR/.nojekyll"

if ! cmp -s "$ROOT/apps/web/dist/index.html" "$PUBLISH_DIR/index.html"; then
  echo "Published index.html does not match the production build." >&2
  exit 1
fi

cd "$PUBLISH_DIR"
if git ls-files --others --exclude-standard | grep -E '\.(ts|tsx|jsx|swift|sql|py|yml|yaml|map)$'; then
  echo "Refusing to publish source-like files." >&2
  exit 1
fi

git config user.name badbingo
git config user.email owenjass@gmail.com
git add -A

if git diff --cached --quiet; then
  echo "No static website changes to publish. Temporary directory: $PUBLISH_DIR"
  exit 0
fi

git commit -m "Publish Aircnc static website"
git push origin main
echo "Published static-only commit $(git rev-parse --short HEAD)"
echo "Temporary release directory: $PUBLISH_DIR"
