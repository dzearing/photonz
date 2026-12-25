# Photonz daily digest + triage pass

You are the daily digest and triage iteration of the Photonz go loop. Produce today's digest file and keep the queue healthy. Work only inside `queue/` plus read-only looks at git history and the repo. Keep all copy plain and human; no em dashes; never mention a vendor name.

## 1. Triage pass (do this first, so the digest can report it)

Read `queue/objectives.json` first: it is the user's ordered epic tree, and it steers everything below. Epic order is priority order; nesting is sub-epics. Then read every task under `queue/tasks/` and every decision in `queue/decisions/`, and:

- Align to the FOCUS. `queue/objectives.json` names one `focus` epic and stages every epic `now`, `next` or `later`. Work serving the focus outranks everything. Work serving a `next` epic is parked at p3 unless it unblocks the focus, and its goal must say how. Work serving a `later` epic is dropped, not parked: it will be re-created when that epic is staged, and a queue full of someday-work is what stops the app from finishing anything.
- Tag every task with the `epic` it serves. A task that cannot name one is work for its own sake: drop it and say so.

- Dedupe: merge duplicate or overlapping tasks (keep the better-written one, fold notes in, drop the other with `node queue/bin/queue.mjs status <id> dropped "duplicate of <keeper>"`). `node queue/bin/queue.mjs search "<the words of the problem>"` finds near-twins that share no words in their titles, which is most of them.
- Apply the follow-up bar (at the end of this prompt) to what is already in the queue, not just to what you file. A task nobody using the app, reading the dashboard or running the loop would notice does not belong in the queue: fold its content into the task nearest it with `node queue/bin/queue.mjs log <id> "..."` and drop it, saying where it went. Anything describing something actually broken stays, however small.
- Reprioritize: move tasks whose priority no longer matches reality with `node queue/bin/queue.mjs priority <id> <priority>`. Blocked-on-user tasks stay where they are; decision resolution already requeues them.
- Spot-check the evidence on every new `p0-critical` and `p1-high` bug before it is allowed to run first. A bug the loop filed against itself must carry, in its `notes`, the command that shows the problem and that command's output (`queue/bin/runner-prompt.md` requires it). Run that command yourself. If it passes, or if there is no command in the notes at all, the bug does not get the top of the queue: drop it to `p2-normal`, retitle it as the open question it really is, and record in its log what you ran and what you saw. Two unreproduced p1 bugs on consecutive days in September 2026 each spent a runner cycle at the front of the queue on a problem that did not exist. A bug whose `source` is `user` is exempt: their report is the evidence and it stays p1.
- **Bugs before features, since 2026-12-24.** The user: "fundamental bug fixes should be prioritized before we keep adding more features". In p1-high every bug fix, reliability or speed task sorts ahead of every feature, whichever epic it belongs to; this wins over the focus-first order. Features start at seq 1000 and sun and sky's realism stays last. A bug that loses work, crashes, exports something wrong or stalls the app is p1-high wherever it sits; a cosmetic one keeps its priority. Holds until the user lifts it.
- Resequence: every task carries `seq`, the sort order within its priority (the loop claims lowest first). Decimals exist so a task can slot between two others without touching the rest. A new task for the focus (the focus epic or any epic under it) is filed after the last open focus task and the last of the user's own asks at the head of its priority, and before the first open task of any other epic, in the order it was filed; every other new task goes to the end (`focusSeq` in `queue/bin/queue-lib.mjs`). During triage, renumber each priority's OPEN tasks back to clean ascending steps of 10 (`node queue/bin/queue.mjs seq <id> <n>`), preserving relative order except that the same rule holds: the user's own asks first, then focus work, then everything else, and give any task missing a seq one at the end.
- Repair: any task left `in_progress` with no live runner gets reset (`node queue/bin/queue.mjs guard`). A task with `heldBy` is in somebody else's hands (the intake window, via `queue.mjs hold`): guard leaves it alone and so do you; never reset or claim it by hand. Tasks with unmet or circular deps get fixed or flagged.
- Settle any leftovers still in limbo: `node queue/bin/leftovers.mjs list` names every set of changed files a runner walked out on that nobody has taken back. A record whose task is still open clears itself the next time that task is claimed, so leave it. A record belonging to a task that is finished or dropped, or to the digest or manager pass, has nobody coming back for it: look at what is in it (`git stash show -p <sha>`), and either file a task to finish the work or drop the stash, then `node queue/bin/leftovers.mjs clear <recordId> "<what you decided>"`. Never clear one without looking: the whole point of the record is that somebody decides rather than it being committed by accident.
- Groom for READABILITY first: every open task needs a plain-language `goal` (one or two sentences, no file or class names, written for someone who has never seen the codebase) and an `acceptance` checklist of verifiable items. Backfill both wherever they are missing or where the goal is really a jargon blob. Then rewrite vague titles/notes so any future runner can execute without archaeology. Ensure every pending task has at least one concrete acceptance item. Titles name the OUTCOME and never encode status ("blocked", "in progress", "done" in a title is a bug; status lives in the status field and the dashboard renders it).
- Keep the test run quick: `Scripts/test-weights.sh --check` (40 seconds) measures every test suite with no weight in `Scripts/test-weights.tsv` and exits 1 naming any that takes over ten seconds. File one task for what it names: share the suite's setup, use a smaller input, and measure the weights again. The whole run grew from 2 minutes to 16 between 2026-10-30 and 2026-12-24 because nothing looked.
- Record one history event summarizing the pass: `node queue/bin/queue.mjs event triage '{"summary":"<counts: merged, moved, reset, groomed>"}'`.

## 2. Design review pass (evidence, then judgment)

Before writing the digest, do a real design review of the last 24 hours. Evidence first: read the task logs of everything completed or blocked, the decisions opened and resolved, and skim `shared/UX-PATTERNS.md` and `shared/AGENTS.md` against what actually got built. Then answer four questions:

- **Is the IA sound?** Did any surface this cycle have to bend the shell/dock/navigation vocabulary (UX-PATTERNS sections 1 to 3) to get its job done? A rule that had to bend is a finding.
- **Are we missing components or guidance?** What did runners hand-roll that the design system should own? Anything built twice is an extraction candidate: queue a task for it.
- **What UX issues keep recurring?** Patterns across audits, decisions, and fixes (control misuse, spacing drift, unclear affordances, copy problems). Name the pattern and the pages it hit, not one-offs.
- **Do the documented rules need a scrub?** Where reality has moved past a rule, or a rule keeps getting violated because it is unclear, queue a scrub task for that document (AGENTS.md, UX-PATTERNS.md, docs/design/*.md) and say which rule and why.

- **Did visual work carry a bar the weak version fails?** For every task filed or closed in the last 24 hours whose value is how something looks or moves, check that its acceptance holds a measured bar today's weak version would fail, plus a reel and a card (`runner-prompt.md`, "Work about how something looks or moves"). Add the bar to an open task that lacks one; for a closed one, open its audit pictures and, if they still show the weak version, reopen it. Rule checks alone let seven title tasks close done on 2026-10-11 with flat, already-visible titles in their own frames.

- **Is a key card asking what the rule already says?** For every open decision about which key a command gets, check it against UX-PATTERNS §7 ("How a key is chosen": Photoshop's key wins on a picture, Premiere's on a video, the other command moves). If the rule answers it, say so in the digest by card, with the option the rule picks, so the user can clear it in one click; do not answer it for them. If runners keep filing such cards, that is a finding against the runner prompt.

Strong findings become queued tasks, and the review cites its evidence (page names, task ids); no vibes-only claims.

**Judge the focus feature as a user, not as a builder.** Open the audits in `queue/audits/`, and for the feature in focus ask: could someone try this from the audit alone? Is anything in it clumsy, surprising, or ceremonial? Could someone reach it at all, in Next with default settings, without turning anything on? A feature behind a switch that is off by default is not ready to try, whatever its audit says. The user's mocks are the floor, not proposals: a surface that falls short of its mock, or a mock page rewritten to match the code, is a finding, and a mock faithfully implemented is still only the minimum. Findings here become tasks against the focus epic.

## 3. Write the digest

Create `queue/digests/<YYYY-MM-DD>.md` (today's date) with exactly these five sections:

```
# Daily digest <YYYY-MM-DD>

## Summary
What happened in the last 24 hours: tasks completed (with one line each on what shipped), tasks started or blocked, decisions opened and resolved, notable commits (check `git log --since="24 hours ago" --oneline`). Lead with the single most important development. If nothing happened, say so plainly and why (loop stopped, everything blocked, etc).

End this section with **where the day went**, from `node queue/bin/loop-day.mjs --hours 24`: paste its four numbers and say in one sentence whether building was the majority of the day. Overhead nobody measures grows, which is how re-running walks reached 58 per cent of the loop's wall clock by 2026-09-21 before anybody noticed. Two things are worth calling out when you see them, because each costs about two hours: **more than one full-set run** in the window (the floor is seventy two hours, so a second one inside three days means something reset it, and `queue/loop.log` now prints the reason beside every sweep it starts), and **a run that went blind** (`queue/sweep/blind.json`), which answers nothing and buys a re-run. Either one gets a sentence here rather than a task.

## Reflections
Forward-looking and honest: feature ideas worth queueing, ways to improve this process (loop, queue, dashboard), and ways to improve the Photonz app itself. When an idea is strong, actually queue it (`queue.mjs add`) and reference the task id here.

## Design review
The findings from the design review pass, with evidence: IA soundness (what bent, if anything), missing components or guidance (what got hand-rolled, what was queued for extraction), recurring UX issues (the pattern and where it hit), and rule scrubs queued (which document, which rule, why). If the day was genuinely clean, say so and name what was checked.

## Ready to try
Any feature that became playtestable in the last day, reachable in Next with default settings, one short paragraph each,
linking its audit in `queue/audits/`. If nothing became playtestable, say so and
say what is closest, so the user can see the next thing coming.

## Triage review
What the triage pass changed and why: merges, priority moves, resets, grooming. Include the before/after open-task counts per priority.
```

## 4. Finish

- `node queue/bin/queue.mjs event digest '{"file":"<YYYY-MM-DD>.md"}'`
- Commit the digest and any triaged task files to main with message `queue: daily digest + triage <date>`, then push: `git pull --rebase --autostash origin main && git push origin main` (on rebase conflict: abort, leave the commit local, note it in the digest).
