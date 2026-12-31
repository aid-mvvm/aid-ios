#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf '%s\n' "Usage: $0 --aid-mvvm-dir <path> [--out-dir <path>]"
  printf '%s\n' ""
  printf '%s\n' "Options:"
  printf '%s\n' "  --aid-mvvm-dir <path>  Path to the aid-mvvm repository (or set AID_MVVM_DIR)."
  printf '%s\n' "  --out-dir <path>       Output directory (default: <repo_root>/.generated/sample-bindings)."
  printf '%s\n' "  -h, --help             Show this help message."
}

AID_MVVM_DIR="${AID_MVVM_DIR:-}"
OUT_DIR=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --aid-mvvm-dir)
      if [ "$#" -lt 2 ]; then
        printf '%s\n' "error: --aid-mvvm-dir requires a path" >&2
        exit 1
      fi
      AID_MVVM_DIR="$2"
      shift 2
      ;;
    --aid-mvvm-dir=*)
      AID_MVVM_DIR="${1#--aid-mvvm-dir=}"
      shift
      ;;
    --out-dir)
      if [ "$#" -lt 2 ]; then
        printf '%s\n' "error: --out-dir requires a path" >&2
        exit 1
      fi
      OUT_DIR="$2"
      shift 2
      ;;
    --out-dir=*)
      OUT_DIR="${1#--out-dir=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf '%s\n' "error: unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [ -z "$AID_MVVM_DIR" ]; then
  printf '%s\n' "error: --aid-mvvm-dir is required (or set AID_MVVM_DIR)" >&2
  usage >&2
  exit 1
fi

if [ ! -d "$AID_MVVM_DIR" ]; then
  printf '%s\n' "error: aid-mvvm directory not found: $AID_MVVM_DIR" >&2
  exit 1
fi

AID_MVVM_DIR="$(cd "$AID_MVVM_DIR" && pwd)"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if [ -z "$OUT_DIR" ]; then
  OUT_DIR="$REPO_ROOT/.generated/sample-bindings"
elif [ "${OUT_DIR#/}" = "$OUT_DIR" ]; then
  OUT_DIR="$PWD/$OUT_DIR"
fi

CRATE_DIR="$AID_MVVM_DIR/samples/sample-client-core"

if ! command -v cargo >/dev/null 2>&1; then
  printf '%s\n' "error: cargo is not available" >&2
  exit 1
fi

if [ ! -f "$CRATE_DIR/Cargo.toml" ]; then
  printf '%s\n' "error: sample crate not found: $CRATE_DIR/Cargo.toml" >&2
  exit 1
fi

printf '%s\n' "Building sample-client-core..."
cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --lib --locked

TARGET_DIR="${CARGO_TARGET_DIR:-$CRATE_DIR/target}"
DEBUG_DIR="$TARGET_DIR/debug"

LIB_FILE=""
for candidate in "$DEBUG_DIR/libsample_client_core.dylib" "$DEBUG_DIR/libsample_client_core.so" "$DEBUG_DIR/libsample_client_core.dll"; do
  if [ -f "$candidate" ]; then
    LIB_FILE="$candidate"
    break
  fi
done

if [ -z "$LIB_FILE" ]; then
  printf '%s\n' "error: libsample_client_core library not found under $DEBUG_DIR" >&2
  exit 1
fi

printf '%s\n' "Generating bindings..."
(cd "$CRATE_DIR" && "$CRATE_DIR/scripts/generate-bindings.sh" --out-dir "$OUT_DIR/raw")

rm -rf "$OUT_DIR/CSampleClientCoreFFI" "$OUT_DIR/SampleClientCoreBindings" "$OUT_DIR/lib"
mkdir -p "$OUT_DIR/CSampleClientCoreFFI/include" "$OUT_DIR/SampleClientCoreBindings" "$OUT_DIR/lib"

cp "$OUT_DIR/raw/swift"/*.h "$OUT_DIR/CSampleClientCoreFFI/include/"

: > "$OUT_DIR/CSampleClientCoreFFI/include/module.modulemap"
for modulemap in "$OUT_DIR/raw/swift"/*.modulemap; do
  cat "$modulemap" >> "$OUT_DIR/CSampleClientCoreFFI/include/module.modulemap"
  printf '\n' >> "$OUT_DIR/CSampleClientCoreFFI/include/module.modulemap"
done

printf '%s\n' "// Shim so SwiftPM treats CSampleClientCoreFFI as a valid C target." > "$OUT_DIR/CSampleClientCoreFFI/shim.c"

cp "$OUT_DIR/raw/swift"/*.swift "$OUT_DIR/SampleClientCoreBindings/"

cp "$LIB_FILE" "$OUT_DIR/lib/"

case "$LIB_FILE" in
  *.dylib)
    if command -v install_name_tool >/dev/null 2>&1; then
      install_name_tool -id "@rpath/libsample_client_core.dylib" "$OUT_DIR/lib/libsample_client_core.dylib"
    fi
    ;;
esac

printf '%s\n' "Generated sample bindings staged in $OUT_DIR:"
printf '%s\n' "  CSampleClientCoreFFI/include:"
ls -1 "$OUT_DIR/CSampleClientCoreFFI/include"
printf '%s\n' "  CSampleClientCoreFFI/shim.c"
printf '%s\n' "  SampleClientCoreBindings:"
ls -1 "$OUT_DIR/SampleClientCoreBindings"
printf '%s\n' "  lib:"
ls -1 "$OUT_DIR/lib"
