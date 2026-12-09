#!/bin/zsh
# run-round.sh <round dir> <skill folder>: six fresh agent sessions at once, each bounded (SIZZLE_MINUTES);
# the remake (7) starts when take 1 has its storyboard.
R="$1"; SKILL="$2"; REPO=/Users/dzearing/git/photonz; A=/tmp/sizzle-eval-4/apps
mkdir -p "$R"
export SIZZLE_MINUTES=40
run() { local n="$1" product="$2" brief="$3"; shift 3
  ( SIZZLE_PRODUCT="$product" SIZZLE_BRIEF="$brief" "$REPO/Scripts/sizzle-cost-eval.sh" asis "$SKILL" "$R/$n" "$@" > "$R/$n.log" 2>&1; echo done > "$R/$n.done" ) &
}
B1="make a 30 second sizzle reel of GeoGebra's graphing calculator to open a training afternoon for secondary school maths teachers, on a big screen with sound."
run 1 "GeoGebra Graphing Calculator, a free graphing calculator in the browser" "$B1" $A/geogebra/*.png
run 2 "Hoppscotch, a free open source API client in the browser" "make a 15 second reel of Hoppscotch for backend developers scrolling a social feed. It plays muted and repeats, so it has to work with no sound." $A/hoppscotch/*.png
run 3 "BeepBox, a free chiptune music maker in the browser" "make a 30 second sizzle reel of BeepBox for a game jam livestream, for indie game makers who need music for their game this weekend; sound on." $A/beepbox/*.png
run 4 "Haikei, a web app that generates SVG backgrounds, waves and blobs" "make a 60 second launch reel of Haikei for a YouTube pre-roll aimed at web designers who need backgrounds and shapes for their sites, sound on." $A/haikei/*.png
run 5 "Google Fonts, a free library of open source typefaces" "make a 15 second reel of Google Fonts to open a talk about typography at a design meetup, sound on." $A/fonts/*.png
run 6 "Photonz, a Mac photo, screenshot and video editor" "make a 60 second sizzle reel of Photonz for its App Store page, sound on, for Mac people who make screenshots and screen recordings every day." $A/photonz/*.png
# The remake reads take 1's storyboard, written before its first make_reel call.
for i in {1..600}; do [[ -s "$R/1/reel.storyboard.json" || -f "$R/1.done" ]] && break; sleep 3; done
SB=$(cat "$R/1/reel.storyboard.json" 2>/dev/null | tr '\n' ' ')
run 7 "GeoGebra Graphing Calculator, a free graphing calculator in the browser" "make another take of the 30 second GeoGebra sizzle reel that opens a training afternoon for secondary school maths teachers (big screen, sound on). Here is the first take's storyboard; make a different film: $SB" $A/geogebra/*.png
wait
