#!/usr/bin/env bash
# Builds the Fortuna core (fortuna-api's native/fortuna-core) at the version native/CORE_VERSION names, and copies
# the library into a directory of this repository's builds. Called by ci/release-build.sh; it can be run by hand.
#
#   ci/fetch-core.sh linux   <destination>   <destination>/libfortuna_core.so
#   ci/fetch-core.sh android <destination>   <destination>/{arm64-v8a,x86_64}/libfortuna_core.so (a jniLibs layout)
#
# A relative destination is taken from the repository's root. The Linux library is a plain release build of the
# crate; the Android ones are what fortuna-api's own ci/native-android.sh builds and verifies (a pinned NDK, cargo-ndk,
# 16 KB page alignment), run from the cloned checkout, so the app ships exactly what that check builds.
#
# fortuna-api is fetched (shallow, that one commit) from FORTUNA_API_URL, default: GitHub's read-only mirror of
# fortuna-api, which is public, as ci/header-drift.sh does. FORTUNA_API_DIR names a checkout that already exists and is
# used as it is, without fetching (for a run by hand); a warning says when it is not at CORE_VERSION. The clone is made
# under build/, in the workspace and not in /tmp, because the Android build unpacks its NDK (about 1.8 GB) inside it;
# it is removed when this ends.
#
# The release image (ghcr.io/cirruslabs/flutter) carries no Rust. When cargo (or, for Android, rustup) is missing,
# rustup is installed from its pinned, checksummed installer with the pinned toolchain (the one fortuna-api's
# native-build check runs in, rust:1.99.1), into CARGO_HOME and RUSTUP_HOME (default: under $HOME), and put on PATH.
# Cargo runs CARGO_BUILD_JOBS jobs (default: YGG_CPUS, or 4).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
root=$PWD

# rustup-init, pinned: the release's x86_64 Linux installer, checked against the SHA-256 it publishes
# (https://static.rust-lang.org/rustup/archive/<version>/x86_64-unknown-linux-gnu/rustup-init.sha256).
RUSTUP_VERSION=1.29.4
RUSTUP_INIT_SHA256=dd881cd289f588cae10e098b675fe77e2dc66cba7246a2ef2381f33a0f363c13
RUST_TOOLCHAIN=1.99.1

FORTUNA_API_URL=${FORTUNA_API_URL:-https://github.com/artur-rios/fortuna-api.git}

usage() {
  echo "usage: ci/fetch-core.sh <linux|android> <destination>" >&2
  exit 2
}
[ $# -eq 2 ] || usage
platform=$1
destination=$2
case "$platform" in
  linux | android) ;;
  *) usage ;;
esac
case "$destination" in
  /*) ;;
  *) destination=$root/$destination ;;
esac

# The first line of native/CORE_VERSION that is not a comment or blank: a fortuna-api commit or tag.
core_version=$(sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' native/CORE_VERSION | head -n 1)
if [ -z "$core_version" ]; then
  echo "ci/fetch-core.sh: native/CORE_VERSION names no fortuna-api version" >&2
  exit 1
fi

# ---- Rust ----
export CARGO_HOME=${CARGO_HOME:-$HOME/.cargo}
export PATH="$CARGO_HOME/bin:$PATH"
if ! command -v cargo >/dev/null || { [ "$platform" = android ] && ! command -v rustup >/dev/null; }; then
  echo "ci/fetch-core.sh: installing Rust $RUST_TOOLCHAIN (rustup $RUSTUP_VERSION)"
  rustup_work=$(mktemp -d)
  curl --fail --silent --show-error --location --retry 3 -o "$rustup_work/rustup-init" \
    "https://static.rust-lang.org/rustup/archive/$RUSTUP_VERSION/x86_64-unknown-linux-gnu/rustup-init"
  if ! echo "$RUSTUP_INIT_SHA256  $rustup_work/rustup-init" | sha256sum --check --strict --status; then
    echo "ci/fetch-core.sh: rustup-init does not match its pinned checksum" >&2
    rm -rf "$rustup_work"
    exit 1
  fi
  chmod +x "$rustup_work/rustup-init"
  "$rustup_work/rustup-init" -y --no-modify-path --profile minimal --default-toolchain "$RUST_TOOLCHAIN"
  rm -rf "$rustup_work"
fi
export CARGO_BUILD_JOBS=${CARGO_BUILD_JOBS:-${YGG_CPUS:-4}}
cargo --version

# ---- fortuna-api at CORE_VERSION ----
api_dir=${FORTUNA_API_DIR:-}
if [ -z "$api_dir" ]; then
  mkdir -p build
  api_dir=$(mktemp -d "$root/build/fortuna-api.XXXXXX")
  trap 'rm -rf "$api_dir"' EXIT
  git -C "$api_dir" init --quiet
  git -C "$api_dir" fetch --quiet --depth 1 "$FORTUNA_API_URL" "$core_version"
  git -C "$api_dir" checkout --quiet FETCH_HEAD
else
  api_dir=$(cd "$api_dir" && pwd)
fi
head=$(git -C "$api_dir" rev-parse HEAD)
if [ -n "${FORTUNA_API_DIR:-}" ] && [ "$head" != "$(git -C "$api_dir" rev-parse "$core_version^{commit}" 2>/dev/null)" ]; then
  echo "ci/fetch-core.sh: warning: $api_dir is at $head, not at CORE_VERSION $core_version" >&2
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
esac
