#!/usr/bin/env bash
# Downloads the pinned official sentry-cli Linux x86_64 binary directly from
# GitHub Releases and verifies its SHA-256 digest before installing it.
# Using the standalone binary avoids `npx` on-demand package installation and
# npm lifecycle scripts in CI (SonarCloud githubactions:S6505).
set -euo pipefail

DEST="${1:-${RUNNER_TEMP:-/tmp}/sentry-cli}"
VERSION="3.8.4"
SHA256="a5adb21837465fad4ac0b12648d2f8b82456cd55f2a80c293f6a342ee8b51374"
URL="https://github.com/getsentry/sentry-cli/releases/download/${VERSION}/sentry-cli-Linux-x86_64"

curl -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 --connect-timeout 15 --max-time 60 --retry 3 --retry-delay 2 "$URL" -o "$DEST"
printf '%s  %s\n' "$SHA256" "$DEST" | sha256sum -c - >/dev/null
chmod 0755 "$DEST"
