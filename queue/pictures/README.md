# Pictures

Stills that show how a piece of work looks, version by version: before, each
step, now, and the photograph it aims for. Shown on the dashboard's Pictures
page (http://127.0.0.1:8791/#pictures), where any two versions of a subject
slide over each other.

Add one with `node queue/bin/picture-add.mjs <image> --task <id> --of "<subject>"
--version "Before" --kind before|step|now|reference --says "<one plain sentence>"`.
Same `--of` and `--task` means the same subject. Draw each version from the same
view at the same size. Never copy a file in by hand: the page reads the list.

Somebody else's photograph goes in with `--private --credit "..."`: it lands in
`private/`, which git ignores, because this repo is public.
