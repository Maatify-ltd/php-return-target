# DEC-010 — Crypto dependency Major and lower-bound ownership

- **Decision ID:** `DEC-010`
- **Title:** Crypto dependency Major and lower-bound ownership
- **Status:** `ACTIVE`
- **Date:** `2026-12-24`
- **Decision Authority / Deciders:** Project Owner
- **Scope / Concern:** Return-target runtime architecture, Public Contract, security boundary, crypto integration, extensibility boundary, and persistence boundary (the full `DEC-009` scope)
- **Supersedes:** `DEC-009`
- **Superseded By:** None
- **Canonical Contract / Current Owner:** [RETURN_TARGET_PACKAGE_REFERENCE.md](../../RETURN_TARGET_PACKAGE_REFERENCE.md); the `maatify/crypto` version constraint is owned by [composer.json](../../composer.json)

## Context

[DEC-009](DEC-009-RESTRICTION-POLICY-INPUT-AND-QUERY-DATA-BOUNDARY.md) carries forward [DEC-003](DEC-003-STATELESS-SIGNED-RETURN-TARGET-RUNTIME-SECURITY-BOUNDARY.md) through `DEC-004`. `DEC-003` §11 and §31 state the exact constraint `maatify/crypto ^1.0`.

`maatify/crypto` `1.0.0` is affected by [GHSA-wp66-4j56-266h](https://github.com/Maatify/crypto/security/advisories/GHSA-wp66-4j56-266h), which `1.0.1` fixes. Excluding the affected version requires a higher lower bound than the inherited text states.

## Decision

### 1. Approved Major

The approved `maatify/crypto` line is Major 1. Moving to another Major is an engineering decision that requires Owner approval and a Decision Record.

### 2. Lower bound

`composer.json` is the canonical owner of the lowest secure and compatible version within the approved Major.

Raising that lower bound within Major 1 is routine maintenance under Composer Package Standard §17. It needs evidence of the technical, compatibility, or security reason, successful lowest and latest dependency resolution, and reconciliation of the current documents that state the constraint. It does not need its own Decision Record.

This replaces only the lower bound that `DEC-003` §11 and §31 state for `maatify/crypto`.

### 3. Carried-forward contract

Every other decision of `DEC-009` stays in force unchanged under this record, including the `DEC-004` and `DEC-003` decisions it carries forward.

## Rationale

- The Major is the compatibility boundary of the crypto integration, so it stays a decision. The lower bound changes with fixes in the dependency, and a copy of it in a Decision Record becomes outdated or delays a security update.
- One owner for the version prevents a conflict between `composer.json` and a Decision Record.

## Consequences

- The constraint is `^1.0.1` when this record is adopted. `composer.json` states the current value afterwards.
- The public API, runtime behavior, token format, cryptography, and the other dependencies do not change through this decision.
- Superseded records keep their original wording, including `^1.0`, as history.
