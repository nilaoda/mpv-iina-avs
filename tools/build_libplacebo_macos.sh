#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"

require_cmd git meson ninja pkg-config

LIBPLACEBO_SOURCE_DIR="$SOURCE_ROOT/libplacebo"
LIBPLACEBO_BUILD_DIR="$WORK_ROOT/libplacebo-build"
MESON_BIN="${MESON_BIN:-meson}"

log "Fetching libplacebo v$LIBPLACEBO_VERSION"
rm -rf "$LIBPLACEBO_SOURCE_DIR" "$LIBPLACEBO_BUILD_DIR" "$LIBPLACEBO_PREFIX"
git clone --depth 1 --branch "v$LIBPLACEBO_VERSION" \
  --recurse-submodules --shallow-submodules \
  https://github.com/haasn/libplacebo.git "$LIBPLACEBO_SOURCE_DIR"

meson_flags=(
  setup "$LIBPLACEBO_BUILD_DIR" "$LIBPLACEBO_SOURCE_DIR"
  --prefix "$LIBPLACEBO_PREFIX"
  --libdir lib
  --buildtype release
  --default-library shared
  -Ddemos=false
  -Dtests=false
  -Dopengl=enabled
  -Dvulkan=enabled
  -Dshaderc=enabled
  -Dglslang=disabled
  -Dlcms=enabled
)
if [[ "$TARGET_ARCH" == "x86_64" ]]; then
  cross_file="$WORK_ROOT/libplacebo-x86_64.ini"
  cat > "$cross_file" <<'CROSS'
[binaries]
c = ['clang', '-arch', 'x86_64']
cpp = ['clang++', '-arch', 'x86_64']
pkg-config = 'pkg-config'

[host_machine]
system = 'darwin'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'

[properties]
needs_exe_wrapper = false
CROSS
  meson_flags+=(--cross-file "$cross_file")
fi

log "Building libplacebo"
"$MESON_BIN" "${meson_flags[@]}"
"$MESON_BIN" compile -C "$LIBPLACEBO_BUILD_DIR"
"$MESON_BIN" install -C "$LIBPLACEBO_BUILD_DIR"
