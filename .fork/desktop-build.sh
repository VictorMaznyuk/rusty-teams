#!/usr/bin/env bash
# Fork only. The daily build on the owner's desktop (WSL), in place of the Local sync workflow:
#   1. rebuilds `local` = upstream main + .fork/patches (.fork/rebuild-local.sh, pushes main and local);
#   2. runs `cargo test` on it;
#   3. builds teams.exe for Windows (scripts/build-windows.sh);
#   4. publishes it as the fork release local-<date>-<sha>, with its SHA-256; keeps the newest $KEEP.
# A failed step opens (or comments on) the fork issue "local sync: …"; update-rusty-teams.ps1 on Windows
# shows it as a notification. A good build closes those issues.
#
# Started by the Windows task "Rusty Teams build" (register-build-task.ps1) through
# ~/.local/bin/rusty-teams-desktop-build, which updates the checkout and runs this file.
#   FORCE=1 …   build and release even when local did not change and its release exists
set -uo pipefail

REPO=${REPO:-VictorMaznyuk/rusty-teams}
KEEP=${KEEP:-7}
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/rusty-teams-desktop-build
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$PWD/target}
export PATH="$HOME/.cargo/bin:$PATH:/opt/llvm-21/bin"
export GH_TOKEN=${GH_TOKEN:-$(gh auth token)}
mkdir -p "$STATE"
LOG=${LOG:-$STATE/latest.log}

say() { echo "$(date '+%F %T')  $*"; }

# One issue per failure kind: a repeat comments on the open one.
report() {
  local title="local sync: $1" body="$2
Log on the desktop: $LOG"
  local open
  open=$(gh issue list -R "$REPO" --state open --search "in:title \"$title\"" --json number --jq '.[0].number')
  if [[ -n "$open" ]]; then gh issue comment "$open" -R "$REPO" --body "$body" >/dev/null
  else gh issue create -R "$REPO" --title "$title" --body "$body" >/dev/null; fi
  say "FAILED: $1"
  exit 1
}

say "start in $PWD"
bash .fork/rebuild-local.sh >"$STATE/rebuild.log" 2>&1; rc=$?
status=$(tail -1 "$STATE/rebuild.log")
say "rebuild: $status (exit $rc)"
case "$rc" in
  0) ;;
  3) set -- $status
     report "$2 no longer applies to upstream main" \
       "Commit $3 of \`$2\` conflicts with upstream main in: ${*:4}

The previous \`local\` build stays in use. Rebase the branch on upstream main, resolve, push it; the next daily build picks it up." ;;
  *) report "desktop build could not rebuild local" "rebuild-local.sh: $status (exit $rc)" ;;
esac

git fetch -q origin
sha=$(git rev-parse origin/local); short=${sha:0:7}
tag="local-$(date -u +%Y%m%d)-$short"
if [[ -z "${FORCE:-}" ]] && gh release list -R "$REPO" --limit 30 --json tagName --jq '.[].tagName' | grep -q -- "-$short$"; then
  say "local $short already has a release; nothing to do"
  exit 0
fi

git checkout -q -f --detach "$sha" || report "desktop build could not check out $short" "git checkout $sha failed"

say "cargo test"
if ! cargo test >"$STATE/test.log" 2>&1; then
  report "tests fail on local $short" "\`cargo test\` failed on $sha:

\`\`\`
$(grep -E '^error|FAILED|panicked at' "$STATE/test.log" | head -20)
\`\`\`"
fi

# Shader compilation runs fxc on Windows through WSL interop, which times out now and then
# (UtilAcceptVsock): such a failure is retried, the cargo build resumes where it stopped.
built=
for attempt in 1 2 3 4; do
  say "Windows build (attempt $attempt)"
  # TEAMS_BUILD_NAME: Settings > About shows the release tag as the custom build's name.
  if TEAMS_BUILD_NAME="$tag" scripts/build-windows.sh crates/app teams >"$STATE/build.log" 2>&1; then built=1; break; fi
  grep -q 'UtilAcceptVsock' "$STATE/build.log" || break
  sleep 60
done
if [[ -z "$built" ]]; then
  report "Windows build fails on local $short" "scripts/build-windows.sh failed on $sha:

\`\`\`
$(grep -E '^error' "$STATE/build.log" | head -20)
\`\`\`"
fi
exe=$CARGO_TARGET_DIR/x86_64-pc-windows-msvc/release/teams.exe
[[ -f "$exe" ]] || report "Windows build fails on local $short" "no $exe after the build"

dist=$(mktemp -d)
asset="rusty-teams-local-$short-windows-amd64.exe"
cp "$exe" "$dist/$asset"
(cd "$dist" && sha256sum "$asset" >"$asset.sha256")
notes="local = upstream main + the patch branches below, built from $sha on the owner's desktop.

$(grep -v '^#' .fork/patches)

Install with update-rusty-teams.ps1. The tag has no v prefix, so the app's updater stays off."
gh release delete "$tag" -R "$REPO" --yes --cleanup-tag >/dev/null 2>&1 || true
gh release create "$tag" -R "$REPO" --target "$sha" --title "$tag" --notes "$notes" --latest \
  "$dist/$asset" "$dist/$asset.sha256" >/dev/null || report "desktop build could not publish $tag" "gh release create $tag failed"
rm -rf "$dist"
say "published $tag"

gh release list -R "$REPO" --limit 100 --json tagName,createdAt \
  --jq "[.[] | select(.tagName | startswith(\"local-\"))] | sort_by(.createdAt) | reverse | .[$KEEP:][] | .tagName" |
  while read -r old; do gh release delete "$old" -R "$REPO" --yes --cleanup-tag && say "removed old release $old"; done

gh issue list -R "$REPO" --state open --search 'in:title "local sync:"' --json number --jq '.[].number' |
  while read -r n; do gh issue close "$n" -R "$REPO" -c "Fixed: $tag is published from $sha." >/dev/null && say "closed issue #$n"; done
say "done"
