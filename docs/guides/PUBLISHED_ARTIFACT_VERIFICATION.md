# Published Artifact Verification

Run this command with the script from a checkout that has the release tag,
using Bash, a supported PHP version, Composer, Git, tar, and a `diff` that
supports `--no-dereference`, such as GNU diffutils 3.3 or later or the macOS
`diff`. The command fails before it installs anything when `diff` lacks that
option. The script uses the checkout it belongs to, from any working
directory, and the checkout must be owned by the current user, because the
isolated clone reads no `safe.directory` setting. Pass the exact published
version and the full qualified SHA.

```bash
bash scripts/ci/verify-published-artifact.sh "$version" "$qualified_sha"
```

The command fails closed. It checks that tag `v<version>` points to the
qualified SHA, then installs the exact version into a fresh Composer root:

- **Git references.** Before the first Git lookup, the command clears inherited
  repository variables such as `GIT_DIR` and `GIT_REPLACE_REF_BASE` and sets
  `GIT_NO_REPLACE_OBJECTS`, as the historical release verifier does. The tag
  check ignores local replacement objects, and the isolated clone below never
  fetches replacement refs, so a local replacement cannot stand in for the tag
  or the qualified commit.
- **Isolated reference.** The command clones the qualified SHA into a fresh
  checkout from an empty environment, with no system or global Git
  configuration, no system-wide gitattributes (`GIT_CONFIG_NOSYSTEM` and
  `GIT_ATTR_NOSYSTEM`), and no template directory. It builds the reference
  archive and the list of runtime files from that clone. Local configuration
  of the calling checkout, such as `.git/info/attributes` or
  `core.attributesFile`, a system gitattributes file, and a Git template
  cannot drop files from the reference. Export rules committed in the tree
  still apply. The calling checkout may be shallow.
- **Isolation.** Composer starts from an empty environment with its own
  temporary home, cache, and project root. Inherited variables such as
  `COMPOSER`, `COMPOSER_VENDOR_DIR`, `COMPOSER_AUTH`, and proxy settings cannot
  change the manifest, the install path, repository resolution, or the install
  mode. The root disables plugins and scripts, pins Packagist as the only
  repository, and sets `preferred-install` to `dist`.
- **Recorded inputs.** The output records the Composer version and the
  effective `preferred-install`, `vendor-dir`, and repository. The command
  fails when it cannot record the Composer version.
- **Channel and mode.** The channel metadata for the exact version must expose
  a `dist` whose reference is the qualified SHA, and any exposed `source` must
  have the same reference. Every `dist` and `source` entry needs a non-empty
  type, URL, and reference. Composer's `vendor/composer/installed.json` must
  report `installation-source` as `dist`, with the same version and the same
  `dist` and `source` as the channel. `composer.lock` must record the same
  version, `dist`, and `source`. The install path in `installed.json` must
  resolve to the directory that the command compares. A source install,
  including one after a failed dist download, fails. This package has no
  source-only decision record, so a channel without a `dist` also fails.
- **Content.** The installed package must match the Git archive of the
  qualified SHA file for file, in bytes and file type, so a symbolic link
  cannot stand in for a file. File modes are not compared, because dist
  extraction does not keep them reliably. The package must contain the
  required release-facing and consumer files, and bundle no `vendor`
  directory or `composer.lock`. Every file under `src` in the tag's tree must
  also be installed, so an export rule that drops runtime files from both the
  archive and the dist still fails.
- **Qualification contract.** In the same isolated clone, the command runs
  that SHA's own `scripts/ci/verify-release-artifact.sh`. Because the installed
  files equal the archive of that SHA, the structural presentation contract the
  release was qualified under applies to the installed README, CHANGELOG, and
  SECURITY. A release is held to its own contract, not to the one in the
  current checkout. `1.0.0-rc.3` predates the target argument, so its verifier
  receives only the SHA. A tree without this verifier fails.

Because the environment is empty, Composer downloads the GitHub dist without
credentials. If the download is rate limited and Composer falls back to source,
the command fails. Run it again later rather than passing a token through the
environment.

The command prints the evidence to keep: package, version, installation mode,
install path, `dist` and `source` type, URL, and reference, the number of
matching files, and the output of the qualification verifier.

The structural contract is not a semantic review. Review the installed
Composer metadata, README, CHANGELOG, SECURITY, LICENSE, Package Reference,
usage guide, and examples for consistency with the exact version, with no
earlier release presented as current and no false publication claim. Record
the command output, the archive comparison, and any presentation differences. The Consumer
Verification Harness checks runtime behavior separately.

Run the deterministic regressions for this command locally with
`bash scripts/ci/test-published-artifact-verification.sh`. Quality runs the
same command. The test needs no network. Fixture `composer` and `git`
commands on `PATH` stand in for the channel and for a system gitattributes
file, and hand `composer archive` to the real Composer, which must be
installed.

## Recorded result for v1.0.0-rc.3

The result below was recorded with the earlier inline commands of this guide,
on the same reference. It remains the evidence for `v1.0.0-rc.3`.

Composer installed the exact published RC via dist in a clean project on PHP
8.4.27. All 75 files matched the tagged archive, release presentation passed,
and the bundled example ran with the consumer autoloader. See the
[published artifact verification in PR #24](https://github.com/Maatify-ltd/php-return-target/pull/24#issuecomment-6885081427).

The Consumer Verification Harness passed twice on PHP `8.4.27` with sodium.
Each clean Composer project installed the exact `v1.0.0-rc.3` via Packagist dist
at `22100b0581600ee51c89f08f93aaf2662023d994`, and ran the shipped harness with
the project's production autoloader. Both runs passed platform checks and
produced identical results. See the
[Consumer Verification Harness evidence in PR #24](https://github.com/Maatify-ltd/php-return-target/pull/24#issuecomment-6885230488).

## Recorded result for v1.0.0-rc.2

- **Installation and identity — PASS.** On 2026-11-14, the exact Packagist
  version installed in a clean Composer project at
  `vendor/maatify/php-return-target`. Composer reported `installation-source=dist`.
  The dist was the [GitHub ZIP recorded by Composer](https://api.github.com/repos/Maatify/php-return-target/zipball/296475973a13f5a06459145aa1f1fa7209782df3).
  Both source and dist references matched the release tag at
  `296475973a13f5a06459145aa1f1fa7209782df3`.
- **Archive contents — PASS.** The installed tree matched the tagged Git
  archive. The required legal and consumer files were present, with no bundled
  vendor directory or Composer lockfile.
- **Release presentation — NOT PASS against the current standard.** README,
  CHANGELOG and SECURITY identify the correct RC and the install command pins
  it. The immutable README and SECURITY use unqualified publication wording,
  and the archive retains repository URLs from before the organization
  transfer. The checkout updates apply to future archives.
