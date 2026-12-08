# Release Artifact Verification

Use Bash, Composer, PHP, Git, and tar. The repository's archive verifier takes
an exact Release Candidate version and the full SHA of a candidate commit, and
optionally the path where it writes the retained evidence.

Release Artifact Verification (RAV) has two parts. The verifier establishes the
mechanical (`A`) facts. The Lead then reviews the meaning (`B`) of the complete
raw files and evidence and records the acceptance in the ordinary qualification
record on GitHub. RAV is not PASS until the mechanical checks pass **and** the
Lead has recorded that review. The verifier and CI report only the mechanical
outcome and never present themselves as the Lead's judgment.

## New release candidate

Run the verifier from a checkout of the candidate, supplying the selected target
and the candidate SHA from main. The result belongs to the candidate's own
verification contract, so `scripts/ci/verify-release-artifact.sh`,
`scripts/ci/check-release-artifact-presentation.php`, and
`scripts/ci/release-evidence.php` in the checkout must be byte-identical to the
copies in the candidate SHA, and the verifier must run as
`scripts/ci/verify-release-artifact.sh` in that checkout, not as a copy or a
link elsewhere. The verifier fails before building any archive when it runs
from another place, or when any of these files differs or is missing from the
candidate.

```bash
bash scripts/ci/verify-release-artifact.sh "$release_target" "$candidate_sha" "$evidence_file"
```

Dispatch the CI workflow on main with the same exact version in
`release_target`. Quality checks the dispatch SHA, runs the verifier against it,
and prints the retained evidence in the job log. Confirm that SHA is the
selected candidate and record the archive step and Final Gate outcomes for the
same run. Dispatch with an empty input for ordinary CI. Preview verification on
another commit does not qualify a release.

The verifier builds both archives from a fresh clone of the commit. It clears
inherited repository variables such as `GIT_DIR`, and it uses no global or
system Git configuration, no configuration passed through the environment, no
system or user gitattributes file (including `~/.config/git/attributes`), no
template directory, and no replacement objects. It also clears `TAR_OPTIONS`.
Local Git and tar settings cannot shape what is qualified. Export rules
committed in the tree still apply. Because no global configuration is read,
`safe.directory` cannot be set, so run the verifier from a checkout owned by
the current user.

## Mechanical components (`A`)

For both the Git archive and the Composer archive, the verifier checks the
runtime bytes against the commit, the required files and their bytes, the
package identity in `composer.json`, prohibited files (`vendor`,
`composer.lock`, `.git`, editor, secret, and key files), and the exact marker
lines below. It runs the presentation checks on both archives before it
decides, so each archive reports its own result.

For each release presentation obligation of the Library Presentation Standard
(`RP-…`), the output reports which components it established:

| Identifier | Components | Mechanical (`A`) | Lead (`B`) |
|---|---|---|---|
| `RP-MANIFEST`, `RP-FILES`, `RP-DIST`, `RP-CL-STRUCT` | `A` | decided by the verifier | no verdict required |
| `RP-ID-TARGET`, `RP-INSTALL`, `RP-SEC-LIFECYCLE` | `A+B` | marker lines and install line, exact and once | meaning, visibility, and lifecycle wording |
| `RP-NO-FALSE-PUB`, `RP-TIME-SCOPE`, `RP-CL-SEMANTIC` | `B` | none | the whole document in context |

### Marker lines

The checks match text literally. They do not parse shell, Markdown, or HTML,
and they do not interpret prose, so they prove no meaning. This profile applies
to this package while it has no Stable support line. The README for the
candidate must contain:

- the line ``**Release artifact target — `<target>` (Release Candidate)**``
  exactly once;
- the statement ``At qualification, `<target>` is unpublished.`` exactly once;
- the install command line `composer require maatify/php-return-target:<target>@RC`
  exactly once.

The SECURITY file for the candidate must contain these two lines exactly once:

```text
Release artifact target: `<target>` (Release Candidate).
No Stable release or Stable support line exists.
```

The CHANGELOG must contain the exact undated `<target>` section directly below
`[Unreleased]`, once.

### Retained evidence

When it passes, the verifier writes the evidence file: the package, the exact
target, the candidate SHA, the SHA-256 of the Git archive and the Composer
archive, and the SHA-256 of every file of each archive. A failed verification
writes none. Keep the file, or the CI log that printed it, with the qualification
record. Published Artifact Verification consumes it, together with the
Lead's acceptance. Evidence for another candidate, target, or SHA is never
reused.

## Lead review (`B`)

The Lead reads the complete raw README, SECURITY, and CHANGELOG from both
archives (or bytes proven identical to them) together with the verifier output,
decides the meaning for each `B` component, and checks Publication State and
the supported-line claims against their authoritative sources:

- the target marker and the unpublished statement are visible outside code;
- the install target is visible, copyable as written, and no other
  instruction or text competes with it or presents an earlier release as
  current;
- the support policy, badges, links, PHP requirements, and license are
  correct for that target, and nothing says the target is published, latest, or
  supported before publication;
- retained live or current facts about earlier versions are time-scoped, and
  the CHANGELOG allocation and `[Unreleased]` boundary are correct.

Each required item must be visible without depending on how a renderer
sanitizes HTML. Look for items inside an HTML comment, a `details` element, an
outer code block, or an element that a browser hides, such as one with `hidden`
or `display:none`. GitHub strips those attributes, so it shows such content that
a standard browser hides. A regex or keyword search does not establish meaning.

The Lead records the acceptance in the ordinary work record for the exact
package, target, and candidate SHA, identifying the reviewed files, the hashes,
the applicable verdicts, and the verification results. No separate record
format, credential, reviewer designation, or proof of identity is needed. A
structural pass or a passing Final Gate does not qualify a release on its own.

To help check a rendering method, export the regression specimens and render
each one with it:

```bash
RAV_RENDERING_SPECIMENS="$specimen_dir" bash scripts/ci/test-release-artifact-verification.sh
```

Every exported README and SECURITY file passes the mechanical checks. A
rendering that qualifies every `accept-*` specimen and rejects every `reject-*`
specimen is a reasonable aid for the Lead. The specimens are not an automated CI
check and no reviewer procedure is required.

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

The historical result is separate from the retained evidence of a new target.
Historical evidence does not qualify RC.4, and RC.3 needs no retroactive hashes.

Run the deterministic release-verification regressions locally with
`bash scripts/ci/test-release-artifact-verification.sh`. Quality runs the same
command. The test creates its own temporary Git and Composer inputs.

Use [Published Artifact Verification](PUBLISHED_ARTIFACT_VERIFICATION.md) to
check the actual Packagist distribution after publication. It consumes the
retained evidence and the Lead's acceptance.
