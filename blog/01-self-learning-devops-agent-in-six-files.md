---
title: "Build a Self-Learning DevOps Agent in Six Files"
subtitle: "No framework, no vector database. A hook, a log, and an append-only file."
tags: [claude, ai-agents, devops, automation, claude-code]
canonical: https://github.com/nithun/wp-devops
---

# Build a Self-Learning DevOps Agent in Six Files

Most AI coding agents have amnesia. You explain your deployment quirk on Monday.
On Tuesday you explain it again. On Wednesday the agent confidently does the
thing you told it not to do on Monday.

The fix isn't a bigger context window or a vector database. It's six files and a
shell hook.

Here's the whole mechanism:

```
CLAUDE.md ──→ capture.sh ──→ interactions.jsonl ──→ triage.sh (Stop hook)
                                                          │
                                              "retrospective due"
                                                          ▼
                                            retrospective ──→ lessons.md
```

Work happens. One line gets written. A hook counts the lines. When enough
accumulate, an agent reads them and writes rules. The rules get read at the start
of every future task.

That's it. Let me show you each piece.

## 1. `CLAUDE.md` — the loop, stated

This is the agent's standing instructions, read at the start of every session.
The load-bearing parts are three sections.

**Read first:**

```markdown
Before touching anything, read in this order:
1. `.claude/memory/site-profile.md` — what we know about THIS site
2. `.claude/memory/lessons.md` — accumulated rules. Treat as a checklist.
3. `skills/` — if a skill matches the task, read it before acting.

If memory contradicts what the user is asking for, say so before acting.
```

**Reflect after:**

```markdown
After finishing meaningful work, append one line to the learning log:

    scripts/capture.sh "<what was asked>" "<what you did>" "<friction, or '-'>"

Don't narrate this and don't ask permission.
```

That last instruction matters more than it looks. If capturing requires
permission, it becomes a small interruption, and small interruptions don't
survive contact with real work. It has to be automatic or it doesn't happen.

**And one rule that shapes every decision.** For my WordPress work it's this:

```markdown
> Measure the layer before you change the layer.
```

Yours will be different. But have one — a single sentence the agent reads before
every task, that encodes the mistake you most want it never to repeat.

## 2. `capture.sh` — one line, three fields

```bash
#!/usr/bin/env bash
set -euo pipefail

printf '{"ts":"%s","intent":"%s","action":"%s","friction":"%s"}\n' \
  "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
  "$(esc "$1")" "$(esc "$2")" "$(esc "${3:--}")" \
  >> .claude/memory/interactions.jsonl
```

Three fields: what was asked, what was done, **what went wrong**.

The third field is the entire point. Entries with `-` are history. Entries with
real friction are lessons waiting to be written. A real one from my log:

```json
{"intent":"site slow after migration",
 "action":"benchmarked layers, found no working page cache, added nginx proxy_cache",
 "friction":"WP Super Cache was installed and active but caching nothing — it refuses any Set-Cookie response"}
```

That friction became a written rule two weeks later, after it happened twice
more on other sites.

## 3. `interactions.jsonl` — append-only, boring, sufficient

One JSON object per line. No database, no embeddings, no schema migrations.

It stays small. Thirty interactions is maybe 8 KB. An agent can read the entire
history in one go and reason across all of it — which is precisely the thing
retrieval-based memory struggles with, because "what keeps going wrong" is a
question about the *whole* corpus, not about the most similar entry.

## 4. `triage.sh` — the hook that closes the loop

Everything above still depends on someone *remembering* to reflect. Nobody does.
So don't rely on it:

```bash
TOTAL=$(wc -l < "$LOG")
SINCE=$(( TOTAL - LAST_MARK ))
[ "$SINCE" -ge "$THRESHOLD" ] && DUE=true
```

Wire it to Claude Code's `Stop` hook, which fires when the agent finishes
responding:

```json
{
  "hooks": {
    "Stop": [{ "hooks": [{ "type": "command",
                           "command": "$CLAUDE_PROJECT_DIR/scripts/triage.sh" }] }]
  }
}
```

Note what this *isn't*. It's not an AI agent deciding whether reflection is
warranted. It counts lines. No model call, no cost, no judgment, no failure mode.

This is the design decision I'd most defend. The temptation is to make the
trigger smart. But a smart trigger is one more thing that can be wrong, and this
one runs after literally every interaction. Dumb and deterministic wins.

## 5. `retrospective` — the agent that writes rules

A subagent with a narrow job: read the log, find patterns, write lessons. Its
constraints matter more than its instructions:

```markdown
1. Never touch the site, the server, or any production system.
   You read logs and write memory. That is all.
2. Lessons are append-only. Never reword or delete one. If a lesson is
   wrong, append a new one citing `Supersedes: L-NNN`.
3. Do not write a lesson from a single ordinary event. The bar is three
   occurrences, or one genuinely expensive mistake.
4. Every lesson must reduce to a mechanical rule.
```

Rule 3 is what keeps this from turning into noise. Without a bar, an agent asked
to extract lessons will always find some, and you end up with fifty vague
platitudes nobody reads. Three occurrences, or one expensive mistake. Otherwise:
log it and wait.

And "nothing meets the bar yet" has to be an acceptable answer. Say so
explicitly, or the agent will manufacture output to seem useful.

## 6. `lessons.md` — append-only, three parts each

Every lesson is **symptom → cause → rule**:

> **A clean WordPress error log proves nothing about PHP compatibility.**
>
> Validating a PHP 8.2 → 8.4 bump, the log showed 0 fatals, 0 warnings, 0
> deprecations across a dozen URLs. That result would have been identical on a
> badly incompatible stack, because WordPress sets `error_reporting` to 4983,
> which excludes `E_DEPRECATED` — the one signal that matters is switched off by
> default.
>
> **Rule:** never accept a quiet log as evidence a version bump is safe. Force
> `E_ALL` and load core plus every active plugin.

Symptom with real numbers. Cause as a mechanism, not a guess. Rule you can
actually execute.

**If you can't reduce it to a rule, it isn't a lesson yet.** That test throws out
most candidates, which is the point.

### Why append-only

Because the alternative is an agent quietly rewriting its own history, and
because a superseded lesson still carries information — *we used to believe this,
here's what changed*.

One of my lessons exists because a confidently-stated, undated note in memory
produced a completely wrong root cause. The note said a CDN feature was active.
It had been switched off weeks earlier. The agent read it, trusted it, and built
a diagnosis on top of it that could not have been right.

So there's now a rule about that too: anything that can change outside the repo —
a DNS record, a dashboard toggle, whether a host is up — must be re-checked live
before it steers a decision. **A claim with no date is not evidence.**

## What this does and doesn't get you

**Does:** the agent stops making the same class of mistake. It reads fourteen
accumulated rules before starting work, and those rules are specific to your
infrastructure — not general advice it already half-knows.

**Doesn't:** it isn't learning in the model-weights sense. Nothing is being
trained. It's structured note-taking with a trigger, and the honest framing is
"an agent that writes itself better instructions over time."

That's a smaller claim than "self-improving AI." It's also the one that survives
contact with production.

## Start here

Don't build all six on day one. Build in this order:

1. **`lessons.md`** with three real rules from mistakes you've already made. Have
   the agent read it. This alone is most of the value.
2. **`capture.sh`** and the instruction to use it.
3. **`triage.sh`** on the Stop hook, once you have twenty-odd entries and are
   tired of remembering.
4. **The `retrospective` agent**, last, when the log is big enough to have
   patterns in it.

Each step is useful alone. Skipping to step 4 gives you an agent with nothing to
read.

## The working version

The complete implementation — plus eleven WordPress and hosting skills, four
agents, and a production Docker stack — is here:

**[github.com/nithun/wp-devops](https://github.com/nithun/wp-devops)** — MIT.

```bash
git clone https://github.com/nithun/wp-devops.git
cd wp-devops && ./install.sh /path/to/your/project
```

It ships with fourteen lessons already written down, from two production
WordPress sites. Most of them cost me real time to learn — including the audit
that found a site's entire database sitting downloadable in the public web root,
and the four-part stack modernization that made a page exactly zero milliseconds
faster. Those are the next posts in this series.

The pattern generalizes past WordPress. Any domain where you keep re-explaining
the same context to an agent is a domain that wants six files.

---

*Questions, or want a hand setting this up: **devops@xoyo.ad**.*
