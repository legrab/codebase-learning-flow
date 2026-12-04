# Engineering practices extension

Installed by `--extension engineering`. Read this before designing or implementing code. It is additive: repository-native instructions, `.editorconfig`, and analyzers win on conflict, and it never overrides `agentic-flow/AGENTS.md` authority rules.

These are not ideals. Each rule names a **trigger**, the **action** that makes the outcome deterministic, and a **check** a reviewer or script can run. A rule whose trigger did not fire costs nothing. Use the `engineering-practices` skill for the procedures behind them.

## Rules

1. **Structure before internals.**
   *When* work adds a module, project, integration, or top-level folder → *write a structure decision first*: one split dimension (feature slice, domain, or layer, chosen and named for this case), the project/folder tree, dependency arrows (consumer → dependency), and an owner per concern. One small flowchart; add a sequence diagram only for a non-obvious runtime interaction. Keep it short enough to stay true.
   *Check:* every new file sits where the decision says; no reference or import points against an arrow; the diagram fits on one screen.

2. **Decisions down, configuration up.**
   *When* reusable behavior meets host-, product-, or mode-specific behavior → the reusable core decides *how*; the host composes it at startup and supplies *what* (policy, defaults, paths, identity). Modules are registered at one composition root; load them by reflection only when dependency direction forbids a static reference.
   *Check:* the core has no reference to the host; host literals (product names, install paths, allow-lists) are absent from the core.

3. **A variant is configuration, not a subclass, callback, or string.**
   *When* a component needs a variant → pass a small typed, immutable options object, validated and frozen at composition; when behavior genuinely differs, inject a named implementation of an interface.
   *Check:* no subclass exists only to override values; no delegate/lambda parameter serves as configuration or test seam where a value or interface would do; no runtime string/name switch selects behavior; an omitted or null dependency never selects a mode (`Real`, `Simulated`, `None` are explicit and tested).

4. **Scripts over precision.**
   *When* a mechanical change spans many places or repeats across commits (rename by mapping table, moves, formatting, version bumps, selecting relevant tests) → write a script: parameterized, dry-run first, idempotent, encoding-preserving, logging what it changed. Mapping tables are reviewed data with explicit exclusions for wire, persisted, and configuration names.
   *Check:* a second run produces no diff; dry-run output was reviewed before applying; a script used twice moves from session artifacts into the repository's tools folder.

5. **Commits are the trusted abstraction.**
   *When* a change takes more than one commit → split by concern from the start: contract or base change before its consumers, mechanical before semantic, documentation-only kept documentation-only. Over-split rather than under-split; folding is cheap, splitting is not. Before publishing, fold fixups into the commit that introduced the code. Rewriting already-shared history needs explicit approval.
   *Check:* each commit's `git show --stat` matches its subject; no `fix`, `wip`, or `address review` commits remain; each commit builds where the repository expects it.

6. **Done is machine-checkable.**
   *When* work is delegated (to a sub-agent, tool, or later session) or declared finished → state completion as checkable output: named files, schema, commands that must pass, allowed paths and size limits, a clean working tree. Validate against it; feed failures back verbatim instead of paraphrasing.
   *Check:* the handoff cites the validator, command, or test results that prove each completion condition.

7. **Characterize, then change; prove the touched boundary.**
   *When* refactoring or changing behavior → record the baseline build/test result first, naming known failures. Add characterization tests at the boundary being changed; tests may grow while code shrinks. Never delete lifetime, disposal, or validation code to reduce lines. Prove at the boundary touched: serialization by round-trip fixture, configuration by building each affected configuration, I/O by the real channel.
   *Check:* the handoff shows baseline vs final and names every unverified boundary; no end-to-end claim rests on fakes.

<details>
<summary>Secondary checks — run during review of larger features or greenfield work</summary>

Each item is a smell with a detection and a fix. `engineering-practices` has detection recipes.

| Smell (detect) | Fix |
|---|---|
| Sibling implementations repeat the same init, dispose, error-handling, or logging blocks | Extract an abstract base before the next sibling; inheritors extend, not copy |
| Stateless private helpers inside a stateful class (conversions, math, guarded task observation) | Move to a helper/extension module grouped by domain, or a shared common module |
| Method too long to read at once | Short orchestrator plus consistently named `CreateX`/`ValidateX` steps; no builder class only to shorten parameter lists |
| One object mixes state with different lifetimes (connection vs run) | Split by lifetime; reset connection-scoped state on reconnect |
| Raw data from an external system stored after host filtering | Keep the raw snapshot immutable; apply host policy in a separate effective view |
| A rename touches enum values, serialized names, configuration keys, or installed folders | Exclude them from the map, or add an explicit migration |
| Formatter run across unrelated code | Scope to changed files, one rule group at a time, pinned tool version; a project-load warning is a failure |
| Per-folder line counts unknown before and after a large change | Record them; report estimate vs actual and a "deliberately retained" list |

</details>

<details>
<summary>Prototyping and diagnostics</summary>

For device, protocol, or integration work, build a small diagnostic harness before wiring through the main application: real composition, one button per operation, and an in-app log with newest entries on top. It shortens the feedback loop and becomes the manual verification surface for later changes. *Check:* every operation is reachable without starting the main application.

</details>

<details>
<summary>Why these and not others</summary>

Generic principles (SOLID, DRY, small diffs, write tests) are already applied by capable models and are not restated. These rules cover what agents tend to skip: deciding structure before code, keeping host policy out of reusable code, replacing manual precision with scripts, treating commits as the reviewable record, and making completion verifiable. Remove a rule when the models in use reliably follow it without prompting.

</details>
