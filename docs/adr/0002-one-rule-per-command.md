# Offer one literal rule per command, and none for setup

Status: accepted. Extends [0001](0001-permission-route.md), which proved a rule for `save` only.

Tested on 2026-12-25 with Claude Code 2.1.358 on macOS, model Sonnet 5.6.

## Decision

Setup offers four rules, each with the full literal path of the installed script:

```
Bash(<absolute path to handoff.sh> save *)
Bash(<absolute path to handoff.sh> list *)
Bash(<absolute path to handoff.sh> show *)
Bash(<absolute path to handoff.sh> done *)
```

`setup` gets no rule. It can move the store, send it to a remote and turn git off. It runs rarely, so a prompt there is
cheap.

## Evidence

Each result is one live session, with the rules passed by `--settings`.

| Rule | Default mode | Auto mode |
|---|---|---|
| `Bash(<path> *)` | no prompt | no prompt, no classifier |
| `Bash(<path with * for the version folder> *)` | no prompt | rule ignored, classifier approved |
| The four rules above | no prompt | no prompt, no classifier |

`Bash(<path> list *)` also matches a bare `list` with no arguments.

## Consequences

- A plugin installs to a folder named after its version, so the rules stop matching after each update. Default mode then
  prompts and auto mode asks the classifier, until the user lets the skill replace the rules.
- A wildcard for the version would avoid that in default mode only, so it is not offered.
- A stable copy of the script outside the plugin folder was rejected. It could go stale, and the script would have to
  write outside the store.
