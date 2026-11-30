# Release Artifact Verification

Use Bash, Composer, PHP, Git, and tar. The repository's archive verifier takes
an exact Release Candidate version and the full SHA of a candidate commit.

## New release candidate

Run the verifier from a checkout of the candidate, supplying the selected target
and the candidate SHA from main. The result belongs to the candidate's own
verification contract, so `scripts/ci/verify-release-artifact.sh` and
`scripts/ci/check-release-artifact-presentation.php` in the checkout must be
byte-identical to the copies in the candidate SHA, and the verifier must run as
`scripts/ci/verify-release-artifact.sh` in that checkout, not as a copy or a
link elsewhere. The verifier fails before building any archive when it runs
from another place, or when either file differs or is missing from the
candidate.

```bash
bash scripts/ci/verify-release-artifact.sh "$release_target" "$candidate_sha"
```

Dispatch the CI workflow on main with the same exact version in
`release_target`. Quality checks the dispatch SHA and runs the verifier against
it. Confirm that SHA is the selected candidate and record the archive step and
Final Gate outcomes for the same run. Dispatch with an empty input for ordinary
CI. Preview verification on another commit does not qualify a release.

The verifier builds both archives from a fresh clone of the commit. It clears
inherited repository variables such as `GIT_DIR`, and it uses no global or
system Git configuration, no configuration passed through the environment, no
system or user gitattributes file (including `~/.config/git/attributes`), no
template directory, and no replacement objects. It also clears `TAR_OPTIONS`.
Local Git and tar settings cannot shape what is qualified. Export rules
committed in the tree still apply. Because no global configuration is read,
`safe.directory` cannot be set, so run the verifier from a checkout owned by
the current user.

The verifier compares Git and Composer archives against the commit. It checks
runtime bytes, required files, package identity, the README target and
install command, the undated CHANGELOG entry, and the SECURITY RC markers.
The verifier runs the presentation checks on both archives before it decides,
so each archive reports its own result.

### Structural presentation profile

The presentation checks follow a fixed local profile for this package's release
candidates. They match text literally. They do not parse shell, Markdown, or
HTML, and they do not interpret prose.

The README for the candidate must contain:

- the line ``**Release artifact target — `<target>` (Release Candidate)**``
  exactly once;
- the statement ``At qualification, `<target>` is unpublished.`` exactly once;
- one install block, written as exactly these three lines:

  ````text
  ```shell
  composer require maatify/php-return-target:<target>@RC
  ```
  ````

Introduce the install block with a sentence saying that the command resolves
through Packagist after publication. The rendered review checks that sentence.

After removing the install block, the README is split into units at blank
lines. A unit fails when it names both Composer and the full package name
`maatify/php-return-target`, in any letter case, because it may be a competing
install instruction. Composer means the executable or `composer.phar` as a
whole word, so `composer.json` does not count. The package name respects its
boundaries, so `maatify/php-return-target-examples` is a different package.
Write any other instruction that names both in the install block, or reword it
so that the unit names only one of them.

The SECURITY file for the candidate must contain these two lines exactly once:

```text
Release artifact target: `<target>` (Release Candidate).
No Stable release or Stable support line exists.
```

Any other SECURITY line that contains the word Stable, in any letter case,
fails. This includes negated and conditional wording. The profile applies to
this package while it has no Stable support line. It does not apply to the
published SECURITY or README on main, to the historical artifact below, or to
packages with an existing support line.

A structural pass is not qualification. The checks do not show that the
required lines are visible, and they miss wording that avoids the matched
words, such as a synonym for Stable.

### Rendered and semantic review

An independent technical reviewer qualifies the presentation of the same
candidate SHA and target. Review the README, SECURITY, and CHANGELOG extracted
from both archives, or bytes proven identical to them. Confirm that:

- the target marker and the unpublished statement are visible outside code;
- the install block is visible on its own and can be copied as written;
- no other install instruction competes with it;
- the support policy, badges, links, PHP requirements, and license are
  correct for that target.

Each required item must be visible without depending on how a renderer
sanitizes HTML. Reject the presentation when an item sits inside an HTML
comment, a `details` element, an outer code block, or an element that a browser
hides, such as one with `hidden` or `display:none`. GitHub strips those
attributes, so it shows such content that a standard browser hides.

Record the SHA, the target, the archive evidence, the rendering method, and the
result for each item on GitHub. Missing, ambiguous, or failing evidence means
the candidate is not qualified. A structural pass or a passing Final Gate does
not qualify a release on its own.

To check a rendering method, export the regression specimens and render each
one with it:

```bash
RAV_RENDERING_SPECIMENS="$specimen_dir" bash scripts/ci/test-release-artifact-verification.sh
```

Every exported README and SECURITY file passes the structural checks. The
method must qualify every `accept-*` specimen and reject every `reject-*`
specimen. These specimens are a review procedure, not an automated CI check.

## Historical artifact for v1.0.0-rc.3

Run from a current checkout, supplying the path to a separate, clean checkout
of the existing release tag.

```bash
bash scripts/ci/verify-historical-release-artifact.sh "$historical_checkout" \
    1.0.0-rc.3 refs/tags/v1.0.0-rc.3 22100b0581600ee51c89f08f93aaf2662023d994
```

The Historical Release Artifact CI job uses the same guard. It checks the tag
and checkout against the independently recorded
[qualified SHA](https://github.com/Maatify-ltd/php-return-target/pull/24#issuecomment-6885044910),
then runs the verifier from that checkout. The recorded result includes the
target, tag, qualified SHA, and verifier reference.

Run the deterministic release-verification regressions locally with
`bash scripts/ci/test-release-artifact-verification.sh`. Quality runs the same
command. The test creates its own temporary Git and Composer inputs.

Use [Published Artifact Verification](PUBLISHED_ARTIFACT_VERIFICATION.md) to
check the actual Packagist distribution after publication.
