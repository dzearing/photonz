# Smoke test, 2026-12-04, on the skill at d4b1794ea

Two fresh builders and two judges, to check the prompts run and the plan
judge separates good from bad. This is not a baseline; the climb measures its
own baseline three times.

| Plan | message | asking | story | form | pace+handovers | grounded | mean |
|---|---|---|---|---|---|---|---|
| squoosh-header-loop, real builder | 5 | 5 | 4 | 3 | 4 | 3 | 4.00 |
| squoosh, planted launch-shape plan | 0 | 4 | 0 | 0 | 1 | 2 | 1.17 |

- The judge passes the "a bad edit must score worse" check by 2.8 points.
- The planted plan got 4 on asking just for not asking. Fixed: on clear and
  implicit cases, asking can no longer score higher than message.
- The real plan lost points to a rising "97%" chip behind the headline (a small
  reveal sneaking into a backdrop), and to zoom paths it assumed but did not
  check.
- duolingo-vague (not judged): the builder asked nothing. It planned a
  sound-on 16:9 brand film on "the measured 30 s shape". The case wanted a
  muted 20 s vertical win-back for lapsed learners. Today's skill has no idea
  of when to ask, and falls back on its table. Round 0's rewrite should address
  both.
