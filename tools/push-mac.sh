#!/usr/bin/env bash
# Sends the committed sources to the GitHub repository that builds the Mac version, as a single
# commit without the history and without upstream's workflows:
#
#   tools/push-mac.sh https://github.com/<owner>/<repository>.git
set -euo pipefail
cd "$(dirname "$0")/.."

login=$(gh api user --jq .login)
id=$(gh api user --jq .id)
export GIT_AUTHOR_NAME="$login" GIT_COMMITTER_NAME="$login"
export GIT_AUTHOR_EMAIL="$id+$login@users.noreply.github.com"
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
export GIT_INDEX_FILE="$(git rev-parse --git-dir)/mac-index"
trap 'rm -f "$GIT_INDEX_FILE"' EXIT

git read-tree HEAD
git ls-files .github/workflows | grep -v '/mac.yml$' | xargs git rm -q --cached --
git add -f src/bridge_generated.rs src/bridge_generated.io.rs flutter/lib/generated_bridge.dart \
  flutter/lib/generated_bridge.freezed.dart flutter/macos/Runner/bridge_generated.h
commit=$(git commit-tree -m "Noom Remote, based on RustDesk 1.5.5" "$(git write-tree)")
git push --force "$1" "$commit:refs/heads/mac"
