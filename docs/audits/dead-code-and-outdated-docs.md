# Dead Code & Outdated Documentation Audit

## Executive Summary

This audit evaluates the JustUS codebase for obsolete dependencies, stale documentation references, unused configuration items, deprecated utilities, and dead code declarations.

All findings are backed by empirical code search and file analysis across the Node.js backend, Flutter frontend, and Supabase schema layers.

---

## Audit Summary

No findings; the current codebase has no known dead-code or outdated-documentation items in scope.

---

## Current Repository Facts

- Repository-root env file resolution (`.env` / `.env.test` / `JUSTUS_ENV_FILE`) plus the variables that have no code default.
- Test entry point: `npm run validate` → `scripts/test-all.sh` (no mock-AI server or Docker Compose file).
- Node/Flutter version constraints from `pubspec.yaml` and the ESLint/Jest toolchain.
- Shared drive supports audio and PDF files; theming is tokenized light/dark and localization is it/en.
- Directory layout is `Backend/` + `Flutter/` + `supabase/schemas/**`.
- Turnstile flow: Managed widget in the app, validated by Supabase Auth — the Node backend never verifies tokens.
