---
name: engineering-practices
description: Procedures behind the engineering extension rules — structure decisions before internals, scripted mechanical changes, commit curation, machine-checkable handoffs, and slop review of larger changes. Use when a rule in learning-flow/ENGINEERING.md fires and the steps are needed; do not load it for small localized edits.
---

# Engineering practices

`learning-flow/ENGINEERING.md` states the rules. This skill holds the steps. Use only the section the active rule needs.

## Structure decision

Write it before designing classes. It goes in the plan or PR description, not in a separate document.

1. **Split dimension.** Pick one: feature slice, domain, or layer. Name why it fits this case. Do not mix dimensions at the same folder level.
2. **Tree.** Projects or packages, then folders, two levels deep at most.
3. **Arrows.** A flowchart of consumer → dependency. The reusable core has no arrow to the host.
4. **Seams.** For each variation point, say whether it is an options value or an injected interface implementation, and where it is composed.
5. **Runtime.** Add a sequence diagram only when ordering, threading, or lifetime is non-obvious.

```mermaid
flowchart LR
    Host[Host app] --> Adapter[Host adapter]
    Adapter --> Core[Reusable core]
    Host -->|options at startup| Core
```

Stop there. Class-level detail goes stale; the code is its record.

## Scripted mechanics

Use a script when a mechanical edit spans many files or repeats.

- **Parameters:** input paths, mapping file, and a dry-run switch (`-WhatIf`, `--dry-run`).
- **Discover:** find targets by pattern. Do not hard-code file lists.
- **Idempotent:** the second run reports nothing to do.
- **Preserve:** keep encoding, BOM, and line endings, and print each change.
- **Mapping tables:**
  - order entries longest name first to avoid partial matches;
  - list explicit exclusions (serialized, wire, configuration, persisted names);
  - handle case-only renames on case-insensitive file systems in two steps.
- **Placement:**
  - a one-off stays in the session artifacts;
  - a script that is used a second time moves to the repository's tools folder with a usage header;
  - a script used across repositories goes in a shared tools repository.

**Relevant tests:** a script maps changed paths to test projects and runs only those. Report the command and the result.

## Commit curation

1. **Plan first.** Write the commit list before coding, as ordered subjects. Typical order: base or contract, then consumers, then mechanical moves or renames, then behavior, then docs.
2. **Commit by concern.** Commit as each concern completes. If a diff mixes concerns, split it with `git add -p` before committing.
3. **Review the history.** Before publishing, run `git log --oneline <base>..` and `git show --stat` per commit:
   - Does the subject match the diff?
   - Is any fix still separate from the commit it repairs? Fold it with `git commit --fixup <sha>` and `git rebase -i --autosquash`.
   - Does any commit mix concerns? Split it with `git rebase -i` (edit), `git reset HEAD^`, and recommit.
4. **Rewriting a larger history:** checkpoint with a backup branch and keep an old → new commit map. Compare the final tree to the original tree (`git diff <old> <new>` should be empty unless changes are intended).
5. **Shared history:** rewriting history that is already published needs explicit approval.

## Machine-checkable handoff

A delegation or completion states:

- the files or paths allowed to change, and any limits;
- the output shape: a schema, sections, or a commit list;
- the commands that must pass;
- the end state: a clean working tree, commits created, nothing left unstaged.

**On failure:** return the validator output verbatim and retry. Do not reinterpret it.

**The final report lists:**
- the baseline and final command results;
- every unverified boundary (hardware, configuration, platform) by name;
- the items deliberately left unchanged.

## Slop review

Run on larger features, greenfield code, or agent-generated changes before review. Report a before/after table; do not fix everything at once.

| Measure | How |
|---|---|
| Size | Line counts per folder, production and tests separately, before vs after. Compare against the estimate. |
| Duplicate cross-cutting code | Count `try`/`catch`, dispose, and logging blocks per sibling class. If similar blocks appear in two or more siblings, extract a base or helper. |
| Callback seams | Count delegate/lambda fields, properties, and constructor parameters. Each needs a reason over an options value or interface. |
| String dispatch | Find `switch`/`if` on type names, mode strings, or reflection lookups. Each should become a type or option. |
| Misplaced helpers | Find private static methods that do not use instance state. Move them to a domain helper or extension module. |
| Host leakage | Search the core for host names, paths, and product identifiers. Expect zero. |
| Long methods | List methods longer than a screen. Turn each into an orchestrator plus named steps. |

Use the repository's metrics tooling when it exists; otherwise `git diff --stat`, `rg -c`, and a short script are enough.

## Diagnostic harness

For device, protocol, or integration work:

- A small standalone app or command that composes the real module with the same startup wiring.
- One control per operation.
- A scrollable log, newest entry first.
- A visible state readout.

Keep it in the repository next to the module so it stays a reusable verification surface.

## What this skill is not

It is not a style guide, not a review checklist for every change, and not a replacement for repository conventions. When the repository already defines one of these procedures, follow the repository's version.
