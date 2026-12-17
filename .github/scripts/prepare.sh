#!/usr/bin/env bash
#
# Prepare a PAL nightly release, from a clone of this repository:
#
# 1. Take the commit of PAL main (or of PAL_REF) once and for all: it is the
#    one of the whole release. If the latest release of this repository is
#    already that commit (the pal submodule of its tag), there is nothing to do
#    (proceed=false). If PAL_REF is not main, the release is a pre-release:
#    GitHub's latest release, against which releases are checked, is never a
#    pre-release.
# 2. Take the F* nightly that PAL pins (opt/install-fstar.sh), nightly-<date>:
#    fail if it is not an F* nightly release, or, unless the release is a
#    pre-release, if it is older than the one that the latest release pins
#    (the versions would go backwards). Tell
#    whether it has a macOS x86_64 package (F* sometimes fails to build it),
#    without which the release has no macOS x86_64 package either.
# 3. Name the release after the date of that F* nightly, so that PAL
#    nightly-<date> always bundles F* nightly-<date>, whenever the release is
#    made and whenever F* nightlies come out: version <date>, or <date>.<n>
#    (n = 1, 2, ...) if there are releases of that F* nightly already; tag
#    nightly-<version>. A pre-release is <date>-<commit> instead of <date>
#    (<commit>: the first 7 digits of the SHA of PAL), so as not to take the
#    names of the releases of main; and fail if there is one of the commit
#    already (the pal submodule of the tag of a <date>-<commit>[.<n>]).
# 4. Advance the release branch (pal: only a submodule, pal, of PAL, and its
#    .gitmodules) to the commit, with a new commit unless it is there already,
#    and push it as a new branch pal-<version> too. A pre-release does not
#    advance the release branch: its commit, on top of the release branch, is
#    only on branch pal-<version>. Since there is no tag nightly-<version>
#    yet, an existing branch pal-<version> is left over from a run that failed
#    before releasing: overwrite it.
#
# Outputs (to $GITHUB_OUTPUT): proceed, ref (PAL_REF), prerelease (true or
#   false), sha (of PAL), fstar, macos_x86_64 (true if the F* nightly has a macOS x86_64 package, false
#   otherwise), version, tag, branch, commit (of the release branch, to tag).
#
# Environment: REPO (owner/name of this repository, required), GH_TOKEN (for
#   the GitHub API), PAL_URL, PAL_BRANCH (the branch that the submodule
#   tracks, default: main), PAL_REF (the branch, tag or full commit SHA of PAL
#   to release, default: PAL_BRANCH), FSTAR_NIGHTLY_REPO, RELEASE_BRANCH,
#   SUBMODULE (the path of the submodule, default: pal), REMOTE (the git remote
#   of this repository, default: origin), DRY_RUN=1 (do not push).

set -euo pipefail

: "${REPO:?REPO (owner/name of this repository) is required}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/stdout}"
PAL_URL="${PAL_URL:-https://github.com/FStarLang/pal.git}"
PAL_BRANCH="${PAL_BRANCH:-main}"
PAL_REF="${PAL_REF:-$PAL_BRANCH}"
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

# A branch, a tag or a full commit SHA (git fetch resolves them), not a refspec.
[[ "$PAL_REF" =~ ^[0-9a-f]{40}$ ]] || git check-ref-format --allow-onelevel "$PAL_REF" ||
    error "PAL_REF ($PAL_REF) is neither a branch or tag name nor a full commit SHA"
[[ "$PAL_REF" != [-+]* ]] || error "PAL_REF ($PAL_REF) cannot begin with - or +"
git fetch --no-tags --depth 1 "$PAL_URL" "$PAL_REF" ||
    error "no branch, tag or commit $PAL_REF in $PAL_URL"
SHA="$(git rev-parse --verify "FETCH_HEAD^{commit}")"
echo "PAL $PAL_REF: $SHA"
output ref "$PAL_REF"
if [[ "$PAL_REF" == "$PAL_BRANCH" ]]; then
    PRERELEASE=false
else
    PRERELEASE=true
    echo "Pre-release: $PAL_REF is not $PAL_BRANCH"
fi
output prerelease "$PRERELEASE"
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
    echo "::notice::The latest release, $latest, is already PAL $PAL_REF ($SHA): nothing to do."
    output proceed false
    exit 0
fi

# --- 2. The F* nightly ------------------------------------------------------------

# The date of the F* nightly that PAL commit $1 pins.
fstar_date() {
    git fetch --no-tags --depth 1 "$PAL_URL" "$1" >&2
    git show "$1:opt/install-fstar.sh" |
        sed -nE 's/.*--nightly.*--version +([0-9]{4}-[0-9]{2}-[0-9]{2}).*/\1/p' | head -1
}

FSTAR_DATE="$(fstar_date "$SHA")"
[[ -n "$FSTAR_DATE" ]] || error "cannot find the F* nightly version in opt/install-fstar.sh of PAL $SHA"
FSTAR="nightly-$FSTAR_DATE"
echo "F* nightly: $FSTAR"
fstar_assets="$(gh api "repos/$FSTAR_NIGHTLY_REPO/releases/tags/$FSTAR" --jq '.assets[].name')" ||
    error "PAL $PAL_REF ($SHA) uses F* $FSTAR, which is not a release of $FSTAR_NIGHTLY_REPO"
if grep -qxF fstar-Darwin-x86_64.tar.gz <<<"$fstar_assets"; then
    MACOS_X86_64=true
else
    MACOS_X86_64=false
    echo "::warning::F* $FSTAR has no macOS x86_64 package: the release will have none either."
fi
if [[ -n "$latest_sha" && "$PRERELEASE" == false ]]; then
    latest_fstar_date="$(fstar_date "$latest_sha")"
    [[ -n "$latest_fstar_date" ]] ||
        error "cannot find the F* nightly version in opt/install-fstar.sh of PAL $latest_sha (release $latest)"
    echo "The latest release, $latest, uses F* nightly-$latest_fstar_date"
    [[ ! "$FSTAR_DATE" < "$latest_fstar_date" ]] ||
        error "PAL $PAL_REF ($SHA) uses F* $FSTAR, older than nightly-$latest_fstar_date of the latest release, $latest"
fi
output fstar "$FSTAR"
output macos_x86_64 "$MACOS_X86_64"

# --- 3. The release name ------------------------------------------------------------

base="$FSTAR_DATE"
[[ "$PRERELEASE" == false ]] || base="$FSTAR_DATE-${SHA:0:7}"
VERSION="$base"
n=0
while [[ -n "$(git ls-remote --tags "$REMOTE" "refs/tags/nightly-$VERSION")" ]]; do
    if [[ "$PRERELEASE" == true ]]; then
        git fetch --no-tags --depth 1 "$REMOTE" "refs/tags/nightly-$VERSION"
        tag_sha="$(git ls-tree FETCH_HEAD -- "$SUBMODULE" | awk '$1 == "160000" { print $3 }')"
        [[ "$tag_sha" != "$SHA" ]] ||
            error "PAL $PAL_REF ($SHA) has a pre-release already: nightly-$VERSION"
    fi
    n=$((n + 1))
    VERSION="$base.$n"
done
TAG="nightly-$VERSION"
BRANCH="$RELEASE_BRANCH-$VERSION"
echo "Release: $TAG"
output version "$VERSION"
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
    from=""
    [[ "$PAL_REF" == "$SHA" ]] || from=" ($PAL_REF)"
    COMMIT="$(git commit-tree "$tree" ${old:+-p "$old"} \
        -m "PAL nightly $VERSION: FStarLang/pal@$SHA$from" -m "F* $FSTAR")"
    echo "New commit on top of $RELEASE_BRANCH: $COMMIT"
fi
output commit "$COMMIT"

old_branch="$(git ls-remote --heads "$REMOTE" "refs/heads/$BRANCH" | cut -f1)"
args=()
refspecs=()
if [[ "$PRERELEASE" == false && "$old" != "$COMMIT" ]]; then
    args+=("--force-with-lease=refs/heads/$RELEASE_BRANCH:$old")
    refspecs+=("$COMMIT:refs/heads/$RELEASE_BRANCH")
fi
if [[ -z "$old_branch" ]]; then
    args+=("--force-with-lease=refs/heads/$BRANCH:")
    refspecs+=("$COMMIT:refs/heads/$BRANCH")
elif [[ "$old_branch" != "$COMMIT" ]]; then
    echo "::notice::Overwriting branch $BRANCH ($old_branch), left over from a run that failed before releasing $TAG"
    args+=("--force-with-lease=refs/heads/$BRANCH:$old_branch")
    refspecs+=("$COMMIT:refs/heads/$BRANCH")
fi
if [[ ${#refspecs[@]} -gt 0 ]]; then
    [[ "$DRY_RUN" != 1 ]] || args+=(--dry-run)
    git push --atomic "${args[@]}" "$REMOTE" "${refspecs[@]}"
fi
output proceed true
