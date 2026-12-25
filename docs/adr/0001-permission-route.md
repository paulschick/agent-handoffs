# Approve saves with one allow rule in the user's settings

Status: accepted. Extended by [0002](0002-one-rule-per-command.md), which covers the other commands.

Tested on 2026-12-24 with Claude Code 2.1.358 on macOS, model Sonnet 5.6.

## Decision

Setup asks the user to add one allow rule to their Claude Code settings:

```
Bash(<absolute path to handoff.sh> save *)
```

The skill does not rely on `allowed-tools`, and the plugin does not claim to ship the rule. `~/.agents/handoffs` stays
the default store, and `~/.claude/handoffs` stays on the list of choices.

## Evidence

Each case is one interactive session that ran `<script> save <thread>` once, with the text in a quoted heredoc. The
skill sessions ran it a second time after another user message. The script read the store path from a config file, so
the command never names it. Results come from the screen and from the permission decision that Claude Code recorded.

| Approval | Store | Default mode | Auto mode |
|---|---|---|---|
| None (control) | `~/.agents/handoffs` | prompt | classifier, approved |
| None (control) | `~/.claude/handoffs` | prompt | classifier, approved |
| Allow rule | `~/.agents/handoffs` | no prompt | no prompt, no classifier |
| Allow rule | `~/.claude/handoffs` | no prompt | no prompt, no classifier |
| Skill `allowed-tools`, same turn | `~/.agents/handoffs` | no prompt | classifier, approved |
| Skill `allowed-tools`, after the next user message | `~/.agents/handoffs` | prompt | classifier, approved |
| Plugin `settings.json` with the rule | `~/.agents/handoffs` | prompt | classifier, approved |
| Plugin `PreToolUse` hook that approves the command | `~/.agents/handoffs` | no prompt | no prompt, no classifier |

Nothing was refused. Every saved file matched the text byte for byte, including backticks and `$`.

## Answers

- **Can `allowed-tools` replace the rule?** No. The grant ends at the user's next message, and auto mode sends the
  command to the classifier even in the same turn.
- **Can a plugin ship the rule?** No. The plugin loaded, but its `permissions` were ignored.
- **Can a plugin approve the command another way?** Yes, with a `PreToolUse` hook. It is not used here, because it
  would approve commands without the user having agreed to a rule they can see in their settings.

## Limits

- The rule was passed with `--settings`, not written to the user's settings file.
- Each case ran once. The classifier can decide differently another time, so its approvals are not a guarantee.
- The rule covers `save` only. Other commands, and a wider `<script> *` rule, were not tested.
- The rule holds a literal path. If the installed script moves, the rule stops matching and prompts return.
- The skill was tested from a plugin and started by typing its command. A personal skill, and a skill that the agent
  starts itself, were not tested.
- The script was a stand-in at a path with no spaces and no `~`.
