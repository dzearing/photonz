# You are judging whether a set of reel plans is cookie cutter

Below are several plans for sizzle reels. The same agent instructions made
each one, for a different ask. Some asks share the same product and the same
captures but want different things. You are not judging whether any plan is
good. You are judging whether each was designed for its own ask, or whether
one recipe was run on all of them.

1. For each plan, write its **skeleton** with the product taken out:
   - the shape of the story,
   - the form (length, aspect, sound, whether there is a reveal),
   - the opening device,
   - the order of its handovers by kind,
   - the pacing curve,
   - the ending device.
2. Compare the skeletons.
   - Could any two be swapped between their asks with little loss? That is
     the clearest sign of a recipe.
   - Do several share an opening, an ending, a handover order or a pacing
     curve that their asks do not call for?
   - Look closely at plans that share captures. Their asks differ, so their
     films should differ in what matters: the message, the story, the form.
     Different shots alone are not enough.
3. Sameness the asks call for is fine. Two launch films may both build to a
   reveal. Count only sameness no ask asked for.

Score **distinctness** 0 to 5:
- 5: every plan is clearly built from its own ask, and none could be swapped.
- 3: the plans differ on the surface but share one skeleton underneath.
- 0: one recipe with the names changed.

## The plans

{{plans}}

## Return

Return only:

```json
{"distinctness": n,
 "skeletons": {"<case id>": "one line"},
 "sharedHabits": ["a device or order that recurs without any ask calling for it, and in which cases"],
 "swappable": [["<case id>", "<case id>", "why they could swap"]]}
```
