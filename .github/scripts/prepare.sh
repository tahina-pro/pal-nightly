#!/usr/bin/env bash
#
# Prepare a PAL nightly release, from a clone of this repository:
#
# 1. Take the commit of PAL main once and for all: it is the one of the whole
#    release. If the latest release of this repository is already that commit
#    (the pal submodule of its tag), there is nothing to do (proceed=false).
# 2. Fail if the F* nightly that PAL pins (opt/install-fstar.sh) is not the
#    latest F* nightly.
# 3. Name the release after today's date (UTC): tag nightly-<date>.
# 4. Advance the release branch (pal: only a submodule, pal, of PAL, and its
#    .gitmodules) to the commit, with a new commit unless it is there already,
#    and push it as a new branch pal-<date> too.
#
# Outputs (to $GITHUB_OUTPUT): proceed, sha (of PAL), fstar, date, tag, branch,
#   commit (of the release branch, to tag).
#
# Environment: REPO (owner/name of this repository, required), GH_TOKEN (for
#   the GitHub API), PAL_URL, PAL_BRANCH, FSTAR_NIGHTLY_REPO, RELEASE_BRANCH,
#   SUBMODULE (the path of the submodule, default: pal), REMOTE (the git remote
#   of this repository, default: origin), DRY_RUN=1 (do not push).

set -euo pipefail

: "${REPO:?REPO (owner/name of this repository) is required}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/stdout}"
PAL_URL="${PAL_URL:-https://github.com/FStarLang/pal.git}"
PAL_BRANCH="${PAL_BRANCH:-main}"
FSTAR_NIGHTLY_REPO="${FSTAR_NIGHTLY_REPO:-FStarLang/FStar-nightly}"
RELEASE_BRANCH="${RELEASE_BRANCH:-pal}"
SUBMODULE="${SUBMODULE:-pal}"
REMOTE="${REMOTE:-origin}"
DRY_RUN="${DRY_RUN:-0}"
export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-github-actions[bot]}"
export GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-41898283+github-actions[bot]@users.noreply.github.com}"
export GIT_COMMITTER_NAME="${GIT_COMMITTER_NAME:-$GIT_AUTHOR_NAME}"
export GIT_COMMITTER_EMAIL="${GIT_COMMITTER_EMAIL:-$GIT_AUTHOR_EMAIL}"

output() { echo "$1=$2" >> "$GITHUB_OUTPUT"; }
error() { echo "::error::$*" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# --- 1. The PAL commit, and the latest release ----------------------------------

SHA="$(git ls-remote "$PAL_URL" "refs/heads/$PAL_BRANCH" | cut -f1)"
[[ -n "$SHA" ]] || error "no branch $PAL_BRANCH in $PAL_URL"
echo "PAL $PAL_BRANCH: $SHA"
output sha "$SHA"

if latest="$(gh api "repos/$REPO/releases/latest" --jq .tag_name 2>"$tmp/err")"; then
    latest_sha="$(gh api "repos/$REPO/contents/$SUBMODULE?ref=$latest" \
        --jq 'select(.type == "submodule") | .sha')"
    echo "Latest release: $latest (PAL ${latest_sha:-unknown})"
elif grep -q 'HTTP 404' "$tmp/err"; then
    latest=""
    latest_sha=""
    echo "No release yet"
else
    error "cannot get the latest release of $REPO: $(cat "$tmp/err")"
fi
if [[ "$latest_sha" == "$SHA" ]]; then
    echo "::notice::The latest release, $latest, is already PAL $PAL_BRANCH ($SHA): nothing to do."
    output proceed false
    exit 0
fi

# --- 2. The F* nightly ------------------------------------------------------------

git fetch --no-tags --depth 1 "$PAL_URL" "$SHA"
FSTAR="$(git show "$SHA:opt/install-fstar.sh" |
    sed -nE 's/.*--nightly.*--version +([0-9]{4}-[0-9]{2}-[0-9]{2}).*/\1/p' | head -1)"
[[ -n "$FSTAR" ]] || error "cannot find the F* nightly version in opt/install-fstar.sh of PAL $SHA"
FSTAR="nightly-$FSTAR"
fstar_latest="$(gh api "repos/$FSTAR_NIGHTLY_REPO/releases/latest" --jq .tag_name)"
echo "F* nightly: $FSTAR in PAL, latest $fstar_latest"
[[ "$FSTAR" == "$fstar_latest" ]] ||
    error "PAL $PAL_BRANCH ($SHA) uses F* $FSTAR, but the latest F* nightly is $fstar_latest"
output fstar "$FSTAR"

# --- 3. The release name ------------------------------------------------------------

DATE="$(date -u +%F)"
TAG="nightly-$DATE"
BRANCH="$RELEASE_BRANCH-$DATE"
[[ -z "$(git ls-remote --tags "$REMOTE" "refs/tags/$TAG")" ]] ||
    error "tag $TAG already exists: there is already a nightly release for today"
output date "$DATE"
output tag "$TAG"
output branch "$BRANCH"

# --- 4. The branches ------------------------------------------------------------------

old="$(git ls-remote --heads "$REMOTE" "refs/heads/$RELEASE_BRANCH" | cut -f1)"
if [[ -n "$old" ]]; then
    git fetch --no-tags "$REMOTE" "refs/heads/$RELEASE_BRANCH"
    old_sha="$(git ls-tree "$old" -- "$SUBMODULE" | awk '$1 == "160000" { print $3 }')"
    [[ -n "$old_sha" ]] || error "$RELEASE_BRANCH ($old) has no submodule $SUBMODULE"
fi
if [[ -n "$old" && "$old_sha" == "$SHA" ]]; then
    COMMIT="$old"
    echo "$RELEASE_BRANCH ($old) is PAL $SHA already"
else
    export GIT_INDEX_FILE="$tmp/index"
    if [[ -n "$old" ]]; then
        git read-tree "$old"
    else
        blob="$(printf '[submodule "%s"]\n\tpath = %s\n\turl = %s\n\tbranch = %s\n' \
            "$SUBMODULE" "$SUBMODULE" "$PAL_URL" "$PAL_BRANCH" | git hash-object -w --stdin)"
        git update-index --add --cacheinfo "100644,$blob,.gitmodules"
    fi
    git update-index --add --cacheinfo "160000,$SHA,$SUBMODULE"
    tree="$(git write-tree)"
    unset GIT_INDEX_FILE
    COMMIT="$(git commit-tree "$tree" ${old:+-p "$old"} \
        -m "PAL nightly $DATE: FStarLang/pal@$SHA" -m "F* $FSTAR")"
    echo "$RELEASE_BRANCH: new commit $COMMIT"
fi
output commit "$COMMIT"

old_branch="$(git ls-remote --heads "$REMOTE" "refs/heads/$BRANCH" | cut -f1)"
args=()
refspecs=()
if [[ "$old" != "$COMMIT" ]]; then
    args+=("--force-with-lease=refs/heads/$RELEASE_BRANCH:$old")
    refspecs+=("$COMMIT:refs/heads/$RELEASE_BRANCH")
fi
if [[ -z "$old_branch" ]]; then
    args+=("--force-with-lease=refs/heads/$BRANCH:")
    refspecs+=("$COMMIT:refs/heads/$BRANCH")
elif [[ "$old_branch" != "$COMMIT" ]]; then
    error "branch $BRANCH already exists, at $old_branch instead of $COMMIT"
fi
if [[ ${#refspecs[@]} -gt 0 ]]; then
    [[ "$DRY_RUN" != 1 ]] || args+=(--dry-run)
    git push --atomic "${args[@]}" "$REMOTE" "${refspecs[@]}"
fi
output proceed true
