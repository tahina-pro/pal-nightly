# PAL nightly

Nightly binary packages of [PAL](https://github.com/FStarLang/pal), with F\*
and z3 bundled, for Linux x86_64, macOS (arm64, x86_64) and Windows x86_64:
see the [releases](../../releases).

The [PAL nightly workflow](.github/workflows/nightly.yml) runs daily at 20:17
UTC (or manually, from the Actions tab). It takes the current commit of PAL
`main` (or, when run manually, of the PAL branch, tag or full commit SHA given
as input `ref`), and:

1. stops, successfully, if the latest release is that commit already;
2. takes the [F\* nightly](https://github.com/FStarLang/FStar-nightly/releases)
   that the commit pins (`opt/install-fstar.sh`), `nightly-<date>`, and fails if
   it is not an F\* nightly, or if it is older than the one of the latest
   release;
3. names the release after the date of that F\* nightly, so that PAL
   `nightly-<date>` always bundles F\* `nightly-<date>`: version `<date>`, or
   `<date>.<n>` (n = 1, 2, ...) if that F\* nightly has releases already; tag
   `nightly-<version>`;
4. advances the `pal` branch (the release branch) to that commit, pushes it as
   branch `pal-<version>` too, builds and tests the packages with PAL's scripts
   (as PAL's `package.yml` does), and creates the release, with the sources of
   PAL (`pal-src-<commit>.tar.gz`), tagging the `pal` branch.

A manual run with a `ref` other than `main` makes a pre-release instead:
version `<date>-<commit>` (the first 7 digits of the SHA of PAL) instead of
`<date>`, not checked against the latest release in step 2 (GitHub's latest
release is never a pre-release, so later releases of `main` are not checked
against it either), and on branch `pal-<version>` only, without advancing the
`pal` branch. It fails if there is a pre-release of that commit already.

The macOS x86_64 package is built on an arm64 runner, under Rosetta 2, with
LLVM cross-compiled for x86_64 (cached), since Homebrew no longer supports
macOS on Intel; and only if the F\* nightly has a macOS x86_64 package: if it
does not, the release has no macOS x86_64 package either.

## The `pal` branch

The `pal` branch has no files of PAL: only a git submodule, `pal`, of PAL
(and its `.gitmodules`). Each nightly release adds a commit to it, which
advances the submodule to the released commit of PAL, and tags it (a
pre-release tags such a commit on top of it, on branch `pal-<version>` only).
So GitHub's "Source code" archives of a release do not have PAL's sources, but
the release has them as an asset; or, to get them with git:

```sh
git clone --branch nightly-<version> --recurse-submodules https://github.com/<owner>/pal-nightly.git
```

## Setup

None: the workflow only needs its `GITHUB_TOKEN` (with the Contents write
permission, which the workflow requests), as it pushes only submodule commits
to this repository, and only reads PAL (public). Pushes with `GITHUB_TOKEN`
trigger no workflow.
