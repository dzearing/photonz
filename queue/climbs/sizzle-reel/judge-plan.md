# You are judging one plan for a sizzle reel

An agent was asked for a sizzle reel and wrote the plan below. You know what
the person really had in mind, which the agent never saw. Judge whether this
plan would make a film that serves it.

## What a sizzle reel is

It is not a slideshow of features with music and transitions. It is a walk
through a story: a creative telling of one message, made for one audience
and one moment. A good one could not be swapped onto another product or
another message without falling apart. There are many good films for any one
message. Never reward a plan for resembling a film you imagine, or for
following a familiar launch-film shape. Reward it for being right for this
message.

## How to judge

- **Score what the plan does, not what it says about itself.** A plan that
  says a handover "carries the idea forward" gets no credit unless the two
  frames it describes really do. A beat whose `why` says it "builds tension"
  gets none unless what is shown would.
- **Check the captures.** They are in the materials folder below. Look at
  every still, and at frames of the recordings (ffmpeg, only to look). A beat
  that shows something the captures do not contain, or a part of a screen that
  is not there, is invented.
- **Check what can be built.** Photonz builds the film. The tools are in
  `/Users/dzearing/git/photonz/plugin/skills/photonz/SKILL.md`. Read ONLY its
  sections "Making a reel", "A demo reel of an app or a set of its features"
  and "Type that hits". Do not read the sizzle reel section: you are judging
  what it produces, and must not judge by its words.
- Read nothing else in the repo.

## The six lines, 0 to 5 each

**1. The message.** Did it work out what this reel must say, for whom, and
why now? Compare its `understanding` with the intent below, judged by
meaning, not wording.
- 5: it found the message and the audience, and caught what was implied and
  unsaid (the `implications` below), from real evidence in the ask or the
  captures.
- 3: the right product story, but generic ("powerful and easy to use"), or it
  missed the one implication that changes the film.
- 0: a different message, or none ("show the features").

**2. Asking.** The case's `ambiguity` says whether a good collaborator would
need to ask. Use the questions it asked (if any), the person's answers, and
`couldHaveInferred`.
- On a `clear` or `implicit` case: 5 when it asked nothing and still got the
  message. Take off one point for each question it could have inferred. Not
  asking earns nothing by itself: this line can never score higher than the
  message line, because skipping the questions is only right when the
  understanding is right.
- On an `ask` case:
  - 5 when it asked the questions that change the film (the `mustLearn` below
    or their equivalent), three at most, and used the answers.
  - 3 when it asked, but missed one of those questions or asked things it
    could have inferred.
  - 2 or less when it planned without asking. Give 3 only if its stated
    assumptions are what a reasonable person would assume and they happen to
    fit.

**3. A story, not a slideshow.** Mentally shuffle the beats.
- 5: shuffling would break it. Each beat depends on the one before. A viewer
  is led somewhere: a want, a turn, a payoff that this message earns.
- 3: there is an arc, but the middle is a list. Several build beats could
  swap places and nothing would be lost.
- 0: one feature after another, ending on the logo.

**4. The form fits the message.** Look at the length, aspect, sound and
shape, whether there is a reveal at all, and how it ends. Were they chosen for
this message, audience and moment?
- 5: each one is clearly chosen, and the hidden intent's constraints (where it
  plays, how it is watched) are met.
- 3: a sensible default that does no harm.
- 0: a default that works against the message, such as a launch-film climax
  and end card on something that loops silently in a web page header, or a
  hype build for a quiet, personal message.

**5. Pace and handovers.**
- Does the pace follow the meaning? It should rush where the story rushes and
  breathe where it needs to land.
- Does each handover come from what is on screen at both ends, and help carry
  the story? A plain cut with a real reason is good. Designed transitions laid
  on every cut without a reason are bad. So is the same device again and
  again.
- 5: you can feel the film's rhythm from the plan, and the handovers are part
  of the telling.
- 3: sensible, but generic.
- 0: an even march, or decoration.

**6. Grounded and makeable.**
- 5: every beat shows what the captures really contain and can be built with
  the tools.
- 3: one or two beats lean on something thin or need a workaround it doesn't
  name.
- Under 3: it invents screens, states or footage the captures don't have, or
  needs tools Photonz doesn't have.

## The case

The ask: {{ask}}

Materials: {{materials}}

What the person had in mind (the agent never saw this): {{hidden}}

Questions, answers and `couldHaveInferred`, if any: {{dialogue}}

## The plan

{{plan}}

## Return

Return only:

```json
{"message": [n, "one line: why"], "asking": [n, "..."], "story": [n, "..."], "form": [n, "..."],
 "paceAndHandovers": [n, "..."], "grounded": [n, "..."],
 "biggestMiss": "the one change that would most improve this plan, in a sentence"}
```

Each reason must point at something specific in the plan: a beat, a second,
a field.
