#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# One-command push + GitHub Repo About/Topics updater for Tejas61900/ArchLinux-iOS
set -euo pipefail

REPO="${REPO:-Tejas61900/ArchLinux-iOS}"
TAG="${TAG:-v0.2.0-alpha}"

if [ -z "${GH_TOKEN:-}" ]; then
  read -rsp "Enter your GitHub PAT: " GH_TOKEN
  echo ""
fi

echo "[1/3] Updating GitHub Repository About & Topics..."
curl -fsSL -X PATCH \
  -H "Accept: application/vnd.github+json" \
  -H "Authorization: Bearer ${GH_TOKEN}" \
  "https://api.github.com/repos/${REPO}" \
  -d '{
    "description": "Pre-configured, custom-riced Arch Linux ARM (aarch64) desktop on non-jailbroken iOS — JIT-First SwiftUI + Metal IPA with ArchGlass UI (XFCE4 + Plank + Polybar + Rofi + Catppuccin Mocha).",
    "homepage": "https://github.com/Tejas61900/ArchLinux-iOS/releases",
    "has_issues": true,
    "has_wiki": false
  }' >/dev/null

curl -fsSL -X PUT \
  -H "Accept: application/vnd.github+json" \
  -H "Authorization: Bearer ${GH_TOKEN}" \
  "https://api.github.com/repos/${REPO}/topics" \
  -d '{"names":["arch-linux","ios","ipa","qemu","jit","stikdebug","sidestore","swiftui","metal","aarch64","xfce","catppuccin"]}' >/dev/null

echo "[2/3] Initializing Git, committing v0.2.0-alpha, and pushing main + tag ${TAG}..."
if [ ! -d .git ]; then
  git init -b main
fi
git config user.name "Tejas61900"
git config user.email "Tejas61900@users.noreply.github.com"
git remote remove origin 2>/dev/null || true
git remote add origin "https://github.com/${REPO}.git"

git add -A
git commit -m "feat: ArchOS-iOS ${TAG} (JIT-First + Ultimate ArchGlass Desktop Vibes)" || true
git tag -f "${TAG}"

ASKPASS=$(mktemp)
cat > "${ASKPASS}" <<EOF
#!/bin/sh
echo "${GH_TOKEN}"
EOF
chmod 700 "${ASKPASS}"
trap 'rm -f "${ASKPASS}"' EXIT

GIT_ASKPASS="${ASKPASS}" GIT_TERMINAL_PROMPT=0 git push -u origin main --force
GIT_ASKPASS="${ASKPASS}" GIT_TERMINAL_PROMPT=0 git push origin "${TAG}" --force

echo "[3/3] Done! Watch your 4-Gate CI build and GitHub Release here:"
echo "  Actions:  https://github.com/${REPO}/actions"
echo "  Releases: https://github.com/${REPO}/releases"
