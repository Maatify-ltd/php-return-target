# Release Artifact Verification

Use Bash, Composer, PHP, Git, and tar. The repository's archive verifier takes
an exact Release Candidate version and the full SHA of a candidate commit, and
optionally the path where it writes the retained evidence. That path must not
exist yet; the verifier refuses an existing file and writes the evidence only
after every mechanical check passed, so a failed run leaves none.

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
copies in the candidate SHA, and the verifier must run from the
`scripts/ci` directory of that checkout. The guarantee is about the bytes that
run: the file that Bash actually runs is compared with the candidate's
verifier, so a copy elsewhere, or a saved copy with other bytes beside the
canonical file, is refused. The verifier fails before
building any archive when it runs from another place, or when any of these
files differs or is missing from the candidate.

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
template directory, and no replacement objects. It also clears `TAR_OPTIONS` and
runs Composer from an empty environment with an isolated home, so inherited
`COMPOSER*` variables cannot shape the Composer archive.
Local Git, tar, and Composer settings cannot shape what is qualified. Export rules
committed in the tree still apply. Because no global configuration is read,
`safe.directory` cannot be set, so run the verifier from a checkout owned by
the current user.

## Mechanical components (`A`)

For both the Git archive and the Composer archive, the verifier checks that the
runtime tree and the required files are regular files, never symbolic links,
with the same bytes as the commit; the package name in `composer.json` and the
absence of a committed `version`; prohibited entries, files or directories even
when empty, anywhere in the archive (`vendor`, `composer.lock`, `.git`, `.idea`,
`.env`, `.env.*`, `auth.json`, `*.pem`, `*.key`, and the development-governance
assets `.agents`, `.claude`, `AGENTS.md`, `CLAUDE.md`, and
`php-engineering-standards`; one list serves the verifier,
the retained evidence, and Published Artifact Verification); and the facts below.
The committed `.gitattributes` keeps this repository's governance assets out of
both archives, while they stay in Git. It runs the
presentation checks on both archives before it decides, so each archive reports
its own result. A symbolic link, special file, unreadable file, or a path that
the line-oriented evidence cannot represent (such as one with a control
character) fails closed, because the evidence cannot retain it. The verifier
validates the evidence with the same reader that Published Artifact Verification
uses before it writes or reports anything, so it never reports a mechanical
PASS for evidence that reader would refuse.

For each release presentation obligation of the Library Presentation Standard
(`RP-…`), the output reports which components it established:

| Identifier | Components | Mechanical (`A`) | Lead (`B`) |
|---|---|---|---|
| `RP-MANIFEST`, `RP-FILES`, `RP-DIST`, `RP-CL-STRUCT` | `A` | decided by the verifier | no verdict required |
| `RP-ID-TARGET`, `RP-INSTALL`, `RP-SEC-LIFECYCLE` | `A+B` | marker lines and install line, exact and once | meaning, visibility, and lifecycle wording |
| `RP-NO-FALSE-PUB`, `RP-TIME-SCOPE`, `RP-CL-SEMANTIC` | `B` | none | the whole document in context |

### Mechanical facts

The checks match exact lines. They interpret no prose and require no wording or
keyword, so they prove no meaning: whether a statement such as "unpublished" is
present, true, visible, or correctly scoped is the Lead's review (`B`). The
README for the candidate must contain these two lines, each exactly once:

- ``**Release artifact target — `<target>` (Release Candidate)**``
- `composer require maatify/php-return-target:<target>@RC`

The SECURITY file for the candidate must contain these two lines exactly once:

```text
Release artifact target: `<target>` (Release Candidate).
No Stable release or Stable support line exists.
```

The CHANGELOG must contain a real undated `## [<target>]` heading, once, as the
first release section: first among the level-2 headings, or directly below
`## [Unreleased]` when that heading is present. `[Unreleased]` is required only
when unallocated changes are represented and may be omitted or kept empty
otherwise (Library Presentation §15), so the check accepts both and does not
decide whether it was correctly kept or omitted; the Lead's review (`B`) does.
When the heading is present anywhere, it must be the first level-2 heading and
appear once: a copy after the target or between sections is not an omission and
is rejected.
The check reads the CHANGELOG with the maintained CommonMark parser
(`league/commonmark`, Core only) and takes heading text only from the
document-level level-2 headings of the parsed document. Text that is only
mentioned is therefore neither counted nor rejected: fenced or indented code, a
code span, escaped text, an HTML comment, a list item, or a block quote. A
heading, list item, or block quote followed by a thematic break (`---`) is not a
setext heading; a paragraph followed by `---` is, with its whole text. An ATX
heading may end with a closing sequence of hashes that follows a space or tab
(`## [x] ##`), so `## [x]#` is the text `[x]#`, not the exact target. Another
release section before the target, a dated or duplicated target heading, or a
document whose only headings are not document-level has no valid section. Raw
HTML is checked only for an `<h2>` start tag in the HTML blocks and inline tags
that the parser identifies, not analysed as HTML: such a heading cannot be placed,
so uniqueness and position cannot be proven and the check does not pass that
CHANGELOG. This is deliberately conservative. The Lead's
review (`B`) reads the raw file for anything the check cannot place.

The parser is a development dependency of this repository and is not a runtime
requirement of the package or of its consumers. Run `composer install` in the
candidate checkout before the verifier. The verifier reads the dependency
declaration from the candidate commit's own `composer.json`, requires the
installed version in this checkout to satisfy it, and stops, with no mechanical
PASS, when the declaration, the installation, or the version is missing or does
not match. It prints the installed parser version and source reference.

### Retained evidence

When it passes, the verifier writes the evidence file: the package, the exact
target, the candidate SHA, the SHA-256 of the Git archive and the Composer
archive, the mechanical result of each `A` component, and the SHA-256 of every
file of each archive. Keep the file, or the CI log that printed it, with the
qualification record, and name its SHA-256 in the Lead's acceptance record.
The evidence is completed and verified in a staging file that the run creates
exclusively beside the destination, and then published under the exact final
name without overwriting anything (a hard link made through PHP, which does not
treat an existing directory as a place for the file). A failed or partial write
leaves nothing at the destination. Only the run's own staging file is removed: a
path that exists, is a directory, or appears while the verifier runs is left as
it is, and the run is not a PASS. Success is reported only when the published
bytes hash to the evidence of that run. Published Artifact Verification
consumes the evidence together with that digest
and fails closed on evidence that is malformed, incomplete,
duplicated, reordered, internally inconsistent, or not the content of the
qualified SHA. Evidence for another candidate, target, or SHA is never reused.

## Lead review (`B`)

The Lead reads the complete raw release-facing files of both archives (or
bytes proven identical to them), not only README, SECURITY, and CHANGELOG, and
the relevant retained evidence, together with the verifier output,
decides the meaning for each `B` component, and checks Publication State and
the supported-line claims against their authoritative sources:

- the target marker is visible outside code, and any statement about
  publication (such as "unpublished") is true and correctly scoped in time;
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
package, target, and candidate SHA, identifying the reviewed files, the hashes
(including the SHA-256 of the retained evidence), the applicable verdicts for
both `A` and `B`, and the verification results. No separate record format,
credential, reviewer designation, or proof of identity is needed, and this
repository prescribes no layout for the record. A structural pass or a passing
Final Gate does not qualify a release on its own, and the scripts never read,
parse, or judge the record.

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
