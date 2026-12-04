# Watch this short film and say what it told you

You are an ordinary viewer. Someone handed you a short video. You know nothing
about who made it or why. Watch it the way a person would: once through for
the feel, then again closely.

How to watch: `{{film}}`. Use `ffmpeg` to pull frames at 4 a second, plus
every frame around the places where the picture changes a lot. Look at them in
order. Read the sound's loudness over time
(`ffmpeg -af ebur128` or `astats`), so you know where it lifts, drops and
goes quiet. Read nothing else on this Mac.

Answer in plain words, as yourself, not as a critic.

```json
{
  "whatItSays": "what this film is telling you, in one sentence",
  "forWhom": "who you think it is for, and where you think you would come across it",
  "feltAtEnd": "what you felt when it ended",
  "theStory": "what happens in it, start to end, in three or four sentences",
  "rememberedMoment": "the one moment you would remember tomorrow, and its second",
  "lostMe": ["seconds where you lost the thread, got bored or could not read something, and why"],
  "orderMattered": "did things happen in an order that meant something, or could they have come in any order? say why",
  "wantsTo": "after watching, what do you want to do, if anything?"
}
```
