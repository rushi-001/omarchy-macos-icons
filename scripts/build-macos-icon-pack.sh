#!/usr/bin/env bash
set -euo pipefail

# Build the Omarchy-macOS icon pack by downloading mapped icons into the theme dir.
# Mappings come from apps.list (separate file, easy to manage).
# Usage:
#   ./scripts/build-macos-icon-pack.sh            # build using the repo's apps.list/index.theme
#   FORCE=1 ./scripts/build-macos-icon-pack.sh    # redownload even if already mapped
#   APPS_FILE=/path/to/apps.list ./scripts/build-macos-icon-pack.sh

API_KEY="${API_KEY:-YOUR_API_KEY_HERE}"  # only needed for name-search fallback, not for ID/URL mappings
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"

THEME_NAME="Omarchy-macOS"
THEME_DIR="${THEME_DIR:-$HOME/.local/share/icons/$THEME_NAME}"
ICON_OUT="$THEME_DIR/apps/256"
APPS_FILE="${APPS_FILE:-$REPO_DIR/apps.list}"

MANIFEST="$ICON_OUT/.sources"
mkdir -p "$ICON_OUT"
touch "$MANIFEST"

# Install only what the icon theme actually needs into the theme dir (index.theme).
# apps.list stays in the repo (build config, not needed by the icon theme).
mkdir -p "$THEME_DIR"
if [[ -f "$REPO_DIR/index.theme" ]]; then
  cp -f "$REPO_DIR/index.theme" "$THEME_DIR/index.theme"
  echo "Installed index.theme -> $THEME_DIR/index.theme"
fi

# Read mappings from the repo apps.list (or APPS_FILE override)
APPS_FILE="${APPS_FILE:-$REPO_DIR/apps.list}"
if [[ ! -f "$APPS_FILE" ]]; then
  echo "Apps file not found: $APPS_FILE" >&2
  exit 1
fi

record_source() {
  local name="$1" src="$2" tmp
  tmp=$(mktemp)
  # remove any previous entry for this icon, then append the current one
  awk -F'|' -v n="$name" '$1 != n' "$MANIFEST" > "$tmp" 2>/dev/null || true
  printf '%s|%s\n' "$name" "$src" >> "$tmp"
  mv "$tmp" "$MANIFEST"
}

get_recorded_source() {
  local name="$1"
  awk -F'|' -v n="$name" '$1 == n {s=$2} END {print s}' "$MANIFEST" 2>/dev/null || true
}

resolve_icon_url() {
  local ref="$1"
  # Direct image URL
  if [[ "$ref" == *.png || "$ref" == *.icns ]]; then
    printf '%s\n' "$ref"
    return 0
  fi

  # macosicons.com page URL or bare icon id -> scrape the icon page for the image URL
  local page_url="$ref"
  if [[ "$ref" != http*://* ]]; then
    # treat as bare icon id
    page_url="https://macosicons.com/?icon=${ref}"
  fi

  local html
  html=$(curl -sL "$page_url") || return 1
  # Prefer a PNG (high/low res); fall back to icns
  local url
  url=$(printf '%s' "$html" | grep -oE 'https://[^" ]+lowResPng[^" ]+\.png' | head -n 1 || true)
  if [[ -z "$url" ]]; then
    url=$(printf '%s' "$html" | grep -oE 'https://[^" ]+low_res[^" ]+\.png' | head -n 1 || true)
  fi
  if [[ -z "$url" ]]; then
    url=$(printf '%s' "$html" | grep -oE 'https://s3-new\.macosicons\.com/[^" ]+\.png' | head -n 1 || true)
  fi
  if [[ -z "$url" ]]; then
    url=$(printf '%s' "$html" | grep -oE 'https://[^" ]+\.icns' | head -n 1 || true)
  fi
  [[ -n "$url" ]] && printf '%s\n' "$url"
}

while IFS='|' read -r icon_name query || [[ -n "${icon_name:-}" ]]; do
  # Skip blanks and comments
  [[ -z "${icon_name:-}" ]] && continue
  [[ "$icon_name" =~ ^[[:space:]]*# ]] && continue

  # Trim whitespace
  icon_name=$(printf '%s' "$icon_name" | xargs)
  query=$(printf '%s' "${query:-}" | xargs)
  [[ -z "$query" ]] && continue

  out_png="$ICON_OUT/${icon_name}.png"
  recorded=$(get_recorded_source "$icon_name")
  if [[ -s "$out_png" && "$recorded" == "$query" && "${FORCE:-0}" != "1" ]]; then
    echo "Skipping '${icon_name}.png' (already mapped to $query)."
    continue
  fi
  echo "Fetching '$query' -> ${icon_name}.png..."

  png_url=""
  # If the mapping value is a URL or a bare macosicons id, resolve it directly (exact icon).
  # Otherwise fall back to API search by name.
  if [[ "$query" == http*://* || "$query" =~ ^[A-Za-z0-9_-]{8,12}$ ]]; then
    png_url=$(resolve_icon_url "$query" || true)
  else
    response=$(curl -s -X POST "https://api.macosicons.com/api/v1/search" \
      -H "x-api-key: $API_KEY" \
      -H "Content-Type: application/json" \
      -H "User-Agent: Mozilla/5.0" \
      -d "{\"query\": \"$query\", \"limit\": 1}")
    png_url=$(echo "$response" | jq -r '.hits[0].pngUrl // .hits[0].lowResPngUrl // .hits[0].icnsUrl // empty')
  fi

  if [[ -z "$png_url" || "$png_url" == "null" ]]; then
    echo "  -> No icon found for '$query', skipping."
    continue
  fi

  ok=0
  if [[ "$png_url" == *.icns ]]; then
    if ! command -v icns2png >/dev/null 2>&1; then
      echo "  -> Got .icns but icns2png is missing (install: sudo pacman -S --needed libicns), skipping."
      continue
    fi
    tmp_icns="/tmp/${icon_name}.icns"
    curl -sL "$png_url" -o "$tmp_icns"
    icns2png -x -o "$ICON_OUT" "$tmp_icns" >/dev/null 2>&1 || true
    extracted=$(ls -S "$ICON_OUT"/"${icon_name}"*.png 2>/dev/null | head -n 1 || true)
    if [[ -n "$extracted" && "$extracted" != "$out_png" ]]; then
      mv -f "$extracted" "$out_png"
    fi
    rm -f "$tmp_icns"
    [[ -s "$out_png" ]] && ok=1
  else
    curl -sL "$png_url" -o "$out_png"
    [[ -s "$out_png" ]] && ok=1
  fi

  if [[ "$ok" == "1" ]]; then
    record_source "$icon_name" "$query"
  else
    echo "  -> Failed to download/convert '$query', skipping."
  fi
done < "$APPS_FILE"

gtk-update-icon-cache -f -t "$THEME_DIR"
echo "Icon pack built at $THEME_DIR"
