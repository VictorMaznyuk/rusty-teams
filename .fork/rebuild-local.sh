#!/usr/bin/env bash
# Rebuilds the fork's `local` branch: upstream main + the fork's own files (.fork/, local-sync.yml) + every
# branch listed in .fork/patches, cherry-picked in order. Mirrors `main` to upstream main. Fork only.
#
#   bash .fork/rebuild-local.sh            # rebuild and push (CI and by hand)
#   DRY_RUN=1 bash .fork/rebuild-local.sh  # rebuild in a scratch worktree, push nothing
#   PATCHES="feat/a feat/b" DRY_RUN=1 …    # try another patch list instead of .fork/patches
#
# Prints one status line: UNCHANGED, CHANGED <sha> or CONFLICT <branch> <commit> followed by the files.
# Exit codes: 0 unchanged or rebuilt, 3 conflict (nothing pushed, the old `local` stays), 2 setup error.
set -euo pipefail

UPSTREAM_REMOTE=${UPSTREAM_REMOTE:-upstream}
ORIGIN_REMOTE=${ORIGIN_REMOTE:-origin}
UPSTREAM_REPO=${UPSTREAM_REPO:-danieldaeschle/rusty-teams}
FORK_OWNER=${FORK_OWNER:-VictorMaznyuk}
FORK_PATHS=(.fork .github/workflows/local-sync.yml)

out() { [[ -n "${GITHUB_OUTPUT:-}" ]] && echo "$1" >>"$GITHUB_OUTPUT"; return 0; }

git remote get-url "$UPSTREAM_REMOTE" >/dev/null 2>&1 || { echo "setup: no remote $UPSTREAM_REMOTE" >&2; exit 2; }
git fetch -q "$UPSTREAM_REMOTE" main
git fetch -q "$ORIGIN_REMOTE"
base=$(git rev-parse "$UPSTREAM_REMOTE/main")
old=$(git rev-parse "$ORIGIN_REMOTE/local")

work=$(mktemp -d)
git worktree add -q --detach "$work" "$base"
trap 'git worktree remove --force "$work" >/dev/null 2>&1 || true' EXIT
cd "$work"

git checkout -q "$old" -- "${FORK_PATHS[@]}"
git commit -q -m "chore(fork): fork maintenance files, local only"

merged() {  # 1 when the branch's pull request to upstream is merged
  [[ -n "${GH_TOKEN:-}" ]] || return 1
  local n
  n=$(gh api "repos/$UPSTREAM_REPO/pulls?state=closed&head=$FORK_OWNER:$1" --jq '[.[] | select(.merged_at)] | length' 2>/dev/null) || return 1
  [[ "$n" -gt 0 ]]
}

dropped=()
applied=()
while read -r branch; do
  [[ -z "$branch" || "$branch" == \#* ]] && continue
  if merged "$branch"; then
    dropped+=("$branch")
    continue
  fi
  git rev-parse -q --verify "$ORIGIN_REMOTE/$branch" >/dev/null || { echo "setup: no branch $ORIGIN_REMOTE/$branch" >&2; exit 2; }
  # Commits of this branch that are neither in upstream nor already applied here: a branch stacked on another
  # patch branch (fix/teams-links-in-app on feat/open-message-link) brings only its own commits, also when it
  # carries rebased copies of the other branch's commits (--cherry-pick drops a commit whose diff is in HEAD).
  for commit in $(git rev-list --reverse --no-merges --cherry-pick --right-only \
      "HEAD...$ORIGIN_REMOTE/$branch" "^$base" "${applied[@]/#/^}"); do
    if ! git cherry-pick -x "$commit" >/dev/null 2>&1; then
      files=$(git diff --name-only --diff-filter=U | tr '\n' ' ')
      if [[ -z "$files" ]] && git diff --cached --quiet; then   # already in upstream: nothing left to apply
        git cherry-pick --skip >/dev/null 2>&1 || git cherry-pick --abort >/dev/null 2>&1 || true
        continue
      fi
      git cherry-pick --abort >/dev/null 2>&1 || true
      echo "CONFLICT $branch $(git rev-parse --short "$commit") $files"
      out "status=conflict"; out "branch=$branch"; out "commit=$(git rev-parse --short "$commit")"; out "files=$files"
      exit 3
    fi
  done
  applied+=("$ORIGIN_REMOTE/$branch")
done < <(if [[ -n "${PATCHES:-}" ]]; then tr ' ' '\n' <<<"$PATCHES"; else cat .fork/patches; fi)

if [[ ${#dropped[@]} -gt 0 ]]; then
  for branch in "${dropped[@]}"; do
    grep -vxF "$branch" .fork/patches >.fork/patches.new || true
    mv .fork/patches.new .fork/patches
  done
  git add .fork/patches
  git commit -q -m "chore(fork): drop patches merged upstream: ${dropped[*]}"
fi

# Settings > About lists what this build adds (packaging/build-notes.txt, read by crates/app/build.rs once
# feat/custom-build-notes is in). One line per applied patch: title and link from .fork/notes, else the branch.
notes_file=packaging/build-notes.txt
: >"$notes_file"
while read -r branch; do
  [[ -z "$branch" || "$branch" == \#* ]] && continue
  line=$(grep -m1 "^$branch |" .fork/notes 2>/dev/null || true)
  if [[ -n "$line" ]]; then
    echo "${line#*| }" >>"$notes_file"
  else
    echo "$branch | https://github.com/$FORK_OWNER/rusty-teams/tree/$branch" >>"$notes_file"
  fi
done < <(if [[ -n "${PATCHES:-}" ]]; then tr ' ' '\n' <<<"$PATCHES"; else cat .fork/patches; fi)
git add "$notes_file"
git diff --cached --quiet || git commit -q -m "chore(fork): build notes for Settings > About, local only"

new=$(git rev-parse HEAD)
same_tree=$([[ "$(git rev-parse "$new^{tree}")" == "$(git rev-parse "$old^{tree}")" ]] && echo 1 || echo 0)
on_base=$(git merge-base --is-ancestor "$base" "$old" && echo 1 || echo 0)
if [[ "$same_tree" == 1 && "$on_base" == 1 ]]; then
  echo "UNCHANGED"
  out "status=unchanged"; out "sha=$old"
  exit 0
fi
if [[ -z "${DRY_RUN:-}" ]]; then
  git push -q "$ORIGIN_REMOTE" "$base:refs/heads/main"
  git push -q --force-with-lease="local:$old" "$ORIGIN_REMOTE" "$new:refs/heads/local"
fi
echo "CHANGED $new${dropped:+ dropped: ${dropped[*]}}"
out "status=changed"; out "sha=$new"; out "base=$base"
