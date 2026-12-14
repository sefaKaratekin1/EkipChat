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
if [ ! -d "$FLUTTER_DIR" ]; then
  git clone --depth 1 -b stable https://github.com/flutter/flutter.git "$FLUTTER_DIR"
fi

export PATH="$FLUTTER_DIR/bin:$PATH"
flutter config --enable-web --no-analytics
flutter pub get

for cache_dir in "${PUB_CACHE:-$HOME/.pub-cache}" "$HOME/.pub-cache" "$FLUTTER_DIR/.pub-cache"; do
  for f in "$cache_dir"/hosted/pub.dev/nsfw_detect-*/lib/src/io/io_compat_web.dart; do
    if [ -f "$f" ] && grep -q 'headers\.forEach(jsHeaders\.append);' "$f"; then
      sed -i 's/headers\.forEach(jsHeaders\.append);/headers.forEach((k, v) => jsHeaders.append(k, v));/g' "$f"
      echo "Patched JS interop tear-off in $f"
    fi
  done
done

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
