#!/usr/bin/env bash
# Builds the Fortuna core (fortuna-api's native/fortuna-core) at the version native/CORE_VERSION names, and copies
# the library into a directory of this repository's builds. Called by ci/release-build.sh and the Dockerfile; it can
# be run by hand.
#
#   ci/fetch-core.sh linux   <destination>   <destination>/libfortuna_core.so
#   ci/fetch-core.sh android <destination>   <destination>/{arm64-v8a,x86_64}/libfortuna_core.so (a jniLibs layout)
#   ci/fetch-core.sh web     <destination>   <destination>/{worker.js,fortuna_core.js,fortuna_core_bg.wasm}
#
# A relative destination is taken from the repository's root. The Linux library is a plain release build of the
# crate; the Android ones are what fortuna-api's own ci/native-android.sh builds and verifies (a pinned NDK, cargo-ndk,
# 16 KB page alignment), run from the cloned checkout, so the app ships exactly what that check builds. The web files
# are what fortuna-api's ci/native-web.sh build writes (the core for wasm32 through wasm-bindgen, shrunk by wasm-opt,
# its size budget checked, and the worker that runs it); the web app serves them under core/, so the build puts
# them in web/core/ (git-ignored) before `flutter build web`.
#
# fortuna-api is fetched (shallow, that one commit) from FORTUNA_API_URL, default: GitHub's read-only mirror of
# fortuna-api, which is public, as ci/header-drift.sh does. FORTUNA_API_DIR names a checkout that already exists and is
# used without fetching (for a run by hand); it must be checked out at CORE_VERSION, or this fails. The clone is made
# under build/, in the workspace and not in /tmp, because the Android build unpacks its NDK (about 1.8 GB) inside it;
# it is removed when this ends, as is the rustup installer.
#
# The release image (ghcr.io/cirruslabs/flutter) carries no Rust. When cargo (or, for Android, rustup) is missing,
# rustup is installed from its pinned, checksummed installer with the pinned toolchain (the one fortuna-api's
# native-build check runs in, rust:1.101.0), into CARGO_HOME and RUSTUP_HOME (default: under $HOME), and put on PATH.
# Cargo runs CARGO_BUILD_JOBS jobs (default: YGG_CPUS, or 4). For the web, ci/native-web.sh installs what it needs
# itself, at its own pins: Rust the same way, the wasm32 target, wasm-bindgen-cli, binaryen's wasm-opt, and clang,
# lld and llvm with apt, which needs root when clang is missing (the release agent and the Dockerfile run as root).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
root=$PWD

# rustup-init, pinned: the release's x86_64 Linux installer, checked against the SHA-256 it publishes
# (https://static.rust-lang.org/rustup/archive/<version>/x86_64-unknown-linux-gnu/rustup-init.sha256).
RUSTUP_VERSION=1.29.4
RUSTUP_INIT_SHA256=dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13
RUST_TOOLCHAIN=1.101.0

FORTUNA_API_URL=${FORTUNA_API_URL:-https://github.com/artur-rios/fortuna-api.git}

usage() {
  echo "usage: ci/fetch-core.sh <linux|android|web> <destination>" >&2
  exit 2
}
[ $# -eq 2 ] || usage
platform=$1
destination=$2
case "$platform" in
  linux | android | web) ;;
  *) usage ;;
esac
case "$destination" in
  /*) ;;
  *) destination=$root/$destination ;;
esac

# Temporary directories, under build/ in the workspace, removed when this ends.
cleanup=()
trap 'rm -rf "${cleanup[@]}"' EXIT
scratch() {
  mkdir -p "$root/build"
  mktemp -d "$root/build/$1.XXXXXX"
}

# The first line of native/CORE_VERSION that is not a comment or blank: a full fortuna-api commit sha or a tag. A
# branch name is refused: it would build whatever that branch holds when the build runs.
core_version=$(sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' native/CORE_VERSION | head -n 1)
if [ -z "$core_version" ]; then
  echo "ci/fetch-core.sh: native/CORE_VERSION names no fortuna-api version" >&2
  exit 1
fi

# The commit CORE_VERSION names: itself when it is a sha, the commit its tag points to otherwise. In a checkout named
# by FORTUNA_API_DIR the tag is looked up there; otherwise on FORTUNA_API_URL.
if [[ "$core_version" =~ ^[0-9a-f]{40}$ ]]; then
  expected=$core_version
elif [ -n "${FORTUNA_API_DIR:-}" ]; then
  expected=$(git -C "$FORTUNA_API_DIR" rev-parse --verify --quiet "refs/tags/$core_version^{commit}") || {
    echo "ci/fetch-core.sh: native/CORE_VERSION '$core_version' is neither a 40-character commit sha nor a tag of $FORTUNA_API_DIR" >&2
    exit 1
  }
else
  # An annotated tag is listed twice, the second time peeled (^{}) to its commit, which is the one wanted.
  tags=$(git ls-remote --tags "$FORTUNA_API_URL" "refs/tags/$core_version" "refs/tags/$core_version^{}")
  expected=$(awk -v tag="refs/tags/$core_version" '$2 == tag "^{}" { peeled = $1 } $2 == tag { plain = $1 }
    END { print (peeled != "" ? peeled : plain) }' <<<"$tags")
  if [ -z "$expected" ]; then
    echo "ci/fetch-core.sh: native/CORE_VERSION '$core_version' is neither a 40-character commit sha nor a tag of $FORTUNA_API_URL" >&2
    exit 1
  fi
fi

# ---- Rust ----
# For the web nothing is installed here: ci/native-web.sh installs its own Rust, at the same pins (below).
export CARGO_HOME=${CARGO_HOME:-$HOME/.cargo}
export PATH="$CARGO_HOME/bin:$PATH"
needs_rust=false
case "$platform" in
  linux) command -v cargo >/dev/null || needs_rust=true ;;
  android) { command -v cargo >/dev/null && command -v rustup >/dev/null; } || needs_rust=true ;;
esac
if $needs_rust; then
  echo "ci/fetch-core.sh: installing Rust $RUST_TOOLCHAIN (rustup $RUSTUP_VERSION)"
  rustup_work=$(scratch rustup)
  cleanup+=("$rustup_work")
  curl --fail --silent --show-error --location --retry 3 -o "$rustup_work/rustup-init" \
    "https://static.rust-lang.org/rustup/archive/$RUSTUP_VERSION/x86_64-unknown-linux-gnu/rustup-init"
  if ! echo "$RUSTUP_INIT_SHA256  $rustup_work/rustup-init" | sha256sum --check --strict --status; then
    echo "ci/fetch-core.sh: rustup-init does not match its pinned checksum" >&2
    exit 1
  fi
  chmod +x "$rustup_work/rustup-init"
  "$rustup_work/rustup-init" -y --no-modify-path --profile minimal --default-toolchain "$RUST_TOOLCHAIN"
fi
export CARGO_BUILD_JOBS=${CARGO_BUILD_JOBS:-${YGG_CPUS:-4}}
[ "$platform" = web ] || cargo --version

# ---- fortuna-api at CORE_VERSION ----
# The clone is made under build/, in the workspace and not in /tmp, because the Android build unpacks its NDK there.
if [ -z "${FORTUNA_API_DIR:-}" ]; then
  api_dir=$(scratch fortuna-api)
  cleanup+=("$api_dir")
  git -C "$api_dir" init --quiet
  if [ "$expected" = "$core_version" ]; then
    git -C "$api_dir" fetch --quiet --depth 1 "$FORTUNA_API_URL" "$core_version"
  else
    git -C "$api_dir" fetch --quiet --depth 1 "$FORTUNA_API_URL" "refs/tags/$core_version"
  fi
  git -C "$api_dir" checkout --quiet FETCH_HEAD
else
  api_dir=$(cd "$FORTUNA_API_DIR" && pwd)
fi
head=$(git -C "$api_dir" rev-parse HEAD)
if [ "$head" != "$expected" ]; then
  echo "ci/fetch-core.sh: $api_dir is at $head, not at CORE_VERSION $core_version ($expected)" >&2
  exit 1
fi
echo "ci/fetch-core.sh: the core for $platform from fortuna-api $head"

# ---- Build and copy ----
crate=$api_dir/native/fortuna-core
case "$platform" in
  linux)
    cargo build --release --locked --manifest-path "$crate/Cargo.toml"
    mkdir -p "$destination"
    cp "$crate/target/release/libfortuna_core.so" "$destination/libfortuna_core.so"
    ls -l "$destination/libfortuna_core.so"
    ;;
  android)
    bash "$api_dir/ci/native-android.sh"
    for abi in arm64-v8a x86_64; do
      mkdir -p "$destination/$abi"
      cp "$crate/target/android/jniLibs/$abi/libfortuna_core.so" "$destination/$abi/libfortuna_core.so"
      ls -l "$destination/$abi/libfortuna_core.so"
    done
    ;;
  web)
    # Writes the three files into the destination and fails over the size budget.
    bash "$api_dir/ci/native-web.sh" build "$destination"
    ;;
esac
