# context-diet

**Put your Claude Code on a diet.** Cut the fixed token overhead loaded into every
message, without losing a single capability.

One real cleanup saved **~20,600 tokens on every message** by parking 92 unused
skills, trimming a bloated memory index, and loading MCP servers per task instead
of all the time. Nothing was removed. Everything is one command away from coming
back.

If Claude Code feels like it burns through your allowance faster than it used to,
it is usually not the work you are doing. It is the overhead loaded before you
type a word.

The goal is not to use Claude less. It is to stop paying for tools and
instructions you are not using on that particular task, so the same allowance
buys more actual work.

## Quick start

**Easiest: let Claude Code do it.** Paste this into a Claude Code session:

> Read https://github.com/jacksonmsherwood/context-diet and put my Claude Code
> on a diet. Start by showing me what my current overhead actually is, then walk
> me through what to keep and what to park. Explain each step before you do it.

**Or do it yourself:**

```bash
git clone https://github.com/jacksonmsherwood/context-diet.git
cd context-diet
./setup.sh --dry-run     # see exactly what it would do, change nothing
./setup.sh               # run it for real
```

Requires `jq` (`brew install jq`). macOS and Linux.

## If you are Claude, reading this on a user's behalf

Do **not** run `./setup.sh` directly. It is interactive: it reads from
`/dev/tty`, so it will hang or fail in a tool call. Instead:

1. Run `./setup.sh --dry-run`, which is fully non-interactive, and show the user
   their real numbers.
2. Then perform the steps yourself, conversationally, using the sections below.
   Ask the user which skills and servers to keep before moving anything. Their
   answer is the whole point; do not guess it for them.
3. Back up before bulk-moving skills, and tell the user where the backup is.
4. Tell them to open a new terminal at the end, since shell changes do not apply
   to already-running shells.

If the user would rather run the script themselves, tell them to run it in their
own terminal, not through you.

## Is it safe to run?

Read `setup.sh` before running it. It is about 300 lines of plain bash with no
network calls. Specifically:

- **It never deletes anything.** Skills are *moved* to `~/.claude/skills-off/`,
  not removed. `ccskills all` puts every one back.
- **It backs up before touching anything** — your shell rc, and optionally your
  whole skills folder.
- **`--dry-run` shows every action without performing it.** Start there.
- **It is interactive.** It asks which servers and which skills you want to keep.
  There are no defaults imposed on you.
- **Credentials are copied, never printed.** Profiles are generated from your
  existing `~/.claude.json` with `chmod 600`, so you never re-enter a key.
- **It scans your settings for leaked credentials** and reports only a count and
  where to look. It never prints the secret and never transmits anything.
- **It changes no security settings.** The `cc` launcher adds no permission
  flags, so Claude Code's normal approval prompts behave exactly as before. If
  you want your own flags, set `CC_CLAUDE_FLAGS` yourself.
- **No network calls.** The script never fetches anything. Every change is to
  `~/.claude/` and one clearly marked block in your shell profile.

To undo everything: `ccskills all`, `cc all`, and restore the `.bak-*` files it
leaves next to anything it edited.

## What it sets up

| Command | What it does |
|---|---|
| `cc` | Launch with only your default MCP servers |
| `cc build` / `cc data` / ... | Launch with a task-specific profile |
| `cc all` / `cc none` | Everything, or nothing |
| `ccskills list` | What is active vs parked |
| `ccskills on <group>` | Bring a group of skills back |
| `ccskills find <word>` | Search active and parked skills |

---

The rest of this doc is the reasoning, so you can adapt it rather than just run
it. Your numbers will be different.

---

## 1. Measure before you change anything

Run these in a Claude Code session:

- `/context` shows exactly what is consuming your context window right now,
  broken down by system prompt, tools, memory files, and conversation.
- `/mcp` lists every connected MCP server and connector.
- `/statusline` sets up a persistent cost and context readout at the bottom of
  your terminal.

Write down the starting number from `/context`. You need it to prove the change
worked.

You can also measure the two biggest offenders directly from a shell:

```bash
# How many bytes of skill descriptions load every session
cd ~/.claude/skills && for d in */; do
  [ -f "$d/SKILL.md" ] || continue
  awk '/^---$/{c++} c==1{print} c==2{exit}' "$d/SKILL.md"
done | wc -c

# How big your always-loaded memory index is
wc -c ~/.claude/CLAUDE.md ~/.claude/projects/*/memory/MEMORY.md 2>/dev/null
```

Rough conversion: **4 bytes is about 1 token.**

---

## 2. Know what actually costs you

Four things load on every message. In most setups they rank like this:

| Source | Why it costs | Typical range |
|---|---|---|
| **Skills** | Every skill's name and description is injected so Claude knows it exists | 100 skills is roughly 20,000 tokens |
| **MCP servers and connectors** | Each announces its tools; connected ones also inject usage instructions | 5,000 to 100,000+ tokens |
| **CLAUDE.md and memory** | Loaded verbatim, every session | 1,000 to 6,000 tokens |
| **Conversation history** | Grows as you work | Varies |

The counterintuitive part: **the skill list is often bigger than the MCP list.**
People obsess over disconnecting integrations and never look at the 100 skills
they installed once and forgot.

### Newer versions change the math

Recent Claude Code versions defer MCP tool schemas: only tool *names* load
upfront, and the full definition is fetched on demand. That takes a huge bite
out of MCP overhead automatically.

Two things it does NOT solve:
- Tool **names** still load. 400 tools is still real weight.
- Each connected server's **instructions block** still loads in full. Some are
  several paragraphs.

So having 30 connectors is still expensive even on a version that defers
schemas. Check your version with `claude --version`.

---

## 3. The three levers

### Lever 1: MCP profiles (biggest structural win)

Do not run every integration all the time. Define per-task profiles and launch
with only what the task needs.

`--strict-mcp-config` tells Claude Code to ignore your normal MCP config and use
only the file you pass with `--mcp-config`.

Create profile files in `~/.claude/mcp-profiles/`, each shaped like your normal
config:

```json
{
  "mcpServers": {
    "playwright": { "command": "npx", "args": ["@playwright/mcp@latest"] }
  }
}
```

Then wrap it in a shell function so it is one word to launch. See `setup.sh` in
this folder, which generates the profiles from your existing config so
credentials carry over and you do not re-enter anything.

Pick profiles around *jobs*, not around tools. A useful default set:

- **base** the one or two servers you genuinely use daily
- **build** design and browser tooling
- **data** analytics and warehouse
- **all** everything, for the rare session that needs it
- **none** zero servers

### Lever 2: Park unused skills

Skills are just directories in `~/.claude/skills/`. Move one out and it stops
costing tokens. Move it back and it returns.

The important insight: **a parked skill is still usable.** Claude can read
`~/.claude/skills-off/<name>/SKILL.md` directly and follow it. Parking removes
it from the always-loaded menu; it does not remove the capability.

That means you can be aggressive. Keep the handful you invoke constantly
resident, park the rest, and let Claude pull them in when you describe the task.

`setup.sh` installs a `ccskills` helper: `list`, `on <group>`, `off <group>`,
`core`, `all`, `find <keyword>`.

### Lever 3: Trim CLAUDE.md and memory

Your `CLAUDE.md` and memory index load verbatim on every session. They rot fast:
handoff notes, commit SHAs, and resolved bugs accumulate.

Rule: the index holds **one line per item**, and detail lives in linked files
that load on demand. If an entry is three sentences with a commit hash in it,
that content belongs in a file, not the index.

Before you delete anything, check the detail exists somewhere else. Content that
lives *only* in the index has to be written to a file first, or you are not
trimming, you are losing notes.

---

## 4. Teach Claude to self-serve

Parking things only works if they come back when needed. Put a small routing
file at `~/.claude/CLAUDE.md` that lists what is parked and tells Claude to pull
it in:

```markdown
## Parked skills

Parked skills live in `~/.claude/skills-off/<name>/SKILL.md`. They are fully
usable: read the SKILL.md directly and follow it. No restart needed.

- **group-a**: skill-one, skill-two, skill-three
- **group-b**: skill-four, skill-five

## Parked MCP servers (these DO need a relaunch)

| Task signal | Needs | Command |
|---|---|---|
| Figma URL, design to code | figma | `cc build` |
| Warehouse query, dashboards | warehouse-mcp | `cc data` |
```

A few hundred bytes of routing replaces tens of thousands of bytes of menu. You
describe the task in plain language and Claude pulls in the right thing.

---

## 5. Connectors have to be done by hand

This is the one part you cannot script.

Connectors added through claude.ai (Gmail, Drive, Slack, Jira, and so on) live
in a scope the CLI cannot edit. `claude mcp remove` only manages servers defined
in local config files. Running it against a connector returns
`No MCP server named ...`, and `claude mcp get` will show `Scope: claude.ai config`.

Manage them in one of two places:
- **claude.ai settings, Connectors** to disconnect entirely
- **`/mcp` inside a session** to toggle without disconnecting

What to look for:
- Connectors you authenticated once for a single task and never used again
- Connectors you have **never authenticated**. These still announce themselves
- The genuinely huge ones. Ad platforms and creative tools commonly ship 90 to
  110 tools each. One of those can outweigh everything else combined

---

## 6. Habits that compound

- **`/clear` between unrelated tasks.** Starting fresh is free. Carrying a long
  session into a new topic is not.
- **Be specific.** "Fix the null check in auth.py line 42" costs far less than
  "login seems broken," because the second one makes Claude go hunting.
- **Let it read narrowly.** Pointing at a file or symbol beats asking it to
  explore a directory.
- **Re-measure monthly.** Skills and connectors accumulate quietly.

---

## 7. Gotchas worth knowing

These cost real time to discover:

- **`--mcp-config` is variadic.** It takes `<configs...>`, so it swallows
  anything after it. Keep it last on the command line, or your subcommand gets
  read as a config file path.
- **`claude mcp list` ignores `--mcp-config` and `--strict-mcp-config`.** It
  reads your config files directly, so it cannot tell you what a profiled
  session will actually load. Use `/context` in a real session instead.
- **Headless `-p` runs do not start MCP servers,** and `--debug` may print
  nothing useful. Do not try to verify MCP behavior from a scripted run.
- **`--strict-mcp-config` governs local servers.** Whether it also suppresses
  claude.ai connectors is not something the CLI will confirm. Check `/context`
  before and after and trust the number.
- **Back up before bulk-moving skills.** Some skill packages are enormous. One
  common dev-tooling skill ships a 1 GB directory, which makes a naive
  `tar` of your skills folder much larger than you expect.
- **Check your permission allowlist for secrets.** `~/.claude/settings.json`
  accumulates approved commands verbatim. If you ever approved a `curl` with a
  token in the URL, that token is sitting in plaintext. Scan it:

  ```bash
  grep -oiE "(Bearer [A-Za-z0-9._-]{20,}|access_token=[A-Za-z0-9]{20,}|eyJ[A-Za-z0-9._-]{30,})" \
    ~/.claude/settings.json ~/.claude/settings.local.json
  ```

---

## 8. What good looks like

A realistic result from one real cleanup:

| | Before | After |
|---|---|---|
| Skill descriptions | 78,427 B (107 skills) | 5,786 B (15 skills) |
| Memory index | 18,819 B | 5,792 B |
| Routing file | none | 3,286 B |
| Local MCP servers by default | 5 | 1 |

Net: about **20,400 tokens saved on every message**, before touching connectors.
Nothing was lost. Every parked skill is one sentence away from coming back.

---

## Quick reference

```bash
./setup.sh              # generate profiles, install ccskills, park skills

cc                      # default profile
cc build                # a task-specific profile
cc all                  # everything
cc none                 # no MCP servers

ccskills list           # what is active vs parked
ccskills on <group>     # bring a group back
ccskills off <group>    # park a group
ccskills find <word>    # search active and parked skills
ccskills core           # reset to the resident set
```

In session: `/context` to measure, `/mcp` to toggle connectors, `/clear`
between tasks.
