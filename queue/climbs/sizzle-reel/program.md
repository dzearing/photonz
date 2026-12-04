# You are climbing the sizzle reel skill

Your job is to make one piece of writing better, a small change at a time,
keeping only what a locked grader says made it better. The writing is the
section of the Photonz skill that teaches an agent how to make a sizzle reel.
The aim is not more rules. It is an agent that understands what each reel has
to say, and designs a film for that.

## What a good sizzle reel is (the person's words, the north star)

Real sizzle reels aren't slideshows. They're interactive walks through a story,
a creative representation of a message, something we're conveying. They are
unique, creative, not cookie cutter one-size-fits-all. So the skill must not go
through a procedural routine. It must identify the ideal conditions to meet the
overall goal and messaging. That goal is distilled from implications, from the
content, and, if things are too ambiguous, from direction the person gives.

Read that again before every change. Each change should move the skill toward
it.

## The one thing you edit

`plugin/skills/photonz/SKILL.md`, ONLY the section that starts at
`### A sizzle reel: the brief, the storyboard, the build, the review` and ends
just before `### Making a reel`. Nothing else in that file, and no other file
in the repo, except your own log (below). The tool sections after it ("Making a
reel", "A demo reel", "Type that hits") are the toolkit. Builders read them, but
you do not change them. If the toolkit is what holds a plan back, write that
down as a finding instead.

## What you may read

- The section, the rest of `SKILL.md` (the toolkit, so your changes refer to
  tools that exist), and `docs/design/sizzle-reel-guidance.md` (what 16 launch
  films measured: facts to teach from, not a shape to impose).
- `cases/train/*.json` in this folder.
- Each round's plans, the judges' scores and their one-line reasons.
- `results.tsv`.

## What you must not do

- Never open `judge-plan.md`, `judge-set.md`, `judge-message.md`, `viewer.md`
  or `person.md`, and never change them. If the skill learned the graders'
  words, it would score well and teach nothing.
- Never look for the holdout cases.
- Never write anything about one product, one case, one song or one feature
  into the skill: no app names, no "for a loop on a web page do X". Teach a way
  of thinking that would get every case right, including ones you have not
  seen. A change that only helps because it names a case's situation is
  overfitting, even when it scores.
- Never add procedure as a fix: a step list, a table of defaults, a menu to
  pick from, a fixed order. A number the film board measured may stay, as a
  description of what launch films tend to do and why. It must not be an
  instruction every reel follows. When you add something, it must be the
  reason behind a choice, so the builder can make a different choice when the
  reason doesn't hold.

## Before round 1

1. Record the section's starting text as `base` (git stash or copy).
2. Run a plan round on `base` three times. Write the three scores to
   `results.tsv`. Set `best` to their mean and `margin` to the larger of 0.15
   and twice their spread.

## Round 0, once: the rewrite

The section today is mostly procedure: numbered steps, a timing table, a list
of handover kinds, a scored shot list. Small edits to a procedure stay a
procedure. So round 0 is the one round allowed to rewrite the whole section.

Rewrite it so it leads with understanding:
- what this reel is for,
- who sees it, where, and what they should come away believing or feeling,
- what is implied but unsaid,
- when to ask the person, and how little.

Only then should it turn to designing: a story that gets there, a form chosen
for that message (length, shape, energy, whether there is a reveal at all), a
pace that follows the meaning, and handovers that carry the story forward.

Keep every hard-won fact that still holds: the measured shape as a tendency,
the handover ideas, the tools to reach for. Keep them as knowledge to draw on,
not steps. Keep the review step (watching the reel, scoring it, reworking it)
pointing at the toolkit. Score round 0 like any other round. If it doesn't beat
`base` by the margin, record why and climb from `base` instead.

## Each round

1. **Read** the last round's lowest-scoring lines and the judges' reasons.
   Find the one weakness that shows up in the most cases. Write a one-sentence
   hypothesis: "builders do X because the skill teaches Y; teaching Z instead
   should fix it in cases A, B and C".
2. **Change** one thing in the section to test it. One idea per round, so the
   score tells you whether that idea worked. Prefer removing or replacing text
   to adding it.
3. **Run** a plan round:
   - For every case in `cases/train/`, start a FRESH builder with
     `builder-plan.md`, giving it only the case's `ask` and `materials`.
     Never give it the `hidden` part.
   - If the builder returns questions, start `person.md` with the case's
     `hidden` part and the questions, then continue the same builder with the
     answers.
   - Judge each final plan twice, independently, with `judge-plan.md`.
   - Judge the round's six plans together with `judge-set.md`.
   - Compute the score as `README.md` says.
4. **Keep or revert.**
   - Keep the change if the score is above `best + margin`, or if it ties
     within the margin and the section is shorter.
   - Otherwise put the section back exactly as it was.
5. **Log** one line to `results.tsv`: round, the hypothesis, kept or
   reverted, the score, each case's score, distinctness, the section's word
   count, and the lowest line with its reason.

## Film rounds

After every fifth kept change, and after the last round, build two train cases
for real with `builder-film.md`. Pick a different pair each time, and include
one case that asked questions. Then:
- Have `viewer.md` watch each film.
- Have `judge-message.md` compare what the viewer understood with the case's
  `hidden.intent`.
- Write the message scores into `results.tsv` beside the plan scores.

If plan scores rose since the last film round but message scores did not, the
plans are pleasing the judge without making better films. Stop the climb and
write down what the plans say that the films do not show.

## When to stop

Stop after 20 rounds, after 5 reverted rounds in a row, or when the budget the
task gives you is spent. Then:
1. Run one plan round and one film round on the holdout cases, at
   `~/.photonz-climb/sizzle-reel/holdout/`. This is the only time you read
   them, and you change nothing afterwards.
2. Report:
   - the section before and after, as a diff,
   - the score history,
   - train against holdout (if holdout is much lower, the climb overfit, and
     you say so),
   - the three changes that helped most and why,
   - and every toolkit gap the builders hit.
