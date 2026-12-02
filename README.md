# PAL nightly

Nightly binary packages of [PAL](https://github.com/FStarLang/pal), with F\*
and z3 bundled, for Linux x86_64, macOS (arm64, x86_64) and Windows x86_64:
see the [releases](../../releases).

The [PAL nightly workflow](.github/workflows/nightly.yml) runs daily at 20:17
UTC (or manually, from the Actions tab). It takes the current commit of PAL
`main`, and:

1. stops, successfully, if the latest release is that commit already;
2. fails if that commit does not pin the latest
   [F\* nightly](https://github.com/FStarLang/FStar-nightly/releases)
   (`opt/install-fstar.sh`);
3. names the release after today's date (UTC): tag `nightly-<date>`;
4. advances the `pal` branch (the release branch) to that commit, pushes it as
   branch `pal-<date>` too, builds and tests the packages with PAL's scripts
   (as PAL's `package.yml` does), and creates the release.

## Setup

Reading PAL needs no token (it is public). Writing PAL's commits to this
repository (branches `pal` and `pal-<date>`) does: when they change PAL's own
GitHub workflow files (`.github/workflows/`), GitHub requires the Workflows
permission on this repository, which `GITHUB_TOKEN` never has. Set the
`PAL_NIGHTLY_TOKEN` repository secret to a fine-grained personal access token
(or GitHub App token) for this repository only, with the Contents (read and
write) and Workflows (read and write) permissions; it needs no access to PAL.
Without it, the workflow uses `GITHUB_TOKEN`.

Pushes with such a token trigger PAL's own workflows (its CI) on the pushed
branches: the workflow disables, in this repository, PAL's workflows that GitHub
knows of.
