# accounttray Agent Instructions

## Codex workflow

- Default Codex workflow: inspect → brief inline plan → implement → targeted checks → one review → summary; pause only for material choices or external writes.
- Keep one thread per deliverable. Do not restart the same work in a new thread unless the previous thread is blocked or intentionally closed.
- Use subagents only when the user explicitly asks for subagents or parallel agent work, or when an approved plan says to delegate independent work.
- Preserve dirty worktrees. Treat existing uncommitted changes as user-owned unless proven otherwise.
- Run the narrowest relevant check before claiming completion; if no standard check exists, state that explicitly.

## Project context

- Stack: Swift
- Primary check: `swift test`
- Read `README.md` for project-specific setup and usage before broad edits.

## Rules
- use [[DESIGN.md]] as reference before writing any UI code
- customize [[DESIGN.md]] as the project evolves
