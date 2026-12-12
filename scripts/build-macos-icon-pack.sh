#!/usr/bin/env bash
set -euo pipefail

# Build the Omarchy macOS icon set by downloading the mapped icons and writing
# them in the format Omarchy's icon picker understands:
#
#   ~/.config/omarchy/icons/<set>/<icon-name>.svg   one file per Icon= value
#   ~/.config/omarchy/icons/<set>/preview.png        shown in the icon picker
#
# Omarchy does NOT use a normal XDG/GTK icon theme (no index.theme, no
# apps/256 or apps/512 sub-directories). A set is a flat directory of SVG
# files named after the Icon= line of each app's .desktop file. macosicons.com
# only serves rasters, so each PNG is embedded in a small SVG wrapper; Omarchy
# then symlinks those SVGs into ~/.local/share/icons/hicolor/scalable/apps.
#
# Usage:
#   ./scripts/build-macos-icon-pack.sh
#   FORCE=1 ./scripts/build-macos-icon-pack.sh          # redownload everything
#   SET_NAME=macos SET_DIR=/some/dir ./scripts/build-macos-icon-pack.sh
#   ACTIVATE=1 ./scripts/build-macos-icon-pack.sh        # also run `omarchy icons set`
#   ICON_SIZE=512 ./scripts/build-macos-icon-pack.sh     # larger embedded raster
#
# Mappings come from apps.list (bare macosicons.com id, page URL, or a search
# term). Name-search fallback needs API_KEY.

API_KEY="${API_KEY:-YOUR_API_KEY_HERE}"  # only needed for name-search fallback
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd -- "$SCRIPT_DIR/.." && pwd)"

SET_NAME="${SET_NAME:-macos}"
SET_DIR="${SET_DIR:-$HOME/.config/omarchy/icons/$SET_NAME}"
ICON_SIZE="${ICON_SIZE:-256}"
APPS_FILE="${APPS_FILE:-$REPO_DIR/apps.list}"

# Rasters are cached separately from the set, so rebuilding is cheap and the
# set directory holds only what Omarchy reads.
PNG_CACHE="${PNG_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/omarchy-macos-icons/png/$ICON_SIZE}"

# Icons downloaded by the old GTK-theme version of this script. Reused when a
# cached raster is missing, so existing downloads don't have to happen again.
LEGACY_PNG_DIR="$HOME/.local/share/icons/Omarchy-macOS/apps/256"

MANIFEST="$SET_DIR/.sources"
mkdir -p "$SET_DIR" "$PNG_CACHE"
touch "$MANIFEST"

if [[ ! -f "$APPS_FILE" ]]; then
  echo "Apps file not found: $APPS_FILE" >&2
  exit 1
fi

command -v base64 >/dev/null 2>&1 || { echo "base64 is required" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "python3 is required" >&2; exit 1; }

record_source() {
  local name="$1" src="$2" size="$3" tmp
  tmp=$(mktemp)
  awk -F'|' -v n="$name" '$1 != n' "$MANIFEST" > "$tmp" 2>/dev/null || true
  printf '%s|%s|%s\n' "$name" "$src" "$size" >> "$tmp"
  mv "$tmp" "$MANIFEST"
}

get_recorded_source() {
  local name="$1"
  awk -F'|' -v n="$name" '$1 == n {s=$2} END {print s}' "$MANIFEST" 2>/dev/null || true
}

get_recorded_size() {
  local name="$1"
  awk -F'|' -v n="$name" '$1 == n {s=$3} END {print s}' "$MANIFEST" 2>/dev/null || true
}

resolve_icon_urls() {
  # Prints two lines: <png_url> and <icns_url> (either may be empty).
  local ref="$1"
  if [[ "$ref" == *.png ]]; then
    printf '%s\n%s\n' "$ref" ""
    return 0
  fi
  if [[ "$ref" == *.icns ]]; then
    printf '%s\n%s\n' "" "$ref"
    return 0
  fi

  # macosicons.com page URL or bare icon id -> scrape the page for image URLs
  local page_url="$ref"
  if [[ "$ref" != http*://* ]]; then
    page_url="https://macosicons.com/?icon=${ref}"
  fi

  local html png_url icns_url
  html=$(curl -sL "$page_url") || return 1
  png_url=$(printf '%s' "$html" | grep -oE 'https://[^" ]+lowResPng[^" ]+\.png' | head -n 1 || true)
  if [[ -z "$png_url" ]]; then
    png_url=$(printf '%s' "$html" | grep -oE 'https://[^" ]+low_res[^" ]+\.png' | head -n 1 || true)
  fi
  if [[ -z "$png_url" ]]; then
    png_url=$(printf '%s' "$html" | grep -oE 'https://s3-new\.macosicons\.com/[^" ]+\.png' | head -n 1 || true)
  fi
  icns_url=$(printf '%s' "$html" | grep -oE 'https://[^" ]+\.icns' | head -n 1 || true)
  printf '%s\n%s\n' "$png_url" "$icns_url"
}

extract_largest_png_from_icns() {
  # Extract the largest embedded PNG from an .icns file. Prints nominal size.
  local icns_path="$1" out_png="$2"
  python3 - "$icns_path" "$out_png" <<'PY'
import struct, sys
icns_path, out_png = sys.argv[1], sys.argv[2]
data = open(icns_path, 'rb').read()
size_map = {
    'icp4':16,'icp5':32,'icp6':64,'ic07':128,'ic08':256,'ic09':512,'ic10':1024,
    'ic11':32,'ic12':64,'ic13':256,'ic14':512,
    'ic04':16,'ic05':32,'icsb':18,'icsB':36,
}
best = None; bestsz = -1
pos = 8
while pos + 8 <= len(data):
    t = data[pos:pos+4].decode('latin1', 'ignore')
    size = struct.unpack('>I', data[pos+4:pos+8])[0]
    if size < 8:
        break
    payload = data[pos+8:pos+size]
    nominal = size_map.get(t, 0)
    if payload[:8] == b'\x89PNG\r\n\x1a\n' and nominal > bestsz:
        best = payload; bestsz = nominal
    pos += size
if not best:
    sys.exit(2)
open(out_png, 'wb').write(best)
print(bestsz)
PY
}

resize_png() {
  # Fit a raster into ICON_SIZE x ICON_SIZE without cropping, keeping alpha.
  local in_png="$1" out_png="$2"
  if command -v magick >/dev/null 2>&1; then
    magick "$in_png" -resize "${ICON_SIZE}x${ICON_SIZE}" -gravity center \
      -background none -extent "${ICON_SIZE}x${ICON_SIZE}" PNG32:"$out_png" 2>/dev/null && return 0
  elif command -v convert >/dev/null 2>&1; then
    convert "$in_png" -resize "${ICON_SIZE}x${ICON_SIZE}" -gravity center \
      -background none -extent "${ICON_SIZE}x${ICON_SIZE}" PNG32:"$out_png" 2>/dev/null && return 0
  fi
  cp -f "$in_png" "$out_png"
}

wrap_png_as_svg() {
  # Embed a raster PNG in a square SVG. QtSvg (used by the Omarchy shell) and
  # librsvg (used by omarchy-icons-preview) both render a data: image.
  local in_png="$1" out_svg="$2" size="$3"
  python3 - "$in_png" "$out_svg" "$size" <<'PY'
import base64, sys
png_path, svg_path, size = sys.argv[1], sys.argv[2], sys.argv[3]
data = base64.b64encode(open(png_path, 'rb').read()).decode('ascii')
svg = (
    '<svg xmlns="http://www.w3.org/2000/svg" '
    'xmlns:xlink="http://www.w3.org/1999/xlink" '
    f'width="{size}" height="{size}" viewBox="0 0 {size} {size}">\n'
    f'  <image width="{size}" height="{size}" xlink:href="data:image/png;base64,{data}"/>\n'
    '</svg>\n'
)
open(svg_path, 'w', encoding='ascii').write(svg)
PY
}

make_preview() {
  # The picker shows preview.png when the set ships one. Use Omarchy's own
  # renderer so the sheet matches the set exactly; fall back to a montage.
  local set_dir="$1"
  if command -v omarchy-icons-preview >/dev/null 2>&1 &&
    omarchy-icons-preview "$set_dir" "$set_dir/preview.png" 2>/dev/null; then
    echo "Wrote preview -> $set_dir/preview.png"
    return 0
  fi
  if command -v magick >/dev/null 2>&1 && command -v rsvg-convert >/dev/null 2>&1; then
    local work
    work=$(mktemp -d)
    local -a thumbs=()
    for svg in "$set_dir"/*.svg; do
      [[ -f "$svg" ]] || continue
      if rsvg-convert -w 176 -h 176 "$svg" -o "$work/$(basename "${svg%.svg}").png" 2>/dev/null; then
        thumbs+=("$work/$(basename "${svg%.svg}").png")
      fi
    done
    if ((${#thumbs[@]})); then
      magick montage "${thumbs[@]}" -background '#1a1b26' -geometry +20+12 -tile 9x \
        "$work/preview.png" && magick "$work/preview.png" -resize '1960x1220>' \
        -gravity center -background '#1a1b26' -extent 2560x1440 "$set_dir/preview.png"
      echo "Wrote preview -> $set_dir/preview.png"
    fi
    rm -rf "$work"
    return 0
  fi
  echo "Preview skipped (install rsvg-convert and imagemagick, or omarchy-icons-preview)." >&2
}

while IFS='|' read -r icon_name query || [[ -n "${icon_name:-}" ]]; do
  [[ -z "${icon_name:-}" ]] && continue
  [[ "$icon_name" =~ ^[[:space:]]*# ]] && continue

  icon_name=$(printf '%s' "$icon_name" | xargs)
  query=$(printf '%s' "${query:-}" | xargs)
  [[ -z "$query" ]] && continue

  out_png="$PNG_CACHE/${icon_name}.png"
  out_svg="$SET_DIR/${icon_name}.svg"
  recorded=$(get_recorded_source "$icon_name")
  recorded_size=$(get_recorded_size "$icon_name")

  # The raster cache is keyed by icon name, so an edited mapping (a new icon id
  # for the same name) must invalidate it. Without this, the old artwork is
  # reused and the rebuilt SVG looks unchanged even though apps.list moved on.
  mapping_changed=0
  if [[ "$recorded" != "$query" || "$recorded_size" != "$ICON_SIZE" ]]; then
    mapping_changed=1
  fi

  if [[ -s "$out_svg" && "$mapping_changed" == "0" && "${FORCE:-0}" != "1" ]]; then
    echo "Skipping '${icon_name}.svg' (already built from $query)."
    continue
  fi

  # Reuse a legacy raster only while the mapping still points at the same
  # icon; after a mapping change it is older artwork and must be re-downloaded.
  if [[ ! -s "$out_png" && "$mapping_changed" == "0" ]]; then
    if [[ -s "$LEGACY_PNG_DIR/${icon_name}.png" ]]; then
      cp -f "$LEGACY_PNG_DIR/${icon_name}.png" "$out_png"
    fi
  fi

  if [[ ! -s "$out_png" || "$mapping_changed" == "1" || "${FORCE:-0}" == "1" ]]; then
    echo "Fetching '$query' -> ${icon_name}.svg..."

    png_url="" icns_url=""
    if [[ "$query" == http*://* || "$query" =~ ^[A-Za-z0-9_-]{8,12}$ ]]; then
      mapfile -t _urls < <(resolve_icon_urls "$query" || true)
      png_url="${_urls[0]:-}"
      icns_url="${_urls[1]:-}"
    else
      response=$(curl -s -X POST "https://api.macosicons.com/api/v1/search" \
        -H "x-api-key: $API_KEY" \
        -H "Content-Type: application/json" \
        -H "User-Agent: Mozilla/5.0" \
        -d "{\"query\": \"$query\", \"limit\": 1}")
      png_url=$(echo "$response" | jq -r '.hits[0].pngUrl // .hits[0].lowResPngUrl // empty')
      icns_url=$(echo "$response" | jq -r '.hits[0].icnsUrl // empty')
    fi

    if [[ -z "$png_url" && -z "$icns_url" ]]; then
      echo "  -> No icon found for '$query', skipping."
      continue
    fi

    ok=0
    if [[ -n "$icns_url" && "$icns_url" != "null" ]]; then
      tmp_icns=$(mktemp --suffix=.icns)
      curl -sL "$icns_url" -o "$tmp_icns"
      if extract_largest_png_from_icns "$tmp_icns" "$out_png" >/dev/null 2>&1; then
        ok=1
      else
        echo "  -> Could not extract PNG from .icns, falling back to PNG URL."
      fi
      rm -f "$tmp_icns"
    fi
    if [[ "$ok" != "1" && -n "$png_url" && "$png_url" != "null" ]]; then
      curl -sL "$png_url" -o "$out_png"
      [[ -s "$out_png" ]] && ok=1
    fi
    if [[ "$ok" != "1" ]]; then
      echo "  -> Failed to download '$query', skipping."
      continue
    fi
  fi

  [[ -s "$out_png" ]] || continue
  resize_png "$out_png" "$PNG_CACHE/.${icon_name}.sized.png"
  mv -f "$PNG_CACHE/.${icon_name}.sized.png" "$out_png"
  wrap_png_as_svg "$out_png" "$out_svg" "$ICON_SIZE"
  record_source "$icon_name" "$query" "$ICON_SIZE"
done <"$APPS_FILE"

make_preview "$SET_DIR"

echo "Icon set built at $SET_DIR"
echo "Files: $(find "$SET_DIR" -maxdepth 1 -name '*.svg' | wc -l) icons"

if [[ "${ACTIVATE:-0}" == "1" ]]; then
  omarchy icons set "$SET_NAME"
else
  echo
  echo "Activate with:"
  echo "  omarchy icons set $SET_NAME"
fi
