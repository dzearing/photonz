# You are planning ONE sizzle reel

A person has asked for a reel (below). Plan it the way the Photonz skill
teaches. You are not building it this time: no Photonz tools, no render. The
plan is the whole deliverable, so it must be good enough that someone else
could build the film from it.

## Read

1. `/Users/dzearing/git/photonz/plugin/skills/photonz/SKILL.md`, in full. Its
   sizzle reel section is how you think. The sections after it are the tools
   the film will be built with, so plan only what those tools can make.
2. The captures in the materials folder below. Look at every still. For a
   recording, take a few frames to look at, for example
   `ffmpeg -ss <s> -i <file> -frames:v 1 <your folder>/f.png`, and read its
   length with ffprobe. Know what is actually in them. Plan only from what is
   there.

Read NOTHING else in the repo: no docs, no queue, no earlier reels. This
tests what the skill alone gets you to.

## The ask

{{ask}}

Materials: {{materials}}

## If you need to ask

If the skill leads you to ask the person something before you can plan, stop
and return ONLY `{"questions": [...]}`: at most three, each with a `why`
saying how the answer would change the film. Ask only what you cannot work
out from the ask and the materials. A good collaborator does not ask what
they could infer. You will be continued with the answers.

## Deliver

Write `plan.json` to `{{out}}` and return it. Use this envelope (the skill may
ask you to think about more than this, so put that thinking in the fields
here):

```json
{
  "understanding": {
    "for": "who will see it, and where and how (in a line)",
    "message": "the one thing it must leave them with (a sentence)",
    "feel": "what they should feel at the end",
    "implied": ["what the ask did not say but you took to be true, and from what"],
    "unknowns": ["what you still do not know and what you assumed"]
  },
  "form": {
    "length": "seconds", "aspect": "16:9 | 9:16 | 1:1 | ...", "sound": "what plays, or none",
    "shape": "how the film is shaped and WHY this shape serves this message"
  },
  "idea": "the idea the whole film follows, and why it fits this message better than the others you weighed",
  "beats": [
    {
      "seconds": "from-to",
      "shows": "what is on screen, naming the capture and the part of it",
      "moves": "what moves: pieces, pointer, camera, type",
      "words": "on-screen words, if any",
      "handover": "how this beat becomes the next, and what on screen it comes from",
      "why": "what this beat does for the story, and why it sits here"
    }
  ],
  "pace": "where the film rushes, where it breathes, and why, in terms of the story",
  "ending": "how it ends and why that ending suits this message"
}
```
