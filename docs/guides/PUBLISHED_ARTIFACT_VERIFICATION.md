# Published Artifact Verification

Published Artifact Verification (PAV) runs after exact version `X` is
externally published. It proves that the approved Composer channel serves the
qualified immutable artifact. It consumes the retained evidence of Release
Artifact Verification (RAV) as immutable input. It does not repeat RAV, does
not review the release again, and does not re-qualify the version.

Run it with the script from a checkout that has the release tag, using Bash,
a supported PHP version, Composer, Git, and tar. The script uses the checkout
it belongs to, from any working directory, and the checkout must be owned by
the current user, because the isolated clone reads no `safe.directory`
setting. Pass the exact published version, the full qualified SHA, the retained
RAV evidence file, the SHA-256 of the evidence that the Lead accepted, and a
reference to the Lead's existing acceptance record (for example the URL of the
GitHub comment that records it).

```bash
bash scripts/ci/verify-published-artifact.sh "$version" "$qualified_sha" \
    "$rav_evidence_file" "$accepted_evidence_sha256" "$acceptance_reference"
```

## Input: retained RAV evidence and the recorded acceptance

RAV writes the evidence when it is given a third argument (see
[Release Artifact Verification](RELEASE_ARTIFACT_VERIFICATION.md)). It records
the package, the exact target, the qualified SHA, the SHA-256 of the Git and
Composer archives, the mechanical result of each component, and the SHA-256 of
every file of each archive. Keep that file with the qualification record on
GitHub, together with the Lead's acceptance of it.

The Lead's acceptance is a judgment recorded in the ordinary work record
(CI Workflow Standard §2.6). PAV does not read, parse, or judge it, and it cannot
prove that the acceptance exists: a string given on the command line is not
independent evidence. The two values taken from the record are the digest of the
accepted evidence and a reference to the record. The command reads the evidence file once into its isolated work directory and
uses that snapshot for every check, so the bytes whose digest equals the accepted
digest are the bytes that are validated, matched to the Git archive, and compared
with the installation; a change to the source path during the run does not move
the run to other bytes. It checks that the snapshot is exactly that digest, is
well formed, and names this package, version, and SHA; an empty reference or a malformed digest is refused.

The command's `PASS` is therefore a mechanical result. Published Artifact
Verification as a whole is PASS only when the Lead's existing acceptance of that
evidence digest is recorded with the result; a missing or conflicting acceptance
there means NOT PASS. Evidence that is missing, malformed, incomplete,
duplicated, reordered, or inconsistent, evidence for another package, target, or
SHA, a file that is not the accepted digest, and Git archive evidence that is
not the content of the qualified SHA are all NOT PASS (`evidence`). The
verification never substitutes evidence of another release or an archive it
generates by itself.

## What the command proves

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
  `GIT_ATTR_NOSYSTEM`), and no template directory. The list of runtime files
  and the Git archive that the retained evidence must match come from that clone.
  Local configuration of the calling checkout cannot shape them. Export rules
  committed in the tree still apply. The calling checkout may be shallow.
- **Isolation.** Composer starts from an empty environment with its own
  temporary home, cache, and project root. Inherited variables such as
  `COMPOSER`, `COMPOSER_VENDOR_DIR`, `COMPOSER_AUTH`, and proxy settings cannot
  change the manifest, the install path, repository resolution, or the install
  mode. The root disables plugins and scripts, pins Packagist as the only
  repository, and sets `preferred-install` to `dist`.
- **Recorded inputs.** The output records the Composer version, the effective
  `preferred-install`, `vendor-dir`, and repository, the hash of the retained
  evidence file, the accepted digest, and the acceptance reference. The command does not attribute a
  failure to the channel when it cannot record the Composer version or read the
  controlled configuration: the cause stays `undetermined`.
- **Channel and mode.** The channel metadata for the exact version must expose
  a `dist` whose reference is the qualified SHA, and any exposed `source` must
  have the same reference. Every `dist` and `source` entry needs a non-empty
  type, URL, and reference. Composer's `vendor/composer/installed.json` must
  report `installation-source` as `dist`, with the same version and the same
  `dist` and `source` as the channel. `composer.lock` must record the same
  version, `dist`, and `source`. The install path in `installed.json` must
  resolve to the directory that the command compares. A source install,
  including one after a failed dist download, fails. This package has no
  source-only decision record and no source-only exception, so a channel
  without a `dist` also fails.
- **Content.** Every installed file must match its SHA-256 in the retained
  evidence for the qualified **Composer archive**, no more and no less, so an
  archive that PAV generates by itself cannot stand in for it. A symbolic link
  or special file matches nothing. File modes are not compared, because dist
  extraction does not keep them reliably. The package must contain the
  required release-facing and consumer files, and bundle no `vendor`
  directory or `composer.lock`. Every file under `src` in the tag's tree must
  also be installed, so an export rule that drops runtime files from both the
  archive and the dist still fails.

Because the environment is empty, Composer downloads the GitHub dist without
credentials. If the download is rate limited and Composer falls back to source,
the command fails. Run it again later rather than passing a token through the
environment.

## Result and causes

The command ends with `PASS`, or with `NOT PASS (<cause>)`. A cause is stated
only when the evidence for it was checked first; the order is the evidence and the
accepted digest, the content of the qualified SHA, and only then the channel.

- `evidence`: the retained RAV input is missing, malformed, incomplete,
  inconsistent, for another target, or not the digest the Lead accepted, the
  acceptance inputs are missing or malformed, or the Git archive evidence is not the content of the
  qualified SHA. An altered hash is a fault of the evidence, never proof that
  published content changed.
- `channel`: the evidence is valid and the qualified content is intact at its
  source, but the channel did not serve exactly that content. Examples are
  metadata that cannot be checked against it, a source fallback, a dist that
  lacks a file or has an extra prohibited entry (a directory counts even when it
  is empty), metadata that does not identify the qualified dist installation
  (including one that names another reference), or installed bytes that differ
  from the retained Composer archive hashes. A failing Composer call is never
  classified `channel` from its output (see `undetermined`). Correct the channel and run PAV again, without a new release.
- `undetermined`: the cause cannot be established here. Any failing `composer
  show` or `composer require` is `undetermined`: its output is kept in the log
  but is not read as evidence, because it cannot identify the request, the
  version, or the reason (a message about another version, a missing local
  executable, or a DNS failure read alike). The Lead may settle the cause in the
  ordinary work record from evidence, without requalification. Other examples are a tag that
  is missing or different in this checkout (a local reference that cannot show a
  published fault), a solver, platform, or other local failure, a Composer failure
  that says nothing about the channel, and a local tool or configuration failure.
  The result stays NOT PASS. The command does not declare the version
  unpublished and never moves a tag.

This command never states that the published immutable content is faulty:
channel metadata and a local tag cannot show that, and availability is not
integrity. A published immutable content fault, if established independently
with its own evidence, requires a new exact release under CI Workflow Standard
§§2.6 and 2.7; it is not attributed to Publication State alone.

The command prints the evidence to keep: package, version, installation mode,
install path, `dist` and `source` type, URL, and reference, the Composer version,
and the number of matching files.

PAV does not repeat the semantic review. The Consumer Verification Harness
checks runtime behavior separately, and a passing Harness does not make PAV
pass. The Lead reads the complete raw release-facing files of both archives, not
only README, SECURITY, and CHANGELOG, and records that acceptance.

Run the deterministic regressions for this command locally with
`bash scripts/ci/test-published-artifact-verification.sh`. Quality runs the
same command. The test needs no network. Fixture `composer` and `git`
commands on `PATH` stand in for the channel and for a system gitattributes
file, and hand `composer archive` to the real Composer, which must be
installed. Its retained evidence comes from fixtures built by the test, not
from a live release.

## Recorded result for v1.0.0-rc.5

`1.0.0-rc.5` was published on 2026-12-24. The GitHub Release
[v1.0.0-rc.5](https://github.com/Maatify-ltd/php-return-target/releases/tag/v1.0.0-rc.5)
was published at 11:25:48 UTC and its tag points to the qualified SHA
`0d05909cb724662ff82f6e5456d6d896c8e22d2e`. The Packagist metadata `time` of
`2026-12-24T11:09:01+00:00` is the commit time, not the publication time.

The command passed mechanically with exit 0 on PHP 8.5.13 and Composer 2.11.3:
Composer installed `v1.0.0-rc.5` with `installation-source` `dist` from the
GitHub ZIP at the qualified SHA, the `source` reference was the same SHA, and
all 73 installed files matched the qualified Composer archive. The retained RAV
evidence has the SHA-256
`ffbec20c5711debc30c9192b0151875636e7ee8ab09de2848426529fbe6b0436`, and the
Lead's [recorded acceptance of that evidence](https://github.com/Maatify-ltd/php-return-target/pull/40#issuecomment-8031227319)
is the acceptance reference.

The Consumer Verification Harness passed twice in two independent clean
Composer roots on PHP 8.5.13. Each root installed `v1.0.0-rc.5` from Packagist
with `installation-source` `dist` at the same SHA and ran the unmodified
`verify.php` of the tag with the root's production autoloader. See the
[publication delivery](https://github.com/Maatify-ltd/php-return-target/pull/40#issuecomment-8031325004).

## Recorded result for v1.0.0-rc.4

This result belongs to the verification contract at the tag. The rc.4 archive
contains development-governance assets, which later scripts prohibit, so repeat
this check only with the scripts of the `v1.0.0-rc.4` tag.

`1.0.0-rc.4` was published on 2026-12-11. The GitHub Release
[v1.0.0-rc.4](https://github.com/Maatify-ltd/php-return-target/releases/tag/v1.0.0-rc.4)
was published at 03:34:58 UTC and its tag points to the qualified SHA
`6eeefb0312d7c42534c249831352f7a788919228`. The Packagist metadata `time` of
`2026-12-11T02:57:58+00:00` is the commit time, not the publication time.

The command passed mechanically with exit 0 on PHP 8.5.13 and Composer 2.10.2:
Composer installed `v1.0.0-rc.4` with `installation-source` `dist` from the
GitHub ZIP at `6eeefb0312d7c42534c249831352f7a788919228`, the `source` reference
was the same SHA, and all 91 installed files matched the qualified Composer
archive. The retained RAV evidence has the SHA-256
`992be0c5087d4cdea849688f7b323f1d683beeccb2b55ae54b181d872302eeca`, and the
Lead's [recorded acceptance of that evidence](https://github.com/Maatify-ltd/php-return-target/pull/34#issuecomment-7608655322)
is the acceptance reference. The first attempt reported `NOT PASS (undetermined)`
because the tag was missing from the local checkout; it passed after a read-only
fetch of the tag. See the
[publication delivery](https://github.com/Maatify-ltd/php-return-target/issues/27#issuecomment-7608900610)
and the [evidence completion](https://github.com/Maatify-ltd/php-return-target/issues/27#issuecomment-7608986073).

The Consumer Verification Harness passed twice in two independent clean
Composer roots on PHP 8.5.13. Each root installed `v1.0.0-rc.4` from Packagist
with `installation-source` `dist` at the same SHA and ran the unmodified
`verify.php` of the tag with the root's production autoloader.

The Lead's [final acceptance](https://github.com/Maatify-ltd/php-return-target/issues/27#issuecomment-7609139363)
of the evidence digest and this result records Published Artifact Verification
as PASS for `1.0.0-rc.4`, together with the published Consumer Verification
Harness result of two passes.

## Historical results

`1.0.0-rc.3` and `1.0.0-rc.2` were verified before this contract. Their
recorded results below stay as they are. They are not RC.4 evidence, and this
command does not accept them in place of retained RAV evidence for a new
version.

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
