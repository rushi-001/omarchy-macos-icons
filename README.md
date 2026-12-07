# Omarchy macOS Icons

A small macOS-style icon overlay theme for Omarchy/Linux.

- `apps.list` — mapping of app `Icon=` names to macosicons.com icon IDs (edit this)
- `index.theme` — icon theme metadata
- `scripts/build-macos-icon-pack.sh` — installs `index.theme` into `~/.local/share/icons/Omarchy-macOS/` and downloads the mapped icons into `apps/256/`

## Usage

```bash
./scripts/build-macos-icon-pack.sh
```

Re-download even if already mapped:

```bash
FORCE=1 ./scripts/build-macos-icon-pack.sh
```

Then activate:

```bash
gsettings set org.gnome.desktop.interface icon-theme "Omarchy-macOS"
omarchy restart shell
```
