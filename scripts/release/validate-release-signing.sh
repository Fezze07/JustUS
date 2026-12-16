#!/usr/bin/env bash
# Checks the upload keystore supplied through release secrets: Base64 decodes,
# the store password opens it and the configured alias exists. Needs keytool.
set -euo pipefail

: "${ANDROID_KEYSTORE_BASE64:?ANDROID_KEYSTORE_BASE64 is required}"
: "${ANDROID_KEYSTORE_PASSWORD:?ANDROID_KEYSTORE_PASSWORD is required}"
: "${ANDROID_KEY_ALIAS:?ANDROID_KEY_ALIAS is required}"
: "${ANDROID_KEY_PASSWORD:?ANDROID_KEY_PASSWORD is required}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 -d > "$work/release.keystore"

if ! keytool -list -keystore "$work/release.keystore" \
  -storepass "$ANDROID_KEYSTORE_PASSWORD" -alias "$ANDROID_KEY_ALIAS" >/dev/null 2>&1; then
  echo "Keystore check failed: wrong store password or unknown alias '$ANDROID_KEY_ALIAS'" >&2
  exit 1
fi

echo "Release keystore OK (alias '$ANDROID_KEY_ALIAS')"
