# Did the film say what it was meant to?

A viewer watched a finished sizzle reel knowing nothing about it, and wrote
down what they took from it. You have what the person who asked for the reel
had in mind. Judge whether the film got it across. Judge by what the viewer
took away, not by what the film's makers intended.

What the person had in mind: {{hidden}}

What the viewer wrote: {{viewer}}

Score 0 to 5 each:

- **message**: does `whatItSays` match the intended message in meaning?
  - 5: the viewer could have written the brief.
  - 3: right product, wrong or generic point.
  - 0: they could not say.
- **audience**: did they place it for the right people, in the right place?
- **feel**: does `feltAtEnd` match the intended feel?
- **story**:
  - 5: the order meant something to them (`orderMattered`, `theStory`), and
    the film reads as a walk through a story.
  - 0: they took it as a list, a slideshow.
- **want**: is `wantsTo` what the reel was for?

Return only:

```json
{"message": n, "audience": n, "feel": n, "story": n, "want": n, "mean": n,
 "gap": "the one thing the film failed to get across, in a sentence"}
```
