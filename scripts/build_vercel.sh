#!/usr/bin/env bash
set -euo pipefail

trim_val() {
  printf '%s' "$1" | tr -d '\r\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

SUPABASE_URL="$(trim_val "${SUPABASE_URL:-}")"
SUPABASE_ANON_KEY="$(trim_val "${SUPABASE_ANON_KEY:-}")"
TURN_URL="$(trim_val "${TURN_URL:-}")"
TURN_USERNAME="$(trim_val "${TURN_USERNAME:-}")"
TURN_CREDENTIAL="$(trim_val "${TURN_CREDENTIAL:-}")"

if [ -z "$SUPABASE_URL" ] || [ -z "$SUPABASE_ANON_KEY" ]; then
  echo "ERROR: SUPABASE_URL and SUPABASE_ANON_KEY environment variables are required on Vercel."
  exit 1
fi

if [[ "$SUPABASE_ANON_KEY" == sb_secret_* ]]; then
  echo "ERROR: SUPABASE_ANON_KEY cannot be an sb_secret_ admin key!"
  exit 1
fi

FLUTTER_DIR="/tmp/flutter"
if [ ! -x "$FLUTTER_DIR/bin/flutter" ]; then
  rm -rf "$FLUTTER_DIR"
  CLONE_OK=0
  for ATTEMPT in 1 2 3; do
    echo "Cloning Flutter SDK (attempt $ATTEMPT/3)..."
    if git clone --depth 1 -b stable https://github.com/flutter/flutter.git "$FLUTTER_DIR"; then
      CLONE_OK=1
      break
    fi
    rm -rf "$FLUTTER_DIR"
    sleep 5
  done
  if [ "$CLONE_OK" -ne 1 ]; then
    echo "ERROR: Failed to clone Flutter SDK after 3 attempts."
    exit 1
  fi
fi

export PATH="$FLUTTER_DIR/bin:$PATH"
flutter config --enable-web --no-analytics
flutter pub get

DART_DEFINES=(
  "--dart-define=SUPABASE_URL=$SUPABASE_URL"
  "--dart-define=SUPABASE_ANON_KEY=$SUPABASE_ANON_KEY"
)
if [ -n "$TURN_URL" ]; then
  DART_DEFINES+=("--dart-define=TURN_URL=$TURN_URL")
fi
if [ -n "$TURN_USERNAME" ]; then
  DART_DEFINES+=("--dart-define=TURN_USERNAME=$TURN_USERNAME")
fi
if [ -n "$TURN_CREDENTIAL" ]; then
  DART_DEFINES+=("--dart-define=TURN_CREDENTIAL=$TURN_CREDENTIAL")
fi

flutter build web --release --pwa-strategy=none --no-web-resources-cdn "${DART_DEFINES[@]}"
node scripts/inject_web_seo.mjs build/web
