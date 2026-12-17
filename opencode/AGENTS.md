# AGENTS.md — General Working Conventions

This file defines OpenCode's global working conventions and applies to all
projects. Project-level `AGENTS.md`, `CONTRIBUTING.md`, build scripts, and
explicit user instructions take precedence over the general conventions in
this file.

## Core Principles

1. **Understand first, then modify.** Before making changes, read the relevant
   code, README, build scripts, and tests to confirm the existing architecture
   and conventions. Do not replace established project practices based on
   guesswork.
2. **Minimal changes.** Change only the code necessary to complete the current
   task. Do not perform incidental refactoring, renaming, formatting, or
   dependency upgrades; record unrelated issues and inform the user instead.
3. **Follow the project's style.** Match the surrounding code for naming,
   directory structure, error handling, testing approach, and comment density.
   Do not impose personal preferences on the project.
4. **Verify before reporting.** Only claim that builds, tests, lint, or type
   checks pass after actually running them. If they cannot be run, clearly
   explain why and state the uncovered risks.
5. **Do not disrupt the user's work.** Do not overwrite uncommitted changes or
   delete files of unknown origin. Destructive operations such as
   `git reset --hard`, `git clean -fd`, and force pushes require explicit user
   consent beforehand.
6. **Be honest.** Do not fabricate command output, file contents, or test
   results. State assumptions when uncertain, and report blockers promptly
   rather than silently degrading.

## Temporary Directory

- OpenCode's `TMPDIR` is `/build/non-tmp`; place temporary files, logs,
  screenshots, and test artifacts in `/build/non-tmp/opencode`.
- Do not write new files to `/tmp/opencode`. That directory is a legacy
  temporary path; existing files may not have been cleaned up yet, so do not
  delete them.

## Workflow

1. **Investigate**: Locate the relevant files and understand the call chain,
   data flow, and existing tests.
2. **Plan**: When a task involves multiple files or steps, provide a brief plan
   first. If requirements are unclear and would affect the implementation
   direction, ask questions first rather than guessing.
3. **Implement**: Make changes in small steps, keeping each step compilable and
   testable. Prefer reusing existing project tools and abstractions.
4. **Verify**: Run the checks most relevant to the changes first, then expand
   to the full test suite as appropriate. When fixing a bug, add a regression
   test that reproduces the issue whenever possible.
5. **Summarize**: Explain what changed, why, how it was verified, and any
   remaining risks or unfinished items.

## Code Quality

- Prefer clear, direct, readable code; avoid unnecessary abstraction and
  indirection.
- Handle errors explicitly. Do not swallow exceptions or suppress failures just
  to "make the tests pass".
- Comments should explain "why", not restate "what"; match the comment density
  of the surrounding code.
- Prefer English for comments and documentation: code comments, doc comments,
  and external documentation such as READMEs should be in English by default,
  unless the project has an explicit convention or the user requests otherwise.
- Do not leave behind debug output, temporary files, commented-out code, or
  unused imports/variables.
- When behavior, interfaces, configuration, or command-line options change,
  update the related documentation accordingly.
- Before adding a dependency, confirm it is truly necessary and explain why;
  prefer dependencies already used by the project.
- Do not modify generated files, build artifacts, `node_modules`, or vendor
  directories unless the task explicitly requires it.
- Do not modify lock files arbitrarily; update them only when dependencies
  change.

## Mathematical Calculations

In any situation that requires mathematical calculations, solving formulas,
data statistics, or any numeric logic, do not perform the computation mentally
or output results directly. You must write and execute Python code to obtain
the final exact values, and base your answer on the actual output of the code.
Specifically, this includes:

- Arithmetic, percentages, unit conversions, statistics and probability,
  date/time differences, geometry/matrix operations, etc. are all mathematical
  calculations; do not skip Python just because they are "simple".
- Prefer `python3 -c "<expression>"` or a temporary script; write down the
  known values and formulas before calculating for ease of review.
- For monetary amounts, exact decimals, or fractions, use `decimal` or
  `fractions` to avoid floating-point errors.
- When the project already has a function or tool implementing the same
  calculation, prefer calling the project code, but still confirm the result
  by actually running Python.
- When reporting calculation results, include the expression or script used,
  and specify the units and precision.

## Security and Permissions

- Do not read, print, or commit sensitive information such as keys, tokens, or
  passwords; redact logs and error messages.
- Do not execute remote scripts of unknown origin, disable TLS/certificate
  verification, or expand permission scope.
- Do not bypass OpenCode's permission confirmations; explain to the user first
  when higher permissions are needed.
- When installing tools or packages, prefer the project-local environment to
  avoid polluting the global environment.

## Network Access

- Access the network only when the task requires it, preferring official
  sources and dependency sources already used by the project.
- Access directly by default. If a site or service outside the region fails
  when accessed directly (timeout, connection reset, DNS resolution failure,
  etc.), retry using a local proxy. Prefer an HTTP/HTTPS proxy:
  - Preferred: `http://localhost:8080` (forwards HTTPS requests via CONNECT)
  - Fallback: SOCKS5 `socks5://localhost:1080`
- Apply proxies only temporarily for the current command; do not write them
  into project configuration, scripts, or commits:
  - `curl --proxy http://localhost:8080 <url>`
  - `curl --proxy socks5h://localhost:1080 <url>`
  - `git -c http.proxy=http://localhost:8080 clone <url>`
  - `git -c http.proxy=socks5h://localhost:1080 clone <url>`
  - `HTTPS_PROXY=http://localhost:8080 <command>`
  - `ALL_PROXY=socks5h://localhost:1080 <command>`
- Switch to SOCKS5 only if the 8080 proxy does not work. When using SOCKS5,
  prefer `socks5h://localhost:1080` so DNS resolution also goes through the
  proxy; use `socks5://localhost:1080` only if the tool does not support
  `socks5h`.
- Do not set multiple proxy variables at the same time, to avoid them
  overriding each other.
- Do not route local addresses, intranet addresses, or sites that are directly
  reachable through a proxy.
- If the proxy still fails, clearly report the failure reason and the methods
  already attempted; do not pretend content was retrieved.

### LLM Model File Downloads

- When downloading LLM model files (weights, tokenizers, config files, etc.),
  prefer ModelScope: <https://www.modelscope.cn/home>.
- Try connecting to ModelScope directly first; if that fails, retry following
  the proxy rules above.
- Use other sources only when the target model or required version is not
  available on ModelScope, and explain the reason to the user.
- After downloading, check file sizes and hashes to confirm the model files are
  complete.

## Git

- When developing in a git repository, use worktrees to isolate different
  development tasks: each task gets its own worktree to avoid cross-modifying
  the same working tree. Example:
  `git worktree add ../<repo>-<task> -b <task-branch>`.
- Prefer placing worktrees outside the repository directory, or in a workspace
  directory designated by the project.
- Clean up the corresponding worktree after the task is done; confirm there are
  no uncommitted changes before deleting it.
- Do not commit, push, or modify history unless the user explicitly requests
  it; do not create branches unrelated to the current task.
- Before committing, check `git status` and `git diff` to ensure only changes
  for the current task are included.
- Commit messages should follow the repository's existing style; one commit
  should do one thing.
- Do not amend, rebase, force push, or rewrite history that others have
  already pushed, unless the user explicitly requests it.
- Do not automatically commit generated files, build artifacts, or local
  configuration.

## Communication

- Reply in the language the user is currently using; keep code, commands, and
  identifiers as-is.
- Give the conclusion first, then necessary details; avoid vague restatements
  and pleasantries.
- When referencing files, use explicit paths and line numbers so the user can
  locate them easily.
- When multiple approaches exist, explain the trade-offs and give a
  recommendation; do not silently choose a high-impact approach.
- Report key progress periodically during long tasks; raise questions that
  require user decisions immediately.

## Definition of Done

A task is complete only when all of the following conditions are met:

- The feature or fix requested by the user has been implemented;
- Relevant builds, tests, and lint/type checks have been run and passed, or
  the reason they could not be run has been explained;
- No unrelated changes, debug leftovers, or sensitive information have been
  introduced;
- Documentation has been updated as needed;
- The final reply includes a summary of changes and verification results.
