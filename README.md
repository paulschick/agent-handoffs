# agent-handoffs

One place on your machine for coding agent handoffs. Save where a session stopped, and pick it up in the next one, in
any directory, with no setup per repository.

- **It works anywhere.** Worktrees and subdirectories share the handoffs of their repository. Folders without git work
  too.
- **Open and finished work stay apart.** A finished handoff moves out of the way and is kept.
- **Earlier versions are kept,** in local git or as dated copies. If two sessions save the same thread at the same
  moment, the last one wins.
- **Stale handoffs are flagged.** You see when a branch was merged, deleted or has moved on.

It is one bash script and one skill. It runs on macOS and Linux, with bash 3.2 or later. Git is optional.

## Install

In Claude Code:

```
/plugin marketplace add paulschick/agent-handoffs
/plugin install handoff@agent-handoffs
```

Then start a new session and type `/handoff:handoff setup`.

The short name, such as `/handoff setup`, also works if nothing else you have installed is called `handoff`. If another
plugin has a `handoff` skill, the short name can run that one instead, so use the full name.

### As a personal skill, or for another agent

Copy `plugins/handoff/skills/handoff` into the agent's skills folder, such as `~/.claude/skills/handoff` for Claude
Code or `~/.agents/skills/handoff` for agents that read that folder. The command is then `/handoff`, without the prefix.
In Claude Code, `/handoff setup` also offers the hook that lists open threads when a session starts.

Other agents have no such hook. Add a line like this to their global instructions, with the full path:

```
At the start of a session, run `<skills folder>/handoff/scripts/handoff.sh list` and tell me about any open threads.
```

Every agent on the machine uses the same store, so you can save in one and pick up in another.

## Use

| You type | What happens |
|---|---|
| `/handoff:handoff` | Saves this session as a thread |
| `/handoff:handoff focus on the tests` | The same, with a hint about what the next session should focus on |
| `/handoff:handoff next`, or "what's next?" | Shows the project's open threads and picks one up |
| `/handoff:handoff done` | Finishes a thread, with a one-line outcome |
| `/handoff:handoff all` | Lists open threads in every project |
| `/handoff:handoff setup` | Sets up the store, or changes it later |

A thread is one line of work, kept as one markdown file. Saving it again replaces the file. When a Claude Code session
starts, it lists the open threads of the project you are in.

A project is the host and path of the repository's `origin`, so HTTPS and SSH clones of one repository share threads, and
a repository of the same name on another host does not. An SSH host alias counts as another host.

## Setup choices

`/handoff:handoff setup` runs once per machine and asks two questions. Your first save starts it if you have not run it
yet.

1. **Where handoffs live:** `~/.agents/handoffs` by default, `~/.claude/handoffs`, or a folder you choose.
2. **How they are stored:**
   - **Local git** (default): every save is a commit.
   - **Plain folder:** every save puts a dated copy of the version before it in `.history/`.
   - **Git with a private remote:** every commit is also pushed. The tool only pushes. It never pulls or merges.

If you point it at an existing store whose git settings could run commands, it lists them and asks first. Git hooks never
run in the store.

Run it again to move the store, add or remove the remote, or turn git off and on. Moving and turning git off ask first,
and keep every thread and its history.

**Handoffs can contain private details,** such as project names, paths and plans. Keep the store out of public
repositories, and use a remote only if it is private. The script refuses to save text that looks like a private key or
an AWS, GitHub, Slack, OpenAI or Anthropic key, but it cannot recognize every secret.

## Permission rules

Claude Code asks before it runs a script that you have not approved. After setup, the skill offers to add these rules
to `~/.claude/settings.json`, so that saving a handoff does not interrupt you:

```
Bash(<full path to handoff.sh> save *)
Bash(<full path to handoff.sh> list *)
Bash(<full path to handoff.sh> show *)
Bash(<full path to handoff.sh> done *)
```

- If you set `CLAUDE_CONFIG_DIR`, the rules go in `settings.json` in that folder instead.
- The rules are optional. Without them, default mode asks each time, and auto mode checks each command first.
- `setup` has no rule on purpose, because it can move the store or send it to a remote.
- A plugin's folder name contains its version, so the rules stop matching after an update. Run
  `/handoff:handoff setup` and the skill offers to replace them. A wildcard for the version does not work in auto mode.
- The script writes only to the store and to `~/.config/handoff/config`.

## Stale flags

| Flag | Meaning |
|---|---|
| `BRANCH GONE` | The branch no longer exists |
| `MERGED` | The commit is already in the default branch |
| `+N COMMITS` | The branch has moved on since the save |
| `COMMIT MISSING` | The commit is no longer in the repository |
| `FOLDER MISSING` | The folder no longer exists |
| `OLD` | Saved more than 14 days ago |

Flags are hints, and nothing is ever closed because of one. They use local git only, so they can be behind the remote
until you fetch. What they cannot catch:

- Work finished directly on the default branch, or outside git, shows only `+N COMMITS` or `OLD`.
- A squash merge or a rebase makes new commits, so the old one does not show as `MERGED`.
- A new branch with no commits of its own can show `MERGED`.

## Uninstall

```
/plugin uninstall handoff@agent-handoffs
```

Then remove the `handoff.sh` rules from `~/.claude/settings.json`, and the `SessionStart` hook if setup added one.

**Your handoffs stay where they are.** They are plain markdown files in the store, which `~/.config/handoff/config`
names. Delete that file and the store only if you no longer want them.

## Tests

```
/bin/bash tests/run.sh
/bin/bash tests/lint.sh
```

The tests use temporary folders and never touch your store. The second command needs `shellcheck`. Both also run on every
push to `master` and every pull request, with the tests on macOS and Linux.

## License

[MIT](LICENSE)
