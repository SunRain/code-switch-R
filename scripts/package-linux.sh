#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

APP_NAME="${APP_NAME:-CodeSwitch}"
BIN_DIR="${BIN_DIR:-bin}"
APP_BINARY="$ROOT_DIR/$BIN_DIR/$APP_NAME"
ICON="$ROOT_DIR/build/appicon.png"
DESKTOP_FILE="$ROOT_DIR/build/linux/$APP_NAME.desktop"
APPIMAGE_DIR="$ROOT_DIR/build/linux/appimage"
BUILD_DIR="$APPIMAGE_DIR/build"
OUTPUT_DIR="$ROOT_DIR/$BIN_DIR"
LINUXDEPLOY_ICON="$BUILD_DIR/appicon.png"

run_task() {
  local go_path

  go_path="$(go env GOPATH 2>/dev/null || true)"
  if [ -n "$go_path" ]; then
    env PATH="$go_path/bin:$PATH" wails3 task "$@"
    return
  fi

  wails3 task "$@"
}

normalise_name() {
  printf '%s' "$1" | tr '[:upper:] ' '[:lower:]-'
}

detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) printf 'x86_64' ;;
    aarch64|arm64) printf 'aarch64' ;;
    *)
      printf 'Unsupported Linux architecture: %s\n' "$(uname -m)" >&2
      return 1
      ;;
  esac
}

safe_remove_appdir() {
  local app_dir="$1"
  case "$app_dir" in
    "$BUILD_DIR"/*.AppDir) rm -rf "$app_dir" ;;
    *)
      printf 'Refusing to remove unexpected AppDir path: %s\n' "$app_dir" >&2
      return 1
      ;;
  esac
}

safe_remove_extracted_tooling() {
  local extracted_dir="$1"
  case "$extracted_dir" in
    "$BUILD_DIR"/squashfs-root) rm -rf "$extracted_dir" ;;
    *)
      printf 'Refusing to remove unexpected extracted tooling path: %s\n' "$extracted_dir" >&2
      return 1
      ;;
  esac
}

download_file() {
  local url="$1"
  local target="$2"
  local validator="${3:-}"
  local temporary="${target}.download"

  if command -v curl >/dev/null 2>&1; then
    if ! curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 --continue-at - "$url" -o "$temporary"; then
      printf 'Failed to download %s\n' "$url" >&2
      return 1
    fi
  elif command -v wget >/dev/null 2>&1; then
    if ! wget -q --continue -O "$temporary" "$url"; then
      printf 'Failed to download %s\n' "$url" >&2
      return 1
    fi
  else
    printf 'curl or wget is required to download %s\n' "$url" >&2
    return 1
  fi

  chmod 0755 "$temporary"
  if [ -n "$validator" ] && ! "$validator" "$temporary"; then
    printf 'Downloaded file failed its integrity check: %s\n' "$target" >&2
    : > "$temporary"
    return 1
  fi

  mv -f "$temporary" "$target"
}

download_if_missing() {
  local url="$1"
  local target="$2"

  if [ -s "$target" ]; then
    chmod 0755 "$target"
    return
  fi

  download_file "$url" "$target"
}

appimage_is_valid() {
  local image="$1"

  [ -x "$image" ] && python3 - "$image" <<'PY'
import subprocess
import sys

result = subprocess.run(
    [sys.argv[1], "--appimage-offset"],
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
    check=False,
)
raise SystemExit(result.returncode)
PY
}

download_appimage() {
  local url="$1"
  local target="$2"

  if appimage_is_valid "$target"; then
    return
  fi

  if [ -e "$target" ]; then
    printf 'Cached AppImage is invalid, downloading a fresh copy: %s\n' "$target" >&2
  fi

  download_file "$url" "$target" appimage_is_valid
}

detect_webkit_helper_dir() {
  local binary="$1"
  local line
  local library_name
  local library_path
  local helper_dir

  while IFS= read -r line; do
    if [[ "$line" =~ (libwebkit2?gtk-[0-9.]+\.so[^[:space:]]*)[[:space:]]*=\>[[:space:]]*([^[:space:]]+) ]]; then
      library_name="${BASH_REMATCH[1]%%.so*}"
      library_path="${BASH_REMATCH[2]}"
      helper_dir="$(dirname "$library_path")/${library_name#lib}"
      if [ -d "$helper_dir" ]; then
        printf '%s' "$helper_dir"
        return
      fi
    fi
  done < <(ldd "$binary")

  printf 'Unable to determine the WebKit helper directory from %s\n' "$binary" >&2
  return 1
}

copy_webkit_helpers() {
  local binary="$1"
  local app_dir="$2"
  local found_count=0
  local helper_dir

  helper_dir="$(detect_webkit_helper_dir "$binary")"

  while IFS= read -r -d '' file; do
    local relative="${file#/}"
    local target_dir="$app_dir/$(dirname "$relative")"
    mkdir -p "$target_dir"
    cp -a "$file" "$target_dir/"
    found_count=$((found_count + 1))
  done < <(find "$helper_dir" -type f \( -name "WebKitWebProcess" -o -name "WebKitNetworkProcess" -o -name "libwebkit2gtkinjectedbundle.so" \) -print0)

  if [ "$found_count" -eq 0 ]; then
    printf 'No WebKit helper files were found under %s\n' "$helper_dir" >&2
    return 1
  fi
}

patch_gtk_plugin() {
  local plugin="$1"

  python3 - "$plugin" <<'PY'
from pathlib import Path
import sys

plugin = Path(sys.argv[1])
text = plugin.read_text(encoding="utf-8")

old = 'done < <(find "$directory" \\( -type l -o -type f \\) -name "$library" -print0)'
new = 'done < <(find "$directory" -maxdepth 1 \\( -type l -o -type f \\) -name "$library" -print0)'

if old not in text:
    raise SystemExit(f"Expected linuxdeploy GTK plugin find pattern not found in {plugin}")

plugin.write_text(text.replace(old, new), encoding="utf-8")
PY

  chmod 0755 "$plugin"
}

detect_gtk_version() {
  local binary="$1"
  local ldd_output

  ldd_output="$(ldd "$binary")"
  if grep -q "libgtk-x11-2.0.so" <<<"$ldd_output"; then
    printf '2'
  elif grep -q "libgtk-3.so" <<<"$ldd_output"; then
    printf '3'
  elif grep -q "libgtk-4.so" <<<"$ldd_output"; then
    printf '4'
  else
    printf 'Unable to determine GTK version from %s\n' "$binary" >&2
    return 1
  fi
}

gtk_library_path() {
  local gtk_version="$1"
  local package_name

  case "$gtk_version" in
    2) package_name="gtk+-2.0" ;;
    3) package_name="gtk+-3.0" ;;
    4) package_name="gtk4" ;;
    *)
      printf 'Unsupported GTK version: %s\n' "$gtk_version" >&2
      return 1
      ;;
  esac

  if command -v pkgconf >/dev/null 2>&1; then
    pkgconf --variable=libdir "$package_name"
  elif command -v pkg-config >/dev/null 2>&1; then
    pkg-config --variable=libdir "$package_name"
  else
    printf '/usr/lib'
  fi
}

prepare_linuxdeploy_icon() {
  local target="$1"
  local size

  mkdir -p "$(dirname "$target")"

  if command -v identify >/dev/null 2>&1; then
    size="$(identify -format '%wx%h' "$ICON" 2>/dev/null || true)"
    if [ "$size" = "512x512" ]; then
      cp "$ICON" "$target"
      return
    fi
  fi

  if command -v magick >/dev/null 2>&1; then
    magick "$ICON" -resize 512x512 "$target"
  elif command -v convert >/dev/null 2>&1; then
    convert "$ICON" -resize 512x512 "$target"
  else
    printf 'ImageMagick is required to resize %s to a linuxdeploy-compatible 512x512 icon\n' "$ICON" >&2
    return 1
  fi
}

create_appimage() {
  local arch="$1"
  local normalised_name="$2"
  local app_dir="$BUILD_DIR/${normalised_name}-${arch}.AppDir"
  local linuxdeploy="$BUILD_DIR/linuxdeploy-$arch.AppImage"
  local app_run="$app_dir/AppRun"
  local runtime_file="$BUILD_DIR/runtime-$arch"
  local plugin="$BUILD_DIR/linuxdeploy-plugin-gtk.sh"
  local extracted_tooling="$BUILD_DIR/squashfs-root"
  local appimagetool="$extracted_tooling/plugins/linuxdeploy-plugin-appimage/usr/bin/appimagetool"
  local module_plugin
  local gtk_version
  local gtk_lib_path
  local generated_appimage

  safe_remove_appdir "$app_dir"
  mkdir -p "$app_dir/usr/bin" "$BUILD_DIR" "$OUTPUT_DIR"

  prepare_linuxdeploy_icon "$LINUXDEPLOY_ICON"

  cp "$APP_BINARY" "$app_dir/usr/bin/$APP_NAME"
  chmod 0755 "$app_dir/usr/bin/$APP_NAME"
  cp "$ICON" "$app_dir/.DirIcon"
  ln -s ".DirIcon" "$app_dir/$(basename "$ICON")"
  cp "$DESKTOP_FILE" "$app_dir/"

  download_appimage "https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-$arch.AppImage" "$linuxdeploy"
  download_if_missing "https://github.com/AppImage/AppImageKit/releases/download/continuous/AppRun-$arch" "$app_run"
  download_if_missing "https://github.com/AppImage/type2-runtime/releases/download/continuous/runtime-$arch" "$runtime_file"

  copy_webkit_helpers "$app_dir/usr/bin/$APP_NAME" "$app_dir"

  module_plugin="$(go env GOMODCACHE)/github.com/wailsapp/wails/v3@v3.0.0-alpha.38/internal/commands/linuxdeploy-plugin-gtk.sh"
  if [ ! -f "$module_plugin" ]; then
    printf 'Wails GTK plugin not found: %s\n' "$module_plugin" >&2
    return 1
  fi
  cp -f "$module_plugin" "$plugin"
  chmod 0755 "$plugin"
  patch_gtk_plugin "$plugin"

  gtk_version="$(detect_gtk_version "$app_dir/usr/bin/$APP_NAME")"
  gtk_lib_path="$(gtk_library_path "$gtk_version")"
  if [ -z "$gtk_lib_path" ] || [ ! -d "$gtk_lib_path" ]; then
    gtk_lib_path="/usr/lib"
  fi

  (
    cd "$BUILD_DIR"
    env NO_STRIP=1 DEPLOY_GTK_VERSION="$gtk_version" LD_GTK_LIBRARY_PATH="$gtk_lib_path" "$linuxdeploy" --appimage-extract-and-run --appdir "$app_dir" --desktop-file "$DESKTOP_FILE" --icon-file "$LINUXDEPLOY_ICON" --plugin gtk
  )

  safe_remove_extracted_tooling "$extracted_tooling"
  (
    cd "$BUILD_DIR"
    "$linuxdeploy" --appimage-extract >/dev/null
  )
  if [ ! -x "$appimagetool" ]; then
    printf 'appimagetool was not found after extracting linuxdeploy: %s\n' "$appimagetool" >&2
    return 1
  fi

  generated_appimage="$BUILD_DIR/${normalised_name}-${arch}.AppImage"
  "$appimagetool" --runtime-file "$runtime_file" "$app_dir" "$generated_appimage"
  if [ -z "$generated_appimage" ] || [ ! -f "$generated_appimage" ]; then
    printf 'AppImage was not generated in %s\n' "$BUILD_DIR" >&2
    return 1
  fi

  mv -f "$generated_appimage" "$OUTPUT_DIR/"
}

main() {
  local arch
  local normalised_name

  run_task linux:build PRODUCTION=true
  run_task linux:generate:dotdesktop

  arch="$(detect_arch)"
  normalised_name="$(normalise_name "$APP_NAME")"
  create_appimage "$arch" "$normalised_name"

  run_task linux:generate:deb
  run_task linux:generate:rpm
  run_task linux:generate:aur
}

main "$@"
