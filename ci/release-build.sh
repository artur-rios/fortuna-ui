#!/usr/bin/env bash
# The release files (`release.build` in yggdrasil.yml), run on the release agent from the checkout of the
# release's tag. It ports the Linux jobs of the old build.yml (web, android, linux); the Windows build is the
# release-windows.yml workflow. Everything lands in dist/, one file per platform, named with the version:
#
#   dist/fortuna-ui-web-<version>.zip
#   dist/fortuna-ui-linux-x64-<version>.tar.gz
#   dist/fortuna-ui-android-<version>-debug-signed.apk
#
# RELEASE_VERSION is the tag without its v (set by the pipeline; "dev" when this is run by hand).
# The Android APK and the Linux archive carry the Fortuna core, built by ci/fetch-core.sh from the fortuna-api
# version native/CORE_VERSION names: the APK in lib/arm64-v8a and lib/x86_64, the archive beside the
# executable, where the application looks for it. The build fails if either comes out without it. The
# installer of IR-21 is still to come. The Android APK is signed with the debug key, as
# android/app/build.gradle.kts does for a release build until a signing config exists (there is no release
# keystore, so no release credential), and is named for that. Do not distribute it.
#
# The Linux build needs desktop packages the Flutter image may not carry; they are installed with apt when
# this runs as root, as it does on the release agent.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
root=$PWD

# shellcheck source=ci/flutter-env.sh
source ci/flutter-env.sh

version=${RELEASE_VERSION:-dev}
rm -rf dist
mkdir dist

flutter pub get

# ---- Web ----
flutter build web --release
(cd build/web && zip -qr "$root/dist/fortuna-ui-web-$version.zip" .)

# requires <archive listing> <path>...: fails unless every path is the last field of a line of the listing.
requires() {
  local names path
  names=$(awk '{ print $NF }' <<<"$1")
  shift
  for path in "$@"; do
    if ! grep -qxF "$path" <<<"$names"; then
      echo "ci/release-build.sh: $path is missing from the build" >&2
      exit 1
    fi
  done
}

# ---- Android ----
# The core goes where Gradle takes a module's prebuilt native libraries from.
rm -rf android/app/src/main/jniLibs
ci/fetch-core.sh android android/app/src/main/jniLibs
# Only the ABIs the core is built for (android/app/build.gradle.kts filters the rest out anyway).
flutter build apk --release --target-platform android-arm64,android-x64
apk="dist/fortuna-ui-android-$version-debug-signed.apk"
cp build/app/outputs/flutter-apk/app-release.apk "$apk"
apk_listing=$(unzip -l "$apk")
requires "$apk_listing" lib/arm64-v8a/libfortuna_core.so lib/x86_64/libfortuna_core.so
if grep -qE '[[:space:]]lib/(armeabi-v7a|x86)/' <<<"$apk_listing"; then
  echo "ci/release-build.sh: the APK carries an ABI the core is not built for" >&2
  exit 1
fi

# ---- Linux ----
# libsecret-1-dev is not part of Flutter's generic desktop list: it is flutter_secure_storage_linux's own
# dependency, and the session token lives in libsecret, so it is not optional here.
packages=(clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libstdc++-12-dev libsecret-1-dev)
missing=()
for package in "${packages[@]}"; do
  dpkg -s "$package" >/dev/null 2>&1 || missing+=("$package")
done
if [ "${#missing[@]}" -gt 0 ]; then
  if [ "$(id -u)" -ne 0 ]; then
    echo "ci/release-build.sh: ${missing[*]} must be installed to build for Linux, and this is not run as root" >&2
    exit 1
  fi
  apt-get update
  apt-get install -y --no-install-recommends "${missing[@]}"
fi
flutter build linux --release
bundle=build/linux/x64/release/bundle
ci/fetch-core.sh linux "$bundle"
tarball="dist/fortuna-ui-linux-x64-$version.tar.gz"
tar -czf "$tarball" -C "$bundle" .
requires "$(tar -tzvf "$tarball")" ./fortuna_ui ./libfortuna_core.so

ls -l dist
