# Release Artifact Verification

Use Bash, Composer, PHP, Git, and tar. The repository's archive verifier takes
an exact Release Candidate version and the full SHA of a candidate commit.

## New release candidate

Run the verifier from the repository checkout, supplying the selected target and
the candidate SHA from main.

```bash
bash scripts/ci/verify-release-artifact.sh "$release_target" "$candidate_sha"
```

Dispatch the CI workflow on main with the same exact version in
`release_target`. Quality checks the dispatch SHA and runs the verifier against
it. Confirm that SHA is the selected candidate and record the archive step and
Final Gate outcomes for the same run. Dispatch with an empty input for ordinary
CI. Preview verification on another commit does not qualify a release.

The verifier compares Git and Composer archives against the commit. It checks
runtime bytes, required files, package identity, the README target and
install command, the undated CHANGELOG entry, and the SECURITY RC markers.
The verifier runs the presentation checks on both archives before it decides,
so each archive reports its own result.

### Presentation contract

The presentation checks follow a fixed local contract for this package's
release candidates. They match text literally. They do not interpret shell
commands or prose, and they reject anything outside the contract.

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

After removing that block, the README is split into units at blank lines. A
unit fails when it contains the word Composer and the full package name
`maatify/php-return-target`, in any letter case. The match respects the name's
boundaries, so `maatify/php-return-target-examples` is a different package. The
word Composer also matches inside `composer.json`. Write any other instruction
that names both in the install block, or reword it so that the unit names only
one of them.

The SECURITY file for the candidate must contain these two lines exactly once:

```text
Release artifact target: `<target>` (Release Candidate).
No Stable release or Stable support line exists.
```

Any other SECURITY line that contains the word Stable, in any letter case,
fails. This includes negated and conditional wording. The contract applies to
this package while it has no Stable support line. It does not apply to the
published SECURITY or README on main, or to the historical artifact below.

Both files must also follow these layout rules, so that the required lines are
visible as written:

- Every code fence is an unindented line of exactly three backticks, optionally
  followed by a language name. Tilde fences, indented fences, and longer
  fences fail. Fences open and close in order and do not nest, and every fence
  closes before the end of the file.
- The README marker and unpublished statement, and both SECURITY lines, are
  outside code fences. The install block opens its own fence.
- Outside code fences, raw HTML is limited to the `div`, `picture`, `source`,
  `img`, and `br` tags, with only the `align`, `media`, `srcset`, `alt`, and
  `src` attributes. Attribute values use double quotes, and each tag closes
  on the line where it starts. HTML comments, declarations, other tags such as `details`, and
  other attributes such as `hidden` or `style` fail. This also applies to
  HTML-like text in prose or inline code, and to autolinks written as
  `<https://...>`. Text inside code fences is not checked for HTML.

The checks cannot prove every claim in these files. They do not render Markdown,
so they miss other ways to hide or obscure the required lines that use only the
allowed syntax. They also miss wording that
avoids the matched words, such as a synonym for Stable, and references resolved
at runtime. Review the extracted release-facing files for the same SHA and
target, including all publication and support wording, PHP requirements, and
license consistency. The semantic review is required and a passing check does
not replace it. Record the semantic review alongside the structural evidence.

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
