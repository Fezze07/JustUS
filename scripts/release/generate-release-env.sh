#!/usr/bin/env bash
# Writes the Flutter release .env from the environment. Key names come from a
# census of Flutter/lib, so a new dotenv consumer fails the release until its
# GitHub variable/secret is supplied. Prints key names only, never values.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
out="${1:-$root/Flutter/.env}"

mapfile -t keys < <(
  grep -rhoE "dotenv\.env\[['\"][A-Z0-9_]+['\"]\]" "$root/Flutter/lib" --include='*.dart' |
    sed -E "s/.*\[['\"]([A-Z0-9_]+)['\"]\]/\1/" |
    sort -u
)

if [ "${#keys[@]}" -eq 0 ]; then
  echo "dotenv census found no keys under Flutter/lib" >&2
  exit 1
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

missing=()
for key in "${keys[@]}"; do
  value="${!key-}"
  if [ -z "$value" ]; then
    missing+=("$key")
    continue
  fi
  printf '%s=%s\n' "$key" "$value" >> "$tmp"
done

if [ "${#missing[@]}" -gt 0 ]; then
  echo "Missing release environment values: ${missing[*]}" >&2
  exit 1
fi

for key in "${keys[@]}"; do
  count="$(grep -cE "^${key}=" "$tmp" || true)"
  if [ "$count" -ne 1 ]; then
    echo "Expected exactly one ${key} entry, found $count" >&2
    exit 1
  fi
done

if [ "$(grep -cE '^[A-Z0-9_]+=' "$tmp")" -ne "${#keys[@]}" ]; then
  echo "Generated environment has keys outside the dotenv census" >&2
  exit 1
fi

mv "$tmp" "$out"
trap - EXIT
chmod 600 "$out"
printf 'Wrote %s with %d keys: %s\n' "$out" "${#keys[@]}" "${keys[*]}"
