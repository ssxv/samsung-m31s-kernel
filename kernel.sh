#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CLANG_BIN="$ROOT/toolchain/clang/bin"
GCC_BIN="$ROOT/toolchain/gcc/bin"
OUT_DIR="$ROOT/out"
AIK_DIR="$ROOT/AnyKernel3"
DEFCONFIG="exynos9610-m31snsxx_defconfig"
ZIP_PREFIX="SM-M317F_kernel"
JOBS="$(nproc --all)"
DO_CLEAN=false
DO_MRPROPER=false
DO_DEFCONFIG=false
DO_MENUCONFIG=false
DO_BUILD=false
DO_VERBOSE=false
START_TIME=$SECONDS
ANDROID_MAJOR_VERSION=s
PLATFORM_VERSION=12
export ANDROID_MAJOR_VERSION PLATFORM_VERSION

info() {
  printf '[%s] %s\n' "INFO" "$1"
}

warn() {
  printf '[%s] %s\n' "WARN" "$1" >&2
}

die() {
  printf '[%s] %s\n' "ERROR" "$1" >&2
  exit 1
}

# Clean up on interrupt/exit: kill spinner and any child processes (make, zip, etc.)
on_interrupt() {
  warn "Interrupted; stopping build and cleaning up..."
  # kill any child processes started by this script
  pkill -P $$ >/dev/null 2>&1 || true
  exit 130
}

trap 'on_interrupt' INT TERM

show_help() {
  cat <<'EOF'
Usage: kernel.sh [options]

Options:
  -b, --build             compile the kernel (and pack automatically)
  -f, --defconfig         apply device defconfig
  -m, --menuconfig        run menuconfig after defconfig
  -c, --clean             run make clean
  -r, --mrproper          run make mrproper
  -v, --verbose           run make with V=1 (verbose output)
  --defconfig=NAME        use a different defconfig
  --zip-name=NAME         output zip prefix
  -h, --help              show this help message

Examples:
  kernel.sh --help
  kernel.sh --clean
  kernel.sh --mrproper
  kernel.sh --defconfig --menuconfig
  kernel.sh --build
  kernel.sh --build --zip-name=custom_kernel
  kernel.sh --build --verbose
EOF
}

ensure_toolchain() {
  if [[ ! -d "$CLANG_BIN" ]] || [[ ! -d "$GCC_BIN" ]]; then
    die "Toolchain not found. Follow instructions in README to setup toolchain."
  fi
  info "Toolchain directories present: $CLANG_BIN and $GCC_BIN"
}

make_args() {
  local args=("O=$OUT_DIR" "ARCH=arm64" "WERROR=0")
  if $DO_VERBOSE; then
    args+=("V=1")
  fi
  printf '%s\n' "${args[@]}"
}

run_make() {
  local target=($@)
  printf '\n'
  info "Running make ${target[*]}"
  make $(make_args) "$@"
}

action_clean() {
  run_make clean
}

action_mrproper() {
  run_make mrproper
}

action_defconfig() {
  run_make "$DEFCONFIG"
}

action_menuconfig() {
  if [[ ! -f "$OUT_DIR/.config" ]]; then
    info "No existing .config found; running defconfig before menuconfig."
    action_defconfig
  fi

  info "Running make menuconfig"
  run_make menuconfig
}

action_build() {
  if [[ ! -f "$OUT_DIR/.config" ]]; then
    info ".config not found; running defconfig first."
    action_defconfig
  fi
  run_make -j"$JOBS"
}

action_pack() {
  local image="$OUT_DIR/arch/arm64/boot/Image"
  if [[ ! -f "$image" ]]; then
    die "Kernel image not found at $image. Build first or specify --build."
  fi

  info "Copying kernel image to AnyKernel3"
  cp -v "$image" "$AIK_DIR/Image"

  pushd "$AIK_DIR" >/dev/null
  local timestamp
  timestamp="$(date +%Y-%m-%dT%H-%M-%S)"
  local zip_name="$ROOT/${ZIP_PREFIX}_${timestamp}.zip"
  info "Creating flashable package: $zip_name"
  zip -r "$zip_name" . -x "./.git/*" "./.git" "./README.md" "*placeholder"
  popd >/dev/null
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -b|--build)
        DO_BUILD=true
        shift
        ;;
      -f|--defconfig)
        DO_DEFCONFIG=true
        shift
        ;;
      -m|--menuconfig)
        DO_MENUCONFIG=true
        shift
        ;;
      -v|--verbose)
        DO_VERBOSE=true
        shift
        ;;
      -c|--clean)
        DO_CLEAN=true
        shift
        ;;
      -r|--mrproper)
        DO_MRPROPER=true
        shift
        ;;
      --defconfig=*)
        DEFCONFIG="${1#*=}"
        shift
        ;;
      --zip-name=*)
        ZIP_PREFIX="${1#*=}"
        shift
        ;;
      -h|--help)
        show_help
        exit 0
        ;;
      *)
        die "Unknown option: $1. Run ./kernel.sh --help for usage."
        ;;
    esac
  done
}

main() {
  if [[ $# -eq 0 ]]; then
    show_help
    exit 0
  fi

  parse_args "$@"
  ensure_toolchain

  # Execute actions in fixed sequence
  $DO_CLEAN && action_clean
  $DO_MRPROPER && action_mrproper
  $DO_DEFCONFIG && action_defconfig
  $DO_MENUCONFIG && action_menuconfig
  if $DO_BUILD; then
    action_build
    action_pack
  fi

  local elapsed=$((SECONDS - START_TIME))
  printf '\n'
  info "Total time: ${elapsed} seconds"
}

main "$@"
