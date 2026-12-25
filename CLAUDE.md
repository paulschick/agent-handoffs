# agent-handoffs

One place on your machine for coding agent handoffs, in any repository. The design is in
`.scratch/handoff-tool/spec.md`, which is gitignored and exists only in the main local checkout.

This repository is public and holds the tool only. Never commit a real handoff, or name a client, employer, private
repository or personal path. Examples and test fixtures are invented.

## Typable characters only

Use only characters that are easy to type on a standard US keyboard. Non-typable characters SHALL NEVER BE USED - not in chat replies, code, comments, file contents, commit messages, or anywhere else.

Banned (this is not exhaustive - if it needs a special keystroke, alt-code, or copy-paste, don't use it):

- Arrows: use `->` or the word "to", never the arrow glyph.
- Dashes: use a plain hyphen `-` (or `--`), never en-dash or em-dash.
- Quotes/apostrophes: use straight `'` and `"`, never curly/smart quotes.
- Checks/crosses/bullets: use `x`, `-`, `*`, `[x]`, `[ ]`, "yes"/"no", never the glyphs.
- Ellipsis: use three periods `...`, never the single-character ellipsis.

## Comment rules

- Never reference an issue ID in a comment. Issue IDs are transient.
- Only add comments for non-obvious "why" context, invariants, or edge cases. Never
  narrate obvious code or restate what the function or line already does.
- Keep comments as concise as possible.

## Commit rules

- Commit messages are one line only.
- NEVER add attribution of any kind. No `Co-Authored-By` trailers, no "Generated with"
  lines, no tool or model names.

## PR rules

- NEVER add attribution to any PR title or body. Same rule as commits: no
  `Co-Authored-By`, no "Generated with" lines, no tool or model names.
- Pull request descriptions cover the changes and their purpose, nothing else.
- The default branch is `master`. Make every change on a new branch and open the pull request against `master`.

## Agent skills

### Issue tracker

Issues live as local markdown files under `.scratch/<feature>/`. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-role vocabulary, recorded as each issue file's `Status:` line. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: root `GLOSSARY.md` + `docs/adr/` (created lazily). See `docs/agents/domain.md`.
