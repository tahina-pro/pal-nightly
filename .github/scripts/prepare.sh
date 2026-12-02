#!/usr/bin/env bash
#
# Prepare a PAL nightly release, from a clone of this repository:
#
# 1. Fetch PAL main once and for all: its commit is the one of the whole
#    release. If the latest release of this repository is already that
#    commit, there is nothing to do (proceed=false).
# 2. Fail if the F* nightly that PAL pins (opt/install-fstar.sh) is not the
#    latest F* nightly.
# 3. Name the release after today's date (UTC): tag nightly-<date>.
# 4. Advance the release branch (pal) to the commit, and push it as a new
#    branch pal-<date> too.
#
# Outputs (to $GITHUB_OUTPUT): proceed, sha, fstar, date, tag, branch.
#
# Environment: REPO (owner/name of this repository, required), GH_TOKEN (for
#   the GitHub API), PAL_URL, PAL_BRANCH, FSTAR_NIGHTLY_REPO, RELEASE_BRANCH,
#   REMOTE (the git remote of this repository, default: origin), DRY_RUN=1 (do
#   not push or disable workflows).

set -euo pipefail

: "${REPO:?REPO (owner/name of this repository) is required}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/stdout}"
PAL_URL="${PAL_URL:-https://github.com/FStarLang/pal.git}"
PAL_BRANCH="${PAL_BRANCH:-main}"
FSTAR_NIGHTLY_REPO="${FSTAR_NIGHTLY_REPO:-FStarLang/FStar-nightly}"
RELEASE_BRANCH="${RELEASE_BRANCH:-pal}"
REMOTE="${REMOTE:-origin}"
DRY_RUN="${DRY_RUN:-0}"

output() { echo "$1=$2" >> "$GITHUB_OUTPUT"; }
error() { echo "::error::$*" >&2; exit 1; }

# --- 1. The PAL commit, and the latest release ---------------------------------

git fetch --no-tags "$PAL_URL" "+refs/heads/$PAL_BRANCH:refs/remotes/pal/$PAL_BRANCH"
SHA="$(git rev-parse "refs/remotes/pal/$PAL_BRANCH^{commit}")"
echo "PAL $PAL_BRANCH: $SHA"
output sha "$SHA"

err="$(mktemp)"
trap 'rm -f "$err"' EXIT
if latest="$(gh api "repos/$REPO/releases/latest" --jq .tag_name 2>"$err")"; then
    latest_sha="$(gh api "repos/$REPO/commits/$latest" --jq .sha)"
    echo "Latest release: $latest ($latest_sha)"
elif grep -q 'HTTP 404' "$err"; then
    latest=""
    latest_sha=""
    echo "No release yet"
else
    error "cannot get the latest release of $REPO: $(cat "$err")"
fi
if [[ "$latest_sha" == "$SHA" ]]; then
    echo "::notice::The latest release, $latest, is already PAL $PAL_BRANCH ($SHA): nothing to do."
    output proceed false
    exit 0
fi

# --- 2. The F* nightly ----------------------------------------------------------

FSTAR="$(git show "$SHA:opt/install-fstar.sh" |
    sed -nE 's/.*--nightly.*--version +([0-9]{4}-[0-9]{2}-[0-9]{2}).*/\1/p' | head -1)"
[[ -n "$FSTAR" ]] || error "cannot find the F* nightly version in opt/install-fstar.sh of PAL $SHA"
FSTAR="nightly-$FSTAR"
fstar_latest="$(gh api "repos/$FSTAR_NIGHTLY_REPO/releases/latest" --jq .tag_name)"
echo "F* nightly: $FSTAR in PAL, latest $fstar_latest"
[[ "$FSTAR" == "$fstar_latest" ]] ||
    error "PAL $PAL_BRANCH ($SHA) uses F* $FSTAR, but the latest F* nightly is $fstar_latest"
output fstar "$FSTAR"

# --- 3. The release name --------------------------------------------------------

DATE="$(date -u +%F)"
TAG="nightly-$DATE"
BRANCH="$RELEASE_BRANCH-$DATE"
[[ -z "$(git ls-remote --tags "$REMOTE" "refs/tags/$TAG")" ]] ||
    error "tag $TAG already exists: there is already a nightly release for today"
output date "$DATE"
output tag "$TAG"
output branch "$BRANCH"

# --- 4. The branches ------------------------------------------------------------

# Pushes with a token other than GITHUB_TOKEN trigger PAL's workflows that run
# on push (its CI) in this repository: disable those that are not workflows of
# this repository's default branch (checked out here), once GitHub knows them,
# before the push and after it (with "cancel": also cancel their runs on $SHA,
# which the first push of a workflow triggers).
disable_pal_workflows() {
    [[ "$DRY_RUN" != 1 ]] || return 0
    gh workflow list --repo "$REPO" --all --limit 200 --json id,path,state \
        --jq '.[] | "\(.id) \(.state) \(.path)"' |
    while read -r id state path; do
        if ! git cat-file -e "$SHA:$path" 2>/dev/null || git cat-file -e "HEAD:$path" 2>/dev/null; then
            continue
        fi
        if [[ "$state" == active ]]; then
            echo "Disabling PAL's workflow $path"
            gh workflow disable --repo "$REPO" "$id" || echo "::warning::cannot disable workflow $path"
        fi
        if [[ "${1:-}" == cancel ]]; then
            gh run list --repo "$REPO" --workflow "$id" --commit "$SHA" --json databaseId,status \
                --jq '.[] | select(.status != "completed") | .databaseId' |
            while read -r run; do
                gh run cancel --repo "$REPO" "$run" || echo "::warning::cannot cancel run $run of $path"
            done
        fi
    done
}
disable_pal_workflows

old="$(git ls-remote --heads "$REMOTE" "refs/heads/$RELEASE_BRANCH" | cut -f1)"
old_branch="$(git ls-remote --heads "$REMOTE" "refs/heads/$BRANCH" | cut -f1)"
args=()
refspecs=()
if [[ "$old" != "$SHA" ]]; then
    if [[ -n "$old" ]]; then
        git cat-file -e "$old^{commit}" 2>/dev/null ||
            git fetch --no-tags "$REMOTE" "refs/heads/$RELEASE_BRANCH"
        git merge-base --is-ancestor "$old" "$SHA" ||
            echo "::warning::$RELEASE_BRANCH ($old) is not an ancestor of PAL $PAL_BRANCH ($SHA): force-updating it"
    fi
    args+=("--force-with-lease=refs/heads/$RELEASE_BRANCH:$old")
    refspecs+=("$SHA:refs/heads/$RELEASE_BRANCH")
fi
if [[ -z "$old_branch" ]]; then
    args+=("--force-with-lease=refs/heads/$BRANCH:")
    refspecs+=("$SHA:refs/heads/$BRANCH")
elif [[ "$old_branch" != "$SHA" ]]; then
    error "branch $BRANCH already exists, at $old_branch instead of $SHA"
fi
if [[ ${#refspecs[@]} -gt 0 ]]; then
    [[ "$DRY_RUN" != 1 ]] || args+=(--dry-run)
    git push --atomic "${args[@]}" "$REMOTE" "${refspecs[@]}"
    if [[ "$DRY_RUN" != 1 ]]; then
        sleep 15
        disable_pal_workflows cancel
    fi
fi
output proceed true
