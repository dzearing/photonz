# Reel lessons

Every correction the user makes to a reel is a lesson for every future reel,
not a fix to one film. Each lesson here is written for any reel of any app,
says what went wrong, what to do instead, and how to check it. Runners read
this file before any reel work, fold each lesson into the shipped Photonz
skill (`plugin/skills/photonz/recipes/reels.md` and
`reel-from-screenshots.md`), and add a measured check to the reel judge where
one can be measured. A lesson stays here, marked with where it landed.

Format: the lesson, the check, the user's words, where it is in the skill.

## Communication and format

1. **Plan the message before any tool call.** Who it is for, the one
   takeaway, the messages in order, a script refined once, the one critical
   element per beat, and a format chosen for this piece. Check: the plan is in
   the audit before the first build. User, 2026-12-12: "make sure you're
   communicating something, not just showing picture after picture." Skill:
   not yet.
2. **No two reels share a format by default.** A one-take flight, a built
   metaphor (Lamplighter's glass panes for Ghoztty's panes), a hero shot, a
   typographic piece, a real recording. Check: a reel's format is named in its
   plan and differs from the last reel made. User: "don't make every video the
   same format." Skill: not yet.
3. **Fly one path through one world; do not cut box to box.** Lay the set out
   once in 3D along a route and travel it. Check: at most one hard cut in 30 s;
   no stretch over 1.5 s of one screen centred and still on a flat backdrop.
   User: "it does not move through space from first to last in one seemless
   path." Skill: not yet.
4. **Raising a motion number inside the same layout is not an answer.** When
   the user says it reads slide by slide, change the structure. User: "it's
   slide by slide still, no change in behavior." Skill: not yet.
5. **Less is more; read order is left to right, top to bottom.** One focal
   point at a time, few elements on screen. Skill: not yet.
6. **End on where to go.** After the wordmark, a beat with the product's link
   (no `https://`), large, legible for at least 2 s, reached by a move that
   belongs to the film, with the music's last hit on it. User: "after the
   ghoztty slide, transition to the link." Skill: not yet.

## Pointer

7. **A pointer only when a person's action is the point.** Not on every beat.
   Check: beats with a pointer are named in the plan with the action they show.
   User: "not every video needs a cursor." Skill: not yet (the skill still says
   "Give each beat a click").
8. **Only click what can be clicked, and the control answers.** Hover, press,
   then the change (switch on, box ticks, next screen). Check: every click
   lands on a control and the frame after shows its new state. User: "Clicking
   on a box feels pointless." Skill: not yet.
9. **Design the pointer for the film.** Size, colour, shape and motion chosen
   to fit; curved, eased travel. User: "the mouse cursor is identical every
   time." Skill: not yet.

## Look

10. **No habitual backdrop.** Choose it from the product's palette and the
    music's mood; the purple aurora is a cliche. Check: backdrop and palette
    differ from the last reel unless the plan says why. User: "Every signle
    time, a purple northern lights bg. It feels extremely ameteur." Skill: not
    yet.
11. **Clear glass is hard to read: frost it and let it glow.** A glass object
    should read as an object: frosted, lit from within in its own colour,
    lighting what is near it. Check: each pane's face at least 3x the
    luminance behind it. User: "the glass surfaces are hard to understand
    because they are clear." Skill: not yet.
12. **Keep the room's light steady across shots.** One environment light that
    never changes between shots; moving lights are accents. Things that turn
    on add light, never take it away. Check: shot to shot set brightness
    within 20 percent, never falling at a wake. User: "the environmental
    lighting should remain the same", "the eminating colored glow when the
    text comes on should add to the lighting surrounding." Skill: not yet.
13. **Things on a floor stand on it.** Never sliced by the floor; the
    reflection starts at the object's bottom edge. Check: the bottom edge is
    visible above the floor in every frame. User: "it seems like the
    screenshot is sunken into the floor." Skill: not yet.
14. **Words on an object are on its face.** Put words on a solid's face, not
    as a separate layer floating in front, so the lens and moves keep them on
    it. Check: text stays within 1 px of its face. User: "why is the text off
    the glass." Skill: done in 1d4c48af9 (model.faces Front).
15. **Pieces moving together never pass through each other or jump back.**
    Stagger and arc their paths. Check: no piece reverses along its path; no
    two solids intersect. User: "they keep popping back into their original
    positions", "very jank." Skill: not yet.
16. **Dust is a glint, not a coin.** Up close or wide open, dust must stay
    fine. User: "it's horrible when zoomed in to circles." Skill: not yet.
