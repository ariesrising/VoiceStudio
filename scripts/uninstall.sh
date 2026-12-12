#!/usr/bin/env bash
#
# VoiceStudio — clean uninstaller (macOS + Linux).
#
# Finds every folder VoiceStudio wrote (app data, the managed Python env, config,
# logs) and — separately, because it's a SHARED cache — the Hugging Face model
# cache, prints each with its size, and removes them. Dry-run by default: it
# prints what it WOULD delete and stops, so you always see the plan first.
#
#   scripts/uninstall.sh            # dry-run: list targets + sizes, delete nothing
#   scripts/uninstall.sh --yes      # delete the VoiceStudio data/env/config/logs
#   scripts/uninstall.sh --yes --models   # also delete the shared HF model cache
#
# Honors custom locations via the same env vars the app reads:
#   OMNIVOICE_DATA_DIR, OMNIVOICE_CACHE_DIR, HF_HOME, HF_HUB_CACHE
# Export the ones you set for VoiceStudio before running, and it targets those.
#
# Covers the Electron desktop app (its VoiceStudio app folder: managed Python
# runtime, window state, logs, updater cache) and the folders a final Tauri
# install left behind (com.debpalash.omnivoice-studio).
#
# Without --app it never deletes the app binary itself (that's a per-platform
# step — see docs/install/uninstall.md), and it never touches anything outside
# the paths it lists. Mirrors backend/core/config.py and
# electron/src/main/backend.ts.
set -euo pipefail

APPLY=0
INCLUDE_MODELS=0
REMOVE_APP=0
for arg in "$@"; do
  case "$arg" in
    --yes|-y) APPLY=1 ;;
    --models) INCLUDE_MODELS=1 ;;
    --app) REMOVE_APP=1 ;;
    -h|--help)
      grep '^#' "$0" | sed 's/^# \{0,1\}//' | sed '1d'
      exit 0 ;;
    *) echo "unknown option: $arg (try --help)" >&2; exit 2 ;;
  esac
done

# Final Tauri installs used this identifier for their config + Python env.
LEGACY_IDENTIFIER="com.debpalash.omnivoice-studio"
# Electron app folder (app.getPath('userData'); electron/src/main/app-identity.ts)
# and electron-updater's download cache (package name + "-updater").
ELECTRON_APP_NAME="VoiceStudio"
ELECTRON_UPDATER_CACHE="voicestudio-electron-updater"
OS="$(uname -s)"

# ── Resolve platform default paths (mirrors the app) ────────────────────────
data_default=""
electron_user_data=""
legacy_config=()
logs_extra=()
models_default=""
case "$OS" in
  Darwin)
    data_default="$HOME/Library/Application Support/OmniVoice"
    electron_user_data="$HOME/Library/Application Support/$ELECTRON_APP_NAME"
    legacy_config=("$HOME/Library/Application Support/$LEGACY_IDENTIFIER")
    logs_extra=(
      "$HOME/Library/Logs/$ELECTRON_APP_NAME"
      "$HOME/Library/Caches/$ELECTRON_UPDATER_CACHE"
      "$HOME/Library/Logs/OmniVoice"
      "$HOME/Library/Logs/$LEGACY_IDENTIFIER"
    )
    models_default="$HOME/.cache/huggingface"
    ;;
  Linux)
    data_default="$HOME/.omnivoice"
    # Electron keeps its logs inside the app folder on Linux.
    electron_user_data="${XDG_CONFIG_HOME:-$HOME/.config}/$ELECTRON_APP_NAME"
    legacy_config=(
      "${XDG_DATA_HOME:-$HOME/.local/share}/$LEGACY_IDENTIFIER"
      "${XDG_CONFIG_HOME:-$HOME/.config}/$LEGACY_IDENTIFIER"
    )
    # Final Tauri installs wrote backend logs outside the app-data dir.
    logs_extra=(
      "${XDG_CACHE_HOME:-$HOME/.cache}/$ELECTRON_UPDATER_CACHE"
      "${XDG_STATE_HOME:-$HOME/.local/state}/VoiceStudio"
    )
    models_default="$HOME/.cache/huggingface"
    ;;
  *)
    echo "This script supports macOS and Linux. On Windows use scripts/uninstall.ps1." >&2
    exit 1 ;;
esac

# ── Apply env overrides the app honors ──────────────────────────────────────
DATA_DIR="${OMNIVOICE_DATA_DIR:-$data_default}"
# Model cache precedence matches the app: OMNIVOICE_CACHE_DIR → HF_HOME → HF_HUB_CACHE → default.
MODELS_DIR="${OMNIVOICE_CACHE_DIR:-${HF_HOME:-${HF_HUB_CACHE:-$models_default}}}"
# Durable per-user env file — backend/core/user_env.py, same path on every OS.
# It persists OMNIVOICE_CACHE_DIR (and can hold HF_TOKEN); leaving it behind
# silently redirected a fresh reinstall's model cache to the old location.
USER_ENV_DIR="$HOME/.config/omnivoice"

# A custom runtime location the Electron app created (and therefore owns) is
# recorded in runtime-location.json. Only an owned, absolute folder named
# VoiceStudio that holds the app's project is removed — the same rule the
# in-app uninstall applies; a reused Tauri environment is recorded unowned and
# kept. The file must be exactly the object the app writes
# ({"root": "...", "owned": true}); anything else is ignored, so a damaged or
# hand-edited file can never point the deletion at another folder.
electron_owned_runtime() {
  local file="$electron_user_data/runtime-location.json" content root
  [ -f "$file" ] || return 0
  content=$(tr -d '\r\n' < "$file")
  root=$(printf '%s' "$content" | sed -n 's/^[[:space:]]*{[[:space:]]*"root"[[:space:]]*:[[:space:]]*"\([^"\\]*\)"[[:space:]]*,[[:space:]]*"owned"[[:space:]]*:[[:space:]]*true[[:space:]]*}[[:space:]]*$/\1/p')
  case "$root" in /*) ;; *) return 0 ;; esac
  [ "$root" = "$electron_user_data/runtime" ] && return 0
  [ "$(basename "$root" | tr '[:upper:]' '[:lower:]')" = "voicestudio" ] || return 0
  [ -d "$root/project" ] || return 0
  printf '%s\n' "$root"
}
ELECTRON_RUNTIME="$(electron_owned_runtime)"

# ── Collect existing targets ────────────────────────────────────────────────
app_targets=()

# ── Optional: the prebuilt app installed by `curl … | sh` (default mode) ────
if [ "$REMOVE_APP" -eq 1 ]; then
  command_path="$HOME/.local/bin/voicestudio"
  if [ -L "$command_path" ]; then
    command_target="$(readlink "$command_path")"
    case "$command_target" in
      "$HOME/.local/bin/VoiceStudio"|"/Applications/VoiceStudio.app/Contents/Resources/cli/voicestudio"|"$HOME/Applications/VoiceStudio.app/Contents/Resources/cli/voicestudio")
        app_targets+=("$command_path") ;;
    esac
  fi
  case "$OS" in
    Darwin)
      for app_dir in "/Applications/VoiceStudio.app" "$HOME/Applications/VoiceStudio.app"; do
        [ -e "$app_dir" ] && app_targets+=("$app_dir")
      done
      ;;
    Linux)
      [ -e "$HOME/.local/bin/VoiceStudio" ] && app_targets+=("$HOME/.local/bin/VoiceStudio")
      ;;
  esac
fi

[ -e "$DATA_DIR" ] && app_targets+=("$DATA_DIR")
[ -e "$electron_user_data" ] && app_targets+=("$electron_user_data")
[ -n "$ELECTRON_RUNTIME" ] && [ -e "$ELECTRON_RUNTIME" ] && app_targets+=("$ELECTRON_RUNTIME")
for d in "${legacy_config[@]}"; do [ -e "$d" ] && app_targets+=("$d"); done
[ -e "$USER_ENV_DIR" ] && app_targets+=("$USER_ENV_DIR")
for d in "${logs_extra[@]:-}"; do [ -n "$d" ] && [ -e "$d" ] && app_targets+=("$d"); done

human_size() { du -sh "$1" 2>/dev/null | cut -f1 || echo "?"; }

echo "VoiceStudio uninstaller ($OS)"
echo "----------------------------------"
if [ "${#app_targets[@]}" -eq 0 ]; then
  echo "No VoiceStudio app data / env / config folders found at the default or"
  echo "env-configured locations. Nothing to remove."
else
  echo "App data, managed Python env, config, and logs:"
  for t in "${app_targets[@]}"; do printf "  %-6s %s\n" "$(human_size "$t")" "$t"; done
fi

models_present=0
if [ -e "$MODELS_DIR" ]; then
  models_present=1
  echo
  echo "Model cache (Hugging Face weights — SHARED with other HF tools):"
  printf "  %-6s %s\n" "$(human_size "$MODELS_DIR")" "$MODELS_DIR"
  echo "  ↳ pass --models to include this (it may hold models from OTHER apps too)."
fi

echo
if [ "$APPLY" -ne 1 ]; then
  echo "DRY RUN — nothing deleted. Re-run with --yes to remove the listed folders"
  [ "$models_present" -eq 1 ] && echo "         (add --models to also remove the shared model cache)."
  [ "$REMOVE_APP" -ne 1 ] && echo "         (add --app to also remove the prebuilt app binary)."
  echo "See docs/install/uninstall.md to also remove the app binary itself."
  exit 0
fi

# (The upstream opt-in Supermetry uninstall ping has been removed: nothing is sent.)

# ── Delete ──────────────────────────────────────────────────────────────────
# Resolve through symlinks when the path exists, so the guard sees what a trailing
# slash would have let `rm -rf` follow. Two shell details matter here: CDPATH is
# cleared because `cd` otherwise echoes the directory it picked, and a relative
# operand is prefixed with ./ because `cd -` visits OLDPWD instead of a directory
# named "-". A path that does not exist resolves to itself.
resolve_delete_target() {
  local path="$1" operand
  if [ -n "$path" ] && [ -d "$path" ]; then
    case "$path" in
      /*) operand="$path" ;;
      *) operand="./$path" ;;
    esac
    (unset CDPATH && cd -P -- "$operand" 2>/dev/null && pwd -P) || printf '%s\n' "$path"
  else
    printf '%s\n' "$path"
  fi
}

# An override can name any folder (OMNIVOICE_DATA_DIR=$HOME is enough), so every
# deletion target is checked first. These shapes are never a VoiceStudio folder:
# the filesystem root, the home directory, and any parent of home — removing
# /home, /Users or "$HOME/.." takes unrelated data with it.
#
# Home is resolved once, before the first deletion, because a deleted app folder can
# hold the symlink that named it; resolving it per call would compare the remaining
# targets against a link that no longer exists.
RESOLVED_HOME=$(resolve_delete_target "${HOME:-}")

# A target that carries a line break cannot be compared faithfully: command
# substitution drops trailing newlines, so the path that is checked and the path
# that is removed could differ. No supported data location contains one.
has_line_break() {
  [ "$(printf '%s' "$1" | tr -d '\n\r')" != "$1" ]
}

is_unsafe_delete_root() {
  local target home="$RESOLVED_HOME"
  target=$(resolve_delete_target "$1")
  [ -z "$target" ] && return 0
  # The filesystem root under any alias ("/usr/..", "/.") — its pattern below
  # would be "//*", which matches nothing.
  [ "$target" = "/" ] && return 0
  [ -z "$home" ] && return 1
  [ "$target" = "$home" ] && return 0
  case "$home/" in "$target"/*) return 0 ;; esac
  return 1
}

# A trailing slash changes what `rm -rf` does with a symlinked folder: "dir/"
# recurses into the link target while "dir" removes only the link. The strip runs
# in place on the variable, never through command substitution, which would also
# drop a trailing newline and delete a different directory than the one named.
deleted=0
for t in "${app_targets[@]:-}"; do
  [ -z "$t" ] && continue
  while [ "${t%/}" != "$t" ]; do t="${t%/}"; done
  if has_line_break "$t"; then
    echo "Refusing to remove $t — the path contains a line break, which cannot be checked safely." >&2
    continue
  fi
  if is_unsafe_delete_root "$t"; then
    echo "Refusing to remove $t — that is the home directory, a parent of it, or the filesystem root, not a VoiceStudio folder." >&2
    continue
  fi
  echo "Removing $t"
  rm -rf -- "$t" && deleted=$((deleted + 1))
done
if [ "$INCLUDE_MODELS" -eq 1 ] && [ "$models_present" -eq 1 ]; then
  while [ "${MODELS_DIR%/}" != "$MODELS_DIR" ]; do MODELS_DIR="${MODELS_DIR%/}"; done
  if has_line_break "$MODELS_DIR"; then
    echo "Refusing to remove $MODELS_DIR — the path contains a line break, which cannot be checked safely." >&2
  elif is_unsafe_delete_root "$MODELS_DIR"; then
    echo "Refusing to remove $MODELS_DIR — that is the home directory, a parent of it, or the filesystem root, not a model cache." >&2
  else
    echo "Removing $MODELS_DIR"
    rm -rf -- "$MODELS_DIR" && deleted=$((deleted + 1))
  fi
elif [ "$models_present" -eq 1 ]; then
  echo "Kept model cache ($MODELS_DIR) — re-run with --models to remove it."
fi

echo
echo "Done — removed $deleted folder(s)."
echo "To remove the app itself, see docs/install/uninstall.md (drag to Trash /"
echo "Add-or-remove-programs / delete the .AppImage)."
