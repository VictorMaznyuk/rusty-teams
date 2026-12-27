#!/usr/bin/env bash
# Fork only. Entry point of the daily desktop build: installed as ~/.local/bin/rusty-teams-desktop-build and
# started by the Windows task "Rusty Teams build". Updates the build checkout to origin/local, then runs
# .fork/desktop-build.sh from it. One run at a time; logs in ~/.local/state/rusty-teams-desktop-build.
set -uo pipefail
DIR=${RUSTY_TEAMS_BUILD_DIR:-$HOME/dev/rusty-teams-desk}
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/rusty-teams-desktop-build
mkdir -p "$STATE"
export LOG="$STATE/build-$(date +%Y%m%d-%H%M).log"
exec 9>"$STATE/lock"
flock -n 9 || { echo "$(date '+%F %T')  another build is running" >>"$STATE/skipped.log"; exit 0; }
ln -sf "$LOG" "$STATE/latest.log"
export GIT_AUTHOR_NAME=fork-sync GIT_AUTHOR_EMAIL=fork-sync@users.noreply.github.com
export GIT_COMMITTER_NAME=fork-sync GIT_COMMITTER_EMAIL=fork-sync@users.noreply.github.com
{
  # This checkout is only for the build: a build that touched tracked files (Cargo.lock) is reset (-f).
  # Run a copy: desktop-build.sh checks out another commit of this checkout while it runs.
  cd "$DIR" && git fetch -q origin && git checkout -q -f --detach origin/local &&
    cp .fork/desktop-build.sh "$STATE/desktop-build.sh" && bash "$STATE/desktop-build.sh"
} >>"$LOG" 2>&1
rc=$?
find "$STATE" -name 'build-*.log' -mtime +14 -delete
exit "$rc"
