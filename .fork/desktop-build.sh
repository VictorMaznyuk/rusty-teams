#!/usr/bin/env bash
# Fork only. The daily build on the owner's desktop (WSL), in place of the Local sync workflow:
#   1. rebuilds `local` = upstream main + .fork/patches (.fork/rebuild-local.sh, pushes main and local);
#   2. runs `cargo test` on it;
#   3. builds teams.exe for Windows (scripts/build-windows.sh);
#   4. wraps it in an installer (.fork/windows/installer.nsi, NSIS): it always installs to the same file,
#      %LOCALAPPDATA%\Programs\Rusty Teams\rusty-teams.exe;
#   5. publishes both as the fork release local-<date>-<sha>, each with its SHA-256; keeps the newest $KEEP.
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
# The Windows task starts this through wsl.exe without a login shell: ~/.local/bin (gh) is not on PATH.
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$PATH:/opt/llvm-21/bin"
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

# A task started from Windows gets a soft limit of 1024 open files; the calling tests need more.
ulimit -n "$(ulimit -Hn)" 2>/dev/null || true
say "cargo test (open files: $(ulimit -n))"
# Timing tests (the calling loopback ones) can starve while the whole workspace runs in parallel. A few
# failed tests get one retry, one at a time; the build goes on only when every one of them passes then.
retry_flaky() {
  local failed
  mapfile -t failed < <(grep -E '^test .* \.\.\. FAILED$' "$STATE/test.log" | awk '{print $2}' | sort -u)
  (( ${#failed[@]} > 0 && ${#failed[@]} <= 3 )) || return 1
  cargo test -- --exact --test-threads=1 "${failed[@]}" >"$STATE/test-retry.log" 2>&1 || return 1
  say "cargo test: passed on retry, one at a time: ${failed[*]}"
}
# Upstream tests that are broken on upstream main itself, listed with why in .fork/skip-tests.
skips=()
while read -r name; do skips+=(--skip "$name"); done < <(grep -v '^#' .fork/skip-tests 2>/dev/null | awk 'NF{print $1}')
(( ${#skips[@]} )) && say "cargo test skips $(( ${#skips[@]} / 2 )) test(s) listed in .fork/skip-tests"
if ! cargo test -- --exact "${skips[@]}" >"$STATE/test.log" 2>&1 && ! retry_flaky; then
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

# NSIS without root: unpacked from Ubuntu's packages into ~/.local/opt/nsis on first use.
NSIS=$HOME/.local/opt/nsis
if [[ ! -x "$NSIS/usr/bin/makensis" ]]; then
  debs=$(mktemp -d)
  (cd "$debs" && apt-get download nsis nsis-common >/dev/null 2>&1) &&
    for deb in "$debs"/*.deb; do dpkg -x "$deb" "$NSIS"; done
  rm -rf "$debs"
fi
dist=$(mktemp -d)
asset="rusty-teams-local-$short-windows-amd64.exe"
setup="rusty-teams-local-$short-setup.exe"
cp "$exe" "$dist/$asset"
say "installer"
NSISDIR=$NSIS/usr/share/nsis "$NSIS/usr/bin/makensis" -V2 -DVERSION="$tag" -DEXE="$exe" \
  -DICON="$PWD/crates/app/assets/icon/teams-fast.ico" -DOUTFILE="$dist/$setup" .fork/windows/installer.nsi \
  >"$STATE/installer.log" 2>&1 || report "installer fails on local $short" "makensis failed on $sha:

\`\`\`
$(tail -20 "$STATE/installer.log")
\`\`\`"
(cd "$dist" && sha256sum "$asset" >"$asset.sha256" && sha256sum "$setup" >"$setup.sha256")
notes="local = upstream main + the patch branches below, built from $sha on the owner's desktop.

$(grep -v '^#' .fork/patches)

Install: run $setup (per user, no admin rights), or let update-rusty-teams.ps1 do it. It always installs to
%LOCALAPPDATA%\\Programs\\Rusty Teams\\rusty-teams.exe. The tag has no v prefix, so the app's updater stays off."
gh release delete "$tag" -R "$REPO" --yes --cleanup-tag >/dev/null 2>&1 || true
gh release create "$tag" -R "$REPO" --target "$sha" --title "$tag" --notes "$notes" --latest \
  "$dist/$setup" "$dist/$setup.sha256" "$dist/$asset" "$dist/$asset.sha256" >/dev/null || report "desktop build could not publish $tag" "gh release create $tag failed"
rm -rf "$dist"
say "published $tag"

gh release list -R "$REPO" --limit 100 --json tagName,createdAt \
  --jq "[.[] | select(.tagName | startswith(\"local-\"))] | sort_by(.createdAt) | reverse | .[$KEEP:][] | .tagName" |
  while read -r old; do gh release delete "$old" -R "$REPO" --yes --cleanup-tag && say "removed old release $old"; done

gh issue list -R "$REPO" --state open --search 'in:title "local sync:"' --json number --jq '.[].number' |
  while read -r n; do gh issue close "$n" -R "$REPO" -c "Fixed: $tag is published from $sha." >/dev/null && say "closed issue #$n"; done
say "done"
