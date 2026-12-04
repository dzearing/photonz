# Climb: how the sizzle reel skill thinks

A hill climb on the part of the Photonz skill that decides what a reel says
and how it moves: understanding the ask, the story, the pacing and the
handovers. It is Karpathy's autoresearch loop (one file edited, a grader
locked, a change kept only if the score goes up) aimed at the skill's
judgement rather than at code.

## What we are climbing toward

A sizzle reel is not a slideshow. It is a walk through a story, a creative
telling of one message. Two reels are never the same, because they are
designed for a different message, audience and moment. So the skill must not
run a procedure (a fixed shape, a list of moves, a menu of transitions). It
must work out what the reel has to say from the ask, what the materials show,
and what is implied (who will see it, where, why now). It asks the person only
when the answer would change the film and cannot be inferred. Then it builds
the conditions that best serve that message: the form, the story, the pace and
every handover follow from it.

The cases are built to punish a procedure. The same captures appear under
different asks, so a plan that does not change when the message changes loses.
Some asks make the usual launch shape wrong: a silent loop, a vertical teaser,
an audience the captures do not show. Some are too vague to plan without
asking.

## Files

| File | Who reads it | What it is |
|---|---|---|
| `program.md` | the climber | the loop's rules: what to change, how a round runs, what is kept |
| `builder-plan.md` | a fresh builder, each case, each round | make the plan for one reel from the skill alone |
| `person.md` | a stand-in for the person | answers a builder's questions from the case's hidden intent, as a busy person would |
| `judge-plan.md` | a blind judge, each case | scores one plan against the case's intent |
| `judge-set.md` | one judge, each round | scores whether the round's plans are cookie cutter |
| `builder-film.md` | a fresh builder, film rounds | builds the planned reel in Photonz Probe |
| `viewer.md` | a viewer who knows nothing | watches a finished reel and says what it told them |
| `judge-message.md` | a judge | compares what the viewer took away with what the reel was meant to say |
| `cases/train/*.json` | builders (the `ask` only), judges (all) | the six cases the climb sees |
| `results.tsv` | the climber | one line per round |

The holdout cases are kept out of the repo, at
`~/.photonz-climb/sizzle-reel/holdout/`, so the climber cannot read them.
They are run once, at the end. Captures for every case are at
`~/.photonz-climb/sizzle-reel/captures/<product>/` (copied out of `/tmp` on
2026-12-04 so they survive a restart).

## The two tiers

**Plan rounds** are the climb. A builder writes the plan only, from the skill
and the captures, with no app and no render. That makes a round about ten
minutes instead of hours. Everything the climb is about (the message, the
story, the form, the pace, the handovers) shows in the plan.

**Film rounds** check that a better plan makes a better film. After every
fifth kept change, and at the end, two cases are built for real. A viewer who
has seen neither the ask nor the plan watches each one. A judge then checks
whether the viewer came away with the message. If the plans climb but the
films don't, the plan judge is being fooled. Stop and fix the judge before
climbing on.

## The score

For each case, two independent runs of `judge-plan.md` give six lines, each
scored 0 to 5. The case score is the mean of those lines over both runs. If
grounding scores under 3, the case is capped at 2: a plan that shows things
the captures do not have is not a plan.

The round score is 0.75 × the mean case score + 0.25 × the `judge-set.md`
distinctness score. It runs 0 to 5.

The score is a noisy model judgement. So before round 1 the baseline is scored
three times, and the margin is the larger of 0.15 and twice the spread of
those three. A change is kept only if it beats the best score by more than the
margin. A change that ties on score but shortens the section is kept.

## Running it

It runs as a queue task in the go loop. Never run it in the intake window. It
needs about 25 agent sessions per plan round (6 builders, up to 6 more turns
answering questions, 12 judges, 1 set judge), and 20 rounds is a long night.
Film rounds need Photonz Probe and follow `builder-film.md`.
