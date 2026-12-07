#!/bin/zsh
# Drills the skill refresh every launch of Photonz runs (AgentSkillRefresh,
# Sources/Photonz/Agent/AgentSkillKeeper.swift) with the REAL probe app on real
# home folders made for it, never the person's own:
#
#   stale     Photonz's old copy for Claude Code and Copilot, the probe's own
#             server registered for both          -> both updated, kit included
#   theirs    a skill named photonz Photonz never put there -> untouched
#   other     the copy belongs to another build's server   -> untouched
#   absent    nothing installed                             -> nothing installed
#
# Usage: queue/bin/skill-refresh-drill.sh [--no-build]
# Builds dist/Photonz Probe.app first unless --no-build. Exits 0 when every
# case reads as above, 1 otherwise. Each probe it launches quits by itself
# (--agent-skill-diag) and is killed after 60 s if it has not.
set -u
REPO="${0:A:h:h:h}"
cd "$REPO" || exit 1
APP="$REPO/dist/Photonz Probe.app"
if [[ "${1:-}" != "--no-build" ]]; then
  Scripts/build-app.sh --probe >/tmp/skill-refresh-drill-build.log 2>&1 \
    || { echo "!! probe build failed: /tmp/skill-refresh-drill-build.log"; exit 1; }
fi
HELPER="$APP/Contents/Helpers/photonz-mcp"
BUNDLED="$APP/Contents/Resources/AgentSkill/photonz"
[[ -x "$HELPER" && -f "$BUNDLED/SKILL.md" && -f "$BUNDLED/.photonz-skill-stamp" ]] \
  || { echo "!! the probe carries no stamped skill: $BUNDLED"; exit 1; }
ROOT="$(mktemp -d /tmp/skill-refresh-drill.XXXXXX)"
FAILED=0
trap 'rm -rf "$ROOT"' EXIT

register() { # home tool command
  local home=$1 tool=$2 command=$3
  if [[ $tool == claude ]]; then
    printf '{"mcpServers":{"photonz-probe":{"type":"stdio","command":"%s","args":[]}}}\n' "$command" > "$home/.claude.json"
  else
    mkdir -p "$home/.copilot"
    printf '{"mcpServers":{"photonz-probe":{"type":"local","command":"%s","args":[],"tools":["*"]}}}\n' "$command" > "$home/.copilot/mcp-config.json"
  fi
}
old_skill() { # folder marked
  mkdir -p "$1"
  print "# old skill" > "$1/SKILL.md"
  [[ $2 == marked ]] && print "/Applications/Photonz.app" > "$1/.installed-by-photonz"
}
run_probe() { # home -> prints the diag file
  rm -f /tmp/photonz-agent-skill-diag.txt
  # -g: in the background, so it never takes the front from whoever is at the Mac.
  open -g -n -a "$APP" --args --agent-skill-diag "$1"
  local waited=0
  while [[ ! -s /tmp/photonz-agent-skill-diag.txt ]] && (( waited < 600 )); do sleep 0.1; (( waited++ )); done
  waited=0
  while pgrep -f -- "--agent-skill-diag $1" >/dev/null && (( waited < 100 )); do sleep 0.1; (( waited++ )); done
  local left; left=$(pgrep -f -- "--agent-skill-diag $1")
  if [[ -n "$left" ]]; then kill $left 2>/dev/null; sleep 1; kill -9 $left 2>/dev/null; echo "!! probe did not quit by itself"; fi
  cat /tmp/photonz-agent-skill-diag.txt 2>/dev/null || echo "!! no answer from the probe"
}
check() { # label condition-description command...
  local label=$1; shift
  if "$@"; then echo "   ok    $label"; else echo "   FAIL  $label"; FAILED=1; fi
}
same_as_bundle() { cmp -s "$BUNDLED/SKILL.md" "$1/SKILL.md" && [[ -f "$1/demo-reel/README.md" ]] && [[ -d "$1/recipes" ]] \
  && [[ "$(cat "$1/.installed-by-photonz")" == "$APP" ]] && cmp -s "$BUNDLED/.photonz-skill-stamp" "$1/.photonz-skill-stamp"; }
still_old() { [[ "$(cat "$1/SKILL.md")" == "# old skill" ]]; }

echo "==> stale: Photonz's old copy, this build's server registered"
H="$ROOT/stale"; mkdir -p "$H"
old_skill "$H/.claude/skills/photonz" marked; old_skill "$H/.copilot/skills/photonz" marked
register "$H" claude "$HELPER"; register "$H" copilot "$HELPER"
run_probe "$H" | sed 's/^/   | /'
check "Claude Code's copy is this build's, recipes and kit included" same_as_bundle "$H/.claude/skills/photonz"
check "Copilot's copy is this build's" same_as_bundle "$H/.copilot/skills/photonz"
check "nothing half-swapped is left beside it" test "$(ls -A "$H/.claude/skills")" = photonz

echo "==> theirs: a skill named photonz that Photonz never put there"
H="$ROOT/theirs"; mkdir -p "$H"
old_skill "$H/.claude/skills/photonz" unmarked; register "$H" claude "$HELPER"
run_probe "$H" | sed 's/^/   | /'
check "left exactly as it was" still_old "$H/.claude/skills/photonz"

echo "==> other: the tool runs another build's server"
H="$ROOT/other"; mkdir -p "$H"
old_skill "$H/.claude/skills/photonz" marked; register "$H" claude "/Applications/Photonz.app/Contents/Helpers/photonz-mcp"
run_probe "$H" | sed 's/^/   | /'
check "left for the build the tool runs" still_old "$H/.claude/skills/photonz"

echo "==> absent: Photonz was never installed"
H="$ROOT/absent"; mkdir -p "$H"; register "$H" claude "$HELPER"
run_probe "$H" | sed 's/^/   | /'
check "nothing installed" test ! -e "$H/.claude/skills/photonz"

if (( FAILED )); then echo "==> FAILED"; exit 1; fi
echo "==> every case read as it should"
