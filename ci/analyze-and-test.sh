#!/usr/bin/env bash
# The CI workflow's analyze-and-test job (ci.yml, IR-19): formatting, analysis, the boundary rules, the
# tests with coverage and the web build. Run from anywhere; it works from the repository's root. Coverage
# has no threshold, so it never fails the build; coverage/lcov.info is kept with the build (`archive` in
# yggdrasil.yml).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# shellcheck source=ci/flutter-env.sh
source ci/flutter-env.sh

flutter pub get

dart format --output=none --set-exit-if-changed lib test tool

# An analyzer failure is a failure (Development Workflow §4, Step 5).
flutter analyze

# IR-13 and IR-14. Enforced as a build step rather than an IDE plugin; see tool/boundary_rules.dart for why.
dart run tool/check_boundaries.dart

# The suite runs as four bundles side by side (tool/test_bundles.dart says why): `flutter test` compiles one entry
# point at a time whatever its concurrency, so one entry point per test file spent most of the step compiling and
# loading 100-odd files in a row. The concurrency is set, not left at half the agent's cores: 4, or YGG_CPUS when
# yggdrasil sets it (the processors the check may use; `flutter test` counts the host's, not the container's share).
dart run tool/test_bundles.dart build/test-bundles 4
flutter test --coverage --concurrency "${YGG_CPUS:-4}" build/test-bundles

# The web build, so the files only the web compiles (every `dart.library.js_interop` import: the web core's worker
# dispatcher, its probe, the storage and install interop) are compiled on every change, not first at the release.
# It runs without the web core (web/core/, which ci/fetch-core.sh fills for the release and the image): the app's
# probe then finds the core absent, which this build does not exercise. A web/core/ left by a build by hand is
# removed first, so this build is the same on every machine.
rm -rf web/core
flutter build web --release --no-web-resources-cdn
