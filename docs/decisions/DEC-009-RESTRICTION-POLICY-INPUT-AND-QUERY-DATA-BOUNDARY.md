# DEC-009 — Restriction policy input, query data boundary, and configuration failure class

- **Decision ID:** `DEC-009`
- **Title:** Restriction policy input, query data boundary, and configuration failure class
- **Status:** `SUPERSEDED`
- **Date:** `2026-12-24`
- **Decision Authority / Deciders:** Project Owner
- **Scope / Concern:** Return-target runtime architecture, Public Contract, security boundary, crypto integration, extensibility boundary, and persistence boundary (the full `DEC-004` scope)
- **Supersedes:** `DEC-004`
- **Superseded By:** `DEC-010`
- **Canonical Contract / Current Owner:** [RETURN_TARGET_PACKAGE_REFERENCE.md](../../RETURN_TARGET_PACKAGE_REFERENCE.md) — current implemented public/runtime/behavioral contract; this `SUPERSEDED` record is historical, and [DEC-010](DEC-010-CRYPTO-DEPENDENCY-MAJOR-AND-LOWER-BOUND-OWNERSHIP.md) is the current `ACTIVE` authority

> This record was Owner-approved and `ACTIVE` from `2026-12-24`. It is now `SUPERSEDED` by [DEC-010](DEC-010-CRYPTO-DEPENDENCY-MAJOR-AND-LOWER-BOUND-OWNERSHIP.md), which carries forward every decision it does not change. The text below is unchanged historical wording.

## Context

An API review before the first Stable release found three problems in the `1.0.0-rc.4` contract:

- The restriction policy received the path and the query decoded and joined in one string. An escaped `?` or `&` was then indistinguishable from a real delimiter. A policy that denied paths ending in `/delete` allowed `/orders/1%3F/delete`, and a policy that denied `mode=raw` allowed `/v?mode=raw&x=1%26mode=safe`.
- Ordinary internal targets were rejected because of their query data: `/s?q=c%23`, `/orders?filter[status]=open`, and `/login?next=%2Fs%3Fq%3Da%2520b`.
- `InvalidReturnTargetConfigurationException` reported HTTP 400 and a client-safe message, although the Host supplies the configuration.

The package has no Stable release, and the Owner allows contract breaks before it.

## Decision

### 1. Restriction policy input

`ReturnTargetRestrictionPolicyInterface::allows(string $path, ?string $query): bool` replaces `allows(string $inspectionTarget): bool`.

- The target is split on its first raw `?`.
- `$path` is the validated path, percent-decoded exactly once. A `?` in it is path data.
- `$query` is the exact original query without the leading `?`, still percent-encoded. It is `null` when the target has no query and `""` when the query is empty.

The policy stays optional and restrict-only. It is called exactly once per acceptance evaluation, after canonical validation.

### 2. Query data boundary

The query is data. The canonical service rejects in it only:

- raw characters outside RFC 3986 query syntax, except `[` and `]`, which are accepted because browsers send them unescaped;
- malformed percent escapes; and
- escapes for ASCII control characters or DEL, such as `%0A`.

Escaped `#`, backslash, and percent signs are therefore accepted in the query, as the escaped space already was. The path rules do not change: the decoded path is still rejected when it contains a space, a control character, DEL, a backslash, `#`, or a second-stage percent escape, when it exposes an authority, or when it has a dot segment.

### 3. Configuration failure class

`InvalidReturnTargetConfigurationException` extends `SystemMaatifyException` with the `MAATIFY_ERROR` code: HTTP 500, category `SYSTEM`, and not client-safe. It no longer extends `InvalidArgumentMaatifyException`.

### 4. Carried-forward contract

Every other decision of [DEC-004](DEC-004-QUERY-SPACE-BOUNDARY-SUPERSESSION.md), including the `DEC-003` decisions it carries forward, stays in force under this record. That includes exact preservation of the original target, one decoding pass, the 2048-byte and 4096-byte bounds, the `rt1` token, the key and TTL contracts, and Host ownership of redirects.

## Rationale

- Separate arguments remove the ambiguity for every policy. Rejecting `%3F` in paths would have fixed only the path case. A structured value object would add a public type for two values.
- The raw query lets a Host use its own query parser. A decoded query cannot be parsed reliably.
- Query data cannot change the path or the authority of the original target, which is what the package returns. Control characters stay rejected because a Host that decodes them could expose them in a header or log.
- An invalid audience or TTL is a deployment fault. A client can neither cause nor correct it.

## Consequences

- This is a breaking change for `1.0.0-rc.4` consumers. Every Host policy must adopt the new signature; PHP reports the old one as a fatal error. Hosts that catch `InvalidArgumentMaatifyException`, or read `INVALID_ARGUMENT` or HTTP 400, for a configuration failure must change that handling.
- Every target that `1.0.0-rc.4` canonical validation accepted still passes canonical validation, and the token wire format and cryptography do not change. Final acceptance still depends on the normal verification conditions and the current Host policy, so a corrected policy can reject a token issued by `1.0.0-rc.4`. No compatibility layer preserves such a token.
- Newly accepted queries reach Host policies and redirects. A Host that decodes or rewrites a verified target owns its re-validation, as before.
- A decoded path does not distinguish `%2F` from `/`, as before.
- Published release candidates keep their recorded contract.
