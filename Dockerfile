# syntax=docker/dockerfile:1
# check=skip=FromPlatformFlagConstDisallowed
#
# Production image for the Flutter web build of Fortuna UI.
#
#   docker build -t fortuna-ui \
#     --build-arg FORTUNA_API_BASE_URL=https://fortuna-api.example.com .
#
# Every FORTUNA_* build argument is compiled into main.dart.js and is readable
# by anyone who loads the page. Never pass a secret as a build argument.

# ---------------------------------------------------------------------------
# Core stage: the Fortuna core for the web (worker.js, fortuna_core.js and
# fortuna_core_bg.wasm), built by ci/fetch-core.sh from the fortuna-api
# version native/CORE_VERSION names, with fortuna-api's ci/native-web.sh. It
# runs in the Rust image of fortuna-api's native checks, as root because the
# build installs clang, lld and llvm with apt. Its tools (binaryen's wasm-opt)
# are x86_64-only, so this stage always runs as amd64, as the build stage does.
# Only the script and CORE_VERSION are copied in, so the core is rebuilt only
# when one of them changes.
# ---------------------------------------------------------------------------
FROM --platform=linux/amd64 rust:1.101.0-bookworm@sha256:2c873f08f668851095c2df73442a1a3097ba696d5a3ad46b05b52b69cf6b2e19 AS core

WORKDIR /src
COPY ci/fetch-core.sh ci/
COPY native/CORE_VERSION native/
RUN ci/fetch-core.sh web /core

# ---------------------------------------------------------------------------
# Build stage: a pinned Flutter SDK compiles the web bundle.
#
# The SDK comes from Flutter's official release archive rather than
# ghcr.io/cirruslabs/flutter, because that image publishes no versioned tag
# past 3.44.0. The archive is x64-only, and the output is platform-independent
# static files, so this stage always runs as amd64.
# ---------------------------------------------------------------------------
FROM --platform=linux/amd64 debian:13.8-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979 AS build

# pubspec.yaml requires Dart ^3.13.2, which first ships in Flutter 3.47.2, so
# the 3.44.x line cannot build this app. Keep FLUTTER_VERSION and FLUTTER_SHA256
# in step with ci/flutter-env.sh (and FLUTTER_VERSION in
# .github/workflows/release-windows.yml). FLUTTER_SHA256 is the
# archive's checksum from
# https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json;
# override it together with FLUTTER_VERSION, or pass it empty to skip the check.
# renovate: datasource=github-tags depName=flutter/flutter versioning=regex:^(?<major>\d+)\.(?<minor>\d+)\.(?<patch>\d+)$
ARG FLUTTER_VERSION=3.50.4
ARG FLUTTER_SHA256=42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git unzip xz-utils \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --create-home --shell /bin/bash flutter \
 && install -d -o flutter -g flutter /opt/flutter

USER flutter
ENV CI=true \
    FLUTTER_ROOT=/opt/flutter \
    PUB_CACHE=/home/flutter/.pub-cache \
    PATH=/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:$PATH

RUN curl --fail --silent --show-error --location --retry 3 -o /tmp/flutter.tar.xz \
      "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
 && if [ -n "$FLUTTER_SHA256" ]; then echo "$FLUTTER_SHA256  /tmp/flutter.tar.xz" | sha256sum -c -; fi \
 && tar -xJf /tmp/flutter.tar.xz -C /opt \
 && rm /tmp/flutter.tar.xz \
 && flutter config --no-analytics --no-cli-animations \
 && dart --disable-analytics \
 && flutter precache --web \
 && flutter --version

WORKDIR /home/flutter/app

# Dependencies first, so source-only changes reuse the resolved packages.
COPY --chown=flutter:flutter pubspec.yaml pubspec.lock ./
COPY --chown=flutter:flutter packages/fortuna_api_client/pubspec.yaml packages/fortuna_api_client/
RUN flutter pub get --enforce-lockfile

COPY --chown=flutter:flutter . .

# The web core, served under core/: flutter build web copies web/ into
# build/web, so it ships as build/web/core/.
COPY --from=core --chown=flutter:flutter /core web/core/

# One argument per --dart-define read by lib/core/config/app_config.dart that
# applies to the web:
#   FORTUNA_API_BASE_URL      optional - the default Fortuna API instance;
#                             empty starts the app at its setup screen.
#   FORTUNA_GOOGLE_CLIENT_ID  optional - empty hides Google sign-in.
# FORTUNA_TRANSPORT_FFI and FORTUNA_DB_PATH configure desktop offline mode
# over dart:ffi, which does not exist on the web, so they are not exposed;
# the build pins FORTUNA_TRANSPORT_FFI=false so the HTTP transport is used.
ARG FORTUNA_API_BASE_URL=
ARG FORTUNA_GOOGLE_CLIENT_ID=

# --no-web-resources-cdn bundles CanvasKit and fonts into build/web so the
# running app never fetches from gstatic.com.
RUN flutter build web --release --no-web-resources-cdn       --dart-define=FORTUNA_API_BASE_URL=${FORTUNA_API_BASE_URL}       --dart-define=FORTUNA_GOOGLE_CLIENT_ID=${FORTUNA_GOOGLE_CLIENT_ID}       --dart-define=FORTUNA_TRANSPORT_FFI=false

# ---------------------------------------------------------------------------
# Runtime stage: static files behind unprivileged nginx on port 8080.
# ---------------------------------------------------------------------------
FROM nginxinc/nginx-unprivileged:1.31.7-alpine3.24@sha256:b5047b9b76845eac124358373c6852377c52e4b05834a47647e955dd91cb8f1e

COPY docker/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /home/flutter/app/build/web /usr/share/nginx/html

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8080/healthz || exit 1
