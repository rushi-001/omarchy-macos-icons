# Omarchy macOS Icons

A macOS-style icon **set** for [Omarchy](https://omarchy.org). It plugs into
Omarchy's own icon switcher (`omarchy icons …`), not the old GTK/XDG icon-theme
mechanism.

![preview](preview.png)

## How Omarchy icon sets work

Omarchy does not read a normal XDG theme (`index.theme`, `apps/256`, `apps/512`,
`gsettings set … icon-theme`). An icon set is a **flat directory** with one
file per app, named exactly after the `Icon=` value in the app's `.desktop` file:

```
~/.config/omarchy/icons/<set>/
  google-chrome.svg      # shown as-is
  firefox.svg.tpl        # drawn in the current theme's colors
  preview.png            # shown in the icon picker (optional)
```

- `<name>.svg` is used as-is.
- `<name>.svg.tpl` is a template drawn in the current theme's colors with
  `{{ icon_main }}`, `{{ icon_mark }}`, `{{ icon_paper }}`, `{{ icon_body }}`,
  `{{ icon_edge }}`, `{{ icon_ink }}`, `{{ icon_shadow }}`, `{{ icon_red }}` and
  `{{ icon_orange }}`.
- When a set is activated, Omarchy symlinks its icons into
  `~/.local/share/icons/hicolor/scalable/apps/` and the shell reloads them.
- Icons missing from the set fall back to the app's own icon (or, when named
  after a built-in set such as `papercraft`, to that set's icon).

macosicons.com only serves rasters, so this pack wraps each PNG in a small SVG
(`<image>` with a `data:` URI). Both QtSvg (the Omarchy shell) and librsvg
(`omarchy-icons-preview`) render these correctly. Because they are plain
`.svg`, they are **static**: they keep the macOS look and do not recolor with
the theme. Only vector `.svg.tpl` drawings can do that.

## Build

```bash
./scripts/build-macos-icon-pack.sh
```

This downloads the icons listed in `apps.list` and writes the set to
`~/.config/omarchy/icons/macos/` (102 icons), plus `preview.png`.

Then activate it:

```bash
omarchy icons set macos
omarchy icons list          # see all sets
omarchy icons current       # show the active one
```

Or build and activate in one step:

```bash
ACTIVATE=1 ./scripts/build-macos-icon-pack.sh
```

Useful options:

```bash
FORCE=1 ./scripts/build-macos-icon-pack.sh        # redownload everything
ICON_SIZE=512 ./scripts/build-macos-icon-pack.sh  # bigger embedded raster (~35 MB)
SET_NAME=macs ./scripts/build-macos-icon-pack.sh  # different set name
SET_DIR=/some/dir ./scripts/build-macos-icon-pack.sh
APPS_FILE=/path/to/apps.list ./scripts/build-macos-icon-pack.sh
```

### Requirements

`bash`, `python3`, `curl`, ImageMagick (`magick`), and `rsvg-convert` for the
preview. The name-search fallback in `apps.list` additionally needs `jq` and a
macosicons.com `API_KEY`.

## Overlay only some icons on Omarchy's default set

If you want the macOS icons to replace only the apps you mapped while the rest
keep Omarchy's default look, install the set under the built-in `papercraft`
name. User icons are laid over the built-in ones icon by icon:

```bash
SET_NAME=papercraft ./scripts/build-macos-icon-pack.sh
omarchy icons set papercraft
```

## Publish it / install on another machine

`omarchy icons install <git-url>` clones a repo and treats its **root** as the
set, so the `.svg` files must be at the root. Build them straight into the repo,
then commit and push:

```bash
SET_DIR="$PWD" ./scripts/build-macos-icon-pack.sh
git add '*.svg' preview.png .sources
git commit -m "Build macOS icon set"
git push
```

On another Omarchy machine:

```bash
omarchy icons install https://github.com/<you>/omarchy-macos-icons.git
# -> installs as the set "macos" and activates it
omarchy icons update     # later, fetch changes
omarchy icons remove macos
```

`omarchy-icons-install` derives the set name from the repo name, strips a
leading `omarchy-` and a trailing `-icons`, so `omarchy-macos-icons` becomes
`macos`.

## Troubleshooting: icons don't change

Omarchy draws the set into `~/.local/state/omarchy/current/icons/` and links it
into `~/.local/share/icons/hicolor/`. The files on disk can be correct while a
running app still shows the old artwork, because icon lookups are cached.

```bash
omarchy icons set macos        # re-draw and bump icons.revision
omarchy restart shell          # clear the shell's in-process icon cache
```

If you came from the old GTK-theme version of this repo, the system icon theme
may still be `Omarchy-macOS`, which serves stale PNGs to GTK apps. Omarchy's
default is `Adwaita`, and its icon set is resolved through `hicolor` anyway, so
reset it and move the old theme out of the search path:

```bash
gsettings set org.gnome.desktop.interface icon-theme Adwaita
mv ~/.local/share/icons/Omarchy-macOS ~/.local/share/icons-Omarchy-macOS.backup
gtk-update-icon-cache -f -t ~/.local/share/icons/hicolor
omarchy restart shell
```

Also remember: a set only has icons for the apps that are installed. If an app
(e.g. FileZilla, MongoDB Compass, pgAdmin, MySQL Workbench) isn't installed, its
icon won't appear anywhere. If an app is installed but still uses its own icon,
the `Icon=` value in its `.desktop` file is not one of the names mapped in
`apps.list` — add that exact name and rebuild.

## Editing the mappings

`apps.list` maps an app's `Icon=` value to a macosicons.com icon id, page URL,
or search term:

```
# icon_name|source
google-chrome|aktylJTLQl
firefox|https://macosicons.com/#/icon/abc123
some-app|Some App Name        # needs API_KEY
```

Changing the source for a name automatically invalidates that icon's cached
raster and re-downloads it, so a normal rebuild is enough:

```bash
./scripts/build-macos-icon-pack.sh
omarchy icons set macos
```

`FORCE=1` is only needed to re-download artwork whose mapping did **not** change.
Then re-activate with `omarchy icons set macos`. If an app still shows the old
art, restart the shell (`omarchy restart shell`) to clear its in-memory cache.
