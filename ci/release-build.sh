#!/usr/bin/env bash
# The release files (`release.build` in yggdrasil.yml), run on the release agent from the checkout of the
# release's tag. It ports the Linux jobs of the old build.yml (web, android, linux); the Windows build is the
# release-windows.yml workflow. Everything lands in dist/, one file per platform, named with the version:
#
#   dist/fortuna-ui-web-<version>.zip
#   dist/fortuna-ui-linux-x64-<version>.tar.gz
#   dist/fortuna-ui-android-<version>.apk
#
# RELEASE_VERSION is the tag without its v (set by the pipeline; "dev" when this is run by hand).
# The web zip, the Android APK and the Linux archive carry the Fortuna core, built by ci/fetch-core.sh from the
# fortuna-api version native/CORE_VERSION names: the zip under core/ (worker.js, fortuna_core.js and
# fortuna_core_bg.wasm, which the web app loads from there), the APK in lib/arm64-v8a and lib/x86_64, the
# archive beside the executable, where the application looks for it. The build fails if one comes out without
# it. The installer of IR-21 is still to come.
#
# The Android signing values come from yggdrasil's release credentials (release.build.credentials):
#   FORTUNA_UI_KEYSTORE_BASE64    the PKCS12 keystore, base64-encoded
#   FORTUNA_UI_KEYSTORE_PASSWORD  its password, which is also its key's
#   FORTUNA_UI_KEY_ALIAS          the key's alias
# A release (RELEASE_VERSION set) without the keystore fails before anything is built: Android updates an app
# only with a package signed by the same key, so a debug-signed APK must never be published. A local run
# without it signs with the debug key and names the APK -debug-signed. Do not distribute that file.
#
# The Linux build needs desktop packages the Flutter image may not carry; they are installed with apt when
# this runs as root, as it does on the release agent.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
root=$PWD

# shellcheck source=ci/flutter-env.sh
source ci/flutter-env.sh

version=${RELEASE_VERSION:-dev}

# Before the long builds: a release must be signed with the release key.
if [ "$version" != dev ] && [ -z "${FORTUNA_UI_KEYSTORE_BASE64:-}" ]; then
  echo "ci/release-build.sh: release $version needs the Android keystore (FORTUNA_UI_KEYSTORE_BASE64, the release credential fortuna-ui-android-keystore); it is empty, so the APK would be signed with the debug key and must not be published" >&2
  exit 1
fi

rm -rf dist
mkdir dist

flutter pub get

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

# ---- Web ----
# The core goes into web/, which `flutter build web` copies into build/web.
rm -rf web/core
ci/fetch-core.sh web web/core
flutter build web --release
web_zip="dist/fortuna-ui-web-$version.zip"
(cd build/web && zip -qr "$root/$web_zip" .)
requires "$(unzip -l "$web_zip")" core/worker.js core/fortuna_core.js core/fortuna_core_bg.wasm

# ---- Android ----
# The core goes where Gradle takes a module's prebuilt native libraries from.
rm -rf android/app/src/main/jniLibs
ci/fetch-core.sh android android/app/src/main/jniLibs
# The keystore goes to a private temporary file for Gradle (android/app/build.gradle.kts reads its path), and
# the base64 copy leaves the environment before Gradle starts.
suffix=''
if [ -n "${FORTUNA_UI_KEYSTORE_BASE64:-}" ]; then
  keystore_dir=$(mktemp -d)
  trap 'rm -rf "$keystore_dir"' EXIT
  printf '%s' "$FORTUNA_UI_KEYSTORE_BASE64" | base64 -d >"$keystore_dir/fortuna-ui-release.jks"
  export FORTUNA_UI_KEYSTORE_PATH="$keystore_dir/fortuna-ui-release.jks"
else
  echo "WARNING: no release keystore is set, so the Android APK is signed with the debug key. Do not distribute it." >&2
  suffix='-debug-signed'
fi
unset FORTUNA_UI_KEYSTORE_BASE64
# Only the ABIs the core is built for (android/app/build.gradle.kts filters the rest out anyway).
flutter build apk --release --target-platform android-arm64,android-x64
apk="dist/fortuna-ui-android-$version$suffix.apk"
cp build/app/outputs/flutter-apk/app-release.apk "$apk"
# The signature must verify, and a signed build must not carry the debug certificate.
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}
apksigner=$(find "$sdk/build-tools" -name apksigner -type f 2>/dev/null | sort -V | tail -1)
if [ -z "$apksigner" ]; then
  echo "ci/release-build.sh: apksigner was not found under $sdk/build-tools, so the APK's signature cannot be checked" >&2
  exit 1
fi
signer=$("$apksigner" verify --print-certs "$apk" | sed -n 's/^Signer #1 certificate DN: //p')
echo "Android APK signed by: $signer"
if [ -z "$suffix" ] && grep -q 'CN=Android Debug' <<<"$signer"; then
  echo "ci/release-build.sh: the APK is signed with the debug certificate although a release keystore was given" >&2
  exit 1
fi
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
