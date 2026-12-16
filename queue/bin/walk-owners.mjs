// Which open task owns a failing walk, for the walk check
// (queue/bin/walk-check-record.mjs). Kept from sweep-notes.mjs when the
// whole-set sweep and its notes block went on 2026-12-16.

// The name of a walk as the walk check knows it: "border-effect-walk", never
// "Scripts/playtest/border-effect-walk.json". Somebody declaring a walk reaches
// for the path they just ran, so both spellings are read as the same walk.
export function walkName(s) {
  return String(s || '').trim().replace(/^.*\//, '').replace(/\.json$/i, '').trim();
}

// The walks a task SAYS it owns, or null when it has not said anything.
//
// An empty list is a statement too, and an important one: a task ABOUT the walk
// machinery quotes walk names as examples, and without a way to say "I own none
// of these" it claims every walk it talks about. That is how this very task came
// out owning dock-picked-first-walk on 2026-09-14.
export function declaredWalks(task) {
  const raw = task && task.walks;
  if (raw == null) return null;
  const list = (Array.isArray(raw) ? raw : String(raw).split(',')).map(walkName).filter(Boolean);
  return [...new Set(list)];
}

// Which open tasks own each failing walk, asking the task first and reading its
// prose only as a fallback.
//
// Two rules, and they are the whole of it:
//   A task that declares its walks is TAKEN AT ITS WORD. Its prose is not read
//   at all, so naming a walk as an example no longer claims it.
//   For a walk somebody declared, the tasks that only mention it are dropped.
//   The guess is what you get when nobody has said, not a second opinion.
// A walk name is long and specific enough ("border-effect-walk") that a task
// mentioning it is usually about it, which is why the guess is worth keeping;
// it was also wrong often enough to be worth labelling. The standing task
// itself is skipped, and so is anything finished.
//
// `waiting` is true when EVERY owner is blocked on one of the user's cards.
// Such a walk still goes onto its owner, but nobody will claim that task until
// the card is answered, so the standing walk task takes it as well
// (`isWaiting`). On 2026-10-16 path-outline-align-walk sat failing on a task
// that had been blocked on a card since 2026-10-08.
export function ownersOfWalks(failed, tasks, standingId) {
  const open = (tasks || []).filter((t) => t.id !== standingId && !['done', 'dropped'].includes(t.status));
  const said = open.map((t) => [t, declaredWalks(t)]);
  const blocked = new Set(open.filter((t) => t.status === 'blocked').map((t) => t.id));
  const owners = {};
  const own = (ids, declared) => ({ ids, declared, waiting: ids.every((id) => blocked.has(id)) });
  for (const name of failed) {
    const walk = walkName(name);
    const declared = said.filter(([, w]) => w && w.includes(walk)).map(([t]) => t.id);
    if (declared.length) { owners[name] = own(declared, true); continue; }
    const guessed = said
      .filter(([, w]) => w === null)
      .filter(([t]) => [t.title, t.goal, t.notes].concat(t.acceptance || []).filter(Boolean).join('\n').includes(walk))
      .map(([t]) => t.id);
    if (guessed.length) owners[name] = own(guessed, false);
  }
  return owners;
}

// A failing walk the standing task has to take: nobody owns it, or everybody
// who does is waiting on a card.
export function isWaiting(owner) {
  return Boolean(owner?.ids?.length && owner.waiting);
}

// How a walk whose owners are all waiting reads on the standing task.
export function waitingNote(walk, owner) {
  return `${walk} (owned by ${owner.ids.join(', ')}, which ${owner.ids.length > 1 ? 'are' : 'is'} waiting on a card)`;
}
