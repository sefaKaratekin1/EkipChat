#!/usr/bin/env bash
set -euo pipefail

if [ -z "${SUPABASE_URL:-}" ] || [ -z "${SUPABASE_ANON_KEY:-}" ]; then
  echo "ERROR: SUPABASE_URL and SUPABASE_ANON_KEY environment variables are required on Vercel."
  exit 1
fi

if [[ "${SUPABASE_ANON_KEY}" == sb_secret_* ]]; then
  echo "ERROR: SUPABASE_ANON_KEY cannot be an sb_secret_ admin key!"
  exit 1
fi

FLUTTER_DIR="/tmp/flutter"
if [ ! -d "$FLUTTER_DIR" ]; then
  git clone --depth 1 -b stable https://github.com/flutter/flutter.git "$FLUTTER_DIR"
fi

export PATH="$FLUTTER_DIR/bin:$PATH"
flutter config --enable-web --no-analytics
flutter pub get

DART_DEFINES="--dart-define=SUPABASE_URL=$SUPABASE_URL --dart-define=SUPABASE_ANON_KEY=$SUPABASE_ANON_KEY"
if [ -n "${TURN_URL:-}" ]; then
  DART_DEFINES="$DART_DEFINES --dart-define=TURN_URL=$TURN_URL"
fi
if [ -n "${TURN_USERNAME:-}" ]; then
  DART_DEFINES="$DART_DEFINES --dart-define=TURN_USERNAME=$TURN_USERNAME"
fi
if [ -n "${TURN_CREDENTIAL:-}" ]; then
  DART_DEFINES="$DART_DEFINES --dart-define=TURN_CREDENTIAL=$TURN_CREDENTIAL"
fi

flutter build web --release $DART_DEFINES
