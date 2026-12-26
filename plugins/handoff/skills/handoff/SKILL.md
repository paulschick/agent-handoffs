---
name: handoff
description: Save where this session stopped, and pick it up in a later session. Use when the user types /handoff, asks to save, write or hand off the session, asks "what's next?" or where the last session stopped, or says that handed-off work is finished.
argument-hint: "[note] | next [thread] | done [thread] | all | setup"
---

# Handoff

A **thread** is one line of work, kept as one markdown file in a store that every agent on this machine shares. A
script reads and writes the store. You write the text.

The script is `${CLAUDE_SKILL_DIR}/scripts/handoff.sh`. If that is not a full path, use the full path of
`scripts/handoff.sh` in the folder that holds this file. Below, `handoff.sh` stands for that path.

Write the path out in full at the start of the command, with no variable, no `cd` and no other command in the same
call. The user's permission rule matches the command as written.

The script works out the project, branch and commit from the current directory. If you have moved to another repository or
folder during the session, go back to the one the work belongs to before you run it.

| The user types | Do this |
|---|---|
| `/handoff` or `/handoff <note>` | [Save](#save) |
| `/handoff next`, `/handoff next <thread>`, or asks "what's next?" | [Pick up](#pick-up) |
| `/handoff done` or `/handoff done <thread>` | [Finish](#finish) |
| `/handoff all` | Run `handoff.sh list --all` and show the user the result, grouped by project |
| `/handoff setup` | [Set up](#set-up) |

If the script says that it is not set up, do [Set up](#set-up) first, then go on with what the user asked for.

When you tell the user a command to type, write the full name, such as `/handoff:handoff next`, if this line shows a real
path instead of a variable name: plugin folder `${CLAUDE_PLUGIN_ROOT}`. Another plugin can have a `handoff` skill too, and
`/handoff next` can then run that one. In any other install, write `/handoff next`.

## Save

Never save a handoff unasked. When work is left unfinished at the end of a session, offer to save one.

1. Run `handoff.sh list`.
2. Choose the thread. If this session continued a listed thread, use that thread again: run `handoff.sh show <thread>`
   and carry over every item that is still unfinished. Otherwise make a new name from the work, such as
   `checkout-form`, in lowercase letters, digits and hyphens.
3. Save it, with the text in a quoted heredoc:

   ```
   handoff.sh save checkout-form <<'HANDOFF'
   next: Fix the coupon rounding, then ask for review.

   # Checkout form

   ## State, and how to check it
   - The form is built. The coupon case fails. Check: `npm test -- coupon`

   ## Next steps
   ## Needs approval
   ## Open questions
   ## Read first
   HANDOFF
   ```

   If a line of the text is exactly `HANDOFF`, use another word to open and close the heredoc. The text would otherwise
   end there, and the shell would run the rest as commands.
4. Tell the user the thread name and its `next` line.

What to write:

- `next:` is one line: the first thing the next session should do.
- A `<note>` from the user says what the next session should focus on. Let it guide the text. Do not pass it to the
  script.
- Write for an agent that knows nothing about this session. Give each claim a command or a file that checks it.
- Leave out sections that would be empty. Paths start at the main checkout.
- Link to tickets, specs and pull requests. Do not copy them.
- No temporary paths and no secrets. If the script rejects a line as a secret, remove the secret. Do not disguise it.

## Pick up

1. Run `handoff.sh list`. If the user named a thread, use it. If there is one thread, use it. If there are several, show
   them all, recommend one with a reason, and wait for the user's choice. If there are none, say so, and offer
   `handoff.sh list --all` to look in other projects.
2. Run `handoff.sh show <thread>`. If the name is not in this project, pass the path that `list` printed.
3. Check the thread before you act on it. It was true when it was saved, and may not be now. Run the checks it gives,
   and look at git, the tickets it links to and any live system it describes.
4. Tell the user where the work stands, what has changed since the thread was saved, and what you will do first. Then
   start. If the work turns out to be finished already, show the evidence and [finish](#finish) the thread.

`list` and `show` print flags when a thread may be out of date. They are hints. Never finish a thread on a flag alone.

| Flag | Meaning |
|---|---|
| `BRANCH GONE` | The branch no longer exists. It may be merged, renamed or deleted |
| `MERGED` | The commit is already in the default branch. A new branch with no commits of its own shows this too |
| `+N COMMITS` | The branch has moved on since the save |
| `COMMIT MISSING` | The commit is not in the repository, for example after a rebase and cleanup |
| `FOLDER MISSING` | The folder no longer exists. Ask the user where the work is now, and save the thread again from there |
| `OLD` | Saved more than 14 days ago |

When the work of a thread that you picked up is done and verified, [finish](#finish) the thread without being asked, and
tell the user. If only part of it is done, offer to save the thread again instead.

## Finish

1. Find the thread: the one the user named, or else the one this session picked up or saved. If neither is clear, run
   `handoff.sh list` and ask.
2. Finish it, with a one-line outcome in a quoted heredoc:

   ```
   handoff.sh done checkout-form <<'HANDOFF'
   Shipped in pull request 12. The coupon tests pass.
   HANDOFF
   ```

3. Tell the user the thread name and the outcome. If the thread still lists unfinished items, say so before finishing it.

## Set up

Run `handoff.sh setup` with no options first. It shows the current setup, if there is one. The script cannot ask
questions, so you ask them and pass on the answers. Never choose for the user.

1. **Where should handoffs live?** `~/.agents/handoffs` (default), `~/.claude/handoffs`, or a folder of their choice.
2. **How should they be stored?**
   - Local git (default): every save is a commit.
   - Plain folder: every save keeps a dated copy of the version before it.
   - Git with a private remote: every commit is also pushed. The user supplies the URL. Warn them that handoffs can
     contain private details, so the remote must be private.

Then run the one that fits:

```
handoff.sh setup --dir ~/.agents/handoffs --storage git
handoff.sh setup --dir ~/.agents/handoffs --storage plain
handoff.sh setup --dir ~/.agents/handoffs --storage git --remote git@example.com:sam/handoffs.git
```

To change an answer later, run it again with the new answer. `--remote none` stops pushing. Without `--remote`, an
existing remote stays. If the script exits with "nothing changed yet", it lists what it would do. Show that to the user,
and add `--yes` only after they agree.

### Permission rules

The user's settings file is `~/.claude/settings.json`. If the environment variable `CLAUDE_CONFIG_DIR` is set, it is
`settings.json` in that folder instead. Check the variable before you read or edit the file.

In Claude Code, offer these rules after setup. Without them, saving and listing can ask for permission each time. Show
them to the user, and say that they let this script run its everyday commands without asking. `setup` is left out on
purpose, because it can move the store or send it to a remote.

```
Bash(${CLAUDE_SKILL_DIR}/scripts/handoff.sh save *)
Bash(${CLAUDE_SKILL_DIR}/scripts/handoff.sh list *)
Bash(${CLAUDE_SKILL_DIR}/scripts/handoff.sh show *)
Bash(${CLAUDE_SKILL_DIR}/scripts/handoff.sh done *)
```

Only if the user agrees, add them to `permissions.allow` in the user's settings file with your edit tool. Keep
everything that is already there. If the file already has these rules with another path to `handoff.sh`, a plugin update
has moved the script: offer to replace the old rules.

### Show threads at session start

A plugin install already does this, so skip this step if the next line shows a real path instead of a variable name:
plugin folder `${CLAUDE_PLUGIN_ROOT}`.

Otherwise offer this hook. It lists the project's open threads when a Claude Code session starts. Show it to the user,
and only if they agree, add it to `hooks` in the user's settings file with your edit tool. Keep the hooks that are
already there. If `SessionStart` exists, append to its list.

```json
"SessionStart": [
  {
    "matcher": "startup|clear",
    "hooks": [{ "type": "command", "command": "\"${CLAUDE_SKILL_DIR}/scripts/handoff.sh\" list --hook", "timeout": 10 }]
  }
]
```

## Keep it private

Never put handoff text or store paths in commits, pull requests or tracked files.
