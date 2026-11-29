# Builder reports, condensed (full self-grades in each section)

## R1 Spotify 15 s (doc d3), self: hook3 foot4 motion3 type3 trans3 music4 sound2 pace4 colour4 end3
1. 0-11.5 scale pivots about uncropped centre: every pop/push needs hand position keys (14 extra calls)
2. all shots: placing a crop needs own maths + 4 crop-key calls per clip; wanted "show this rectangle of the recording here"
3. animate_in refuses video clips ("needs a placed layer in hand") even with layers passed; works on text
4. 11.5 animate_in pop starts at 10% scale/0 opacity and lasts the whole short layer: words invisible first frames
5. 11.5 End Card title style white with no colour option; words not visible on cut frame; inserting it made doc 15.5 s
6. 2.07-8.28 text added at playhead takes length of clip under it, new track every time; length 1.003 vs 1.034
7. 12.4-14.5 no level/fade on sound; lowerVolume section only
8. loop tempo/key not readable via mdls/ffprobe; parsed CAF chunk with a script
9. scrolling recording: crops drift, no region tracking
10. possible: clip ends round to ms after trims, 1 ms gap at 4.137 (not in export)
11. read_document with layer filter still returns every track
audio stream ends 14.48 of 15.0

## R2 Photonz calm 30 s (doc d2), self: hook3 foot4 motion4 type4 trans3 music4 sound2 pace4 colour4 end4
1. footage: 09-02 13.25.33 is not a lake photo (lake wallpaper 0.75 s only)
2. BUG ~21 s: add_clip seconds 17.4 on V1 wiped out the lake clip already at 21-25.65 on that track; trimming did not bring it back. Repro: clip A at 10 s, add clip B at 5 s same track (B longer than 5 s): A is gone
3. BUG 21-25.8: after freeze_frame, keys on the clip follow the recording clock; keys inside the frozen stretch collapse to its edge; scale does not move during the freeze. Repro: freeze 4 s, key scale across it
4. no still image on a video: add_clip refuses PNG ("not a recording"); add_photo only generates; worked round with 25% speed, reveal 3.0 s not 4.5
5. could not remove broken clip safely (Delete ripples all tracks): hid it
6. add_shape lands at playhead with 4 s length; add_text takes length of top clip under playhead; one add_text at playhead 25.5 landed at 20.85
7. extending a text clip moved its last opacity key to the new end
8. measurement readout changes 427->441 when scaled
9. no group camera for a pull back; each card settles on its own
10. sound level only via section lowerVolume 3/6/12/20 steps with In/Out; read_document shows none of it
11. sources carry sound; had to mute tracks
12. set_transition needs spare frames both sides; 3.2 s recording: fades through backdrop leave 0.5 s empty at 10.6
audio stream ends 29.0 of 30

## R3 web app 45 s (doc d6), self: hook3 foot3 motion3 type4 trans3 music3 sound2 pace4 colour4 end3
1. New York (Mac serif) not available to add_text ("no font of that name"); used Didot
2. only ~20 s usable footage; no "fill the frame with this part of the recording"; scale pivots mid; wrote a script for position/scale
3. keys 0.02 s apart refused as one key; 1.25 s grid cuts land on half frames at 30 fps (one frame late)
4. add_text/add_shape have no start or length; land at playhead, length of clip under it; own track each: ~9 title tracks + 9 audio tracks
5. 38.75 Editorial Serif title is a cream page with no background choice; hidden
6. no level/fade on sound: dip only by dropping loops; end piano cuts off at 43.75
7. possible bug: exported audio stream ends 43.748 instead of 45 (no silent tail samples)
8. no riser/whoosh sounds among the tools
footage 10-10 19.35.36 was Photonz playing a recording, dropped

## R5 Photonz kinetic 45 s (doc d5), self: hook3 foot3 motion3 type3 trans3 music3 sound2 pace4 colour3 end3
1. every add_text makes a new track (16 title tracks); add_media_at_playhead mostly new audio tracks (12)
2. BUG 40: End Card title ignores set_layer on its children (Background hidden, colours) - success answered, render unchanged. Repro: new_video, add_title End Card, set_layer Background child visible:false, video_frame
3. cropping: 4 crop set_keys + hand frame per shot (~60 calls for 11 shots); scale drift countered by position keys
4. no type-on/typewriter/cursor; animate_in only fade/slide/pop/scale; keyed blur/scale/pos by hand 3-5 calls per card
5. no audio fade: lowerVolume staircase audible step at 42 s
6. no tempo/key for loops via tools; no tempo stretch: one tonal loop, no lift on the reveal
7. recordings carry sound, needed mute_sound
8. default text length inconsistent (5 s first, later 1 s)
9. skipped a pull back showing several windows: needs hand-placing clips on several tracks
10. footage: best is the browser mock of the editor with its own caption showing
audio stream ends 44.0 of 45

## R4 Ghoztty 60 s (doc d4), self: hook3 foot3 motion3 type4 trans3 music3 sound2 pace4 colour4 end4
1. no level/fade on sound, no master gain; adding loops lowered ones already placed (hook -28 -> -31 dB); mix ends quiet
2. cannot loop a sound: trim longer refused, add_clip refuses .caf; 40 loops placed one by one, each on new audio track (47 tracks)
3. BUG 6.9-14.4 add_clip with seconds silently replaced two shots and cut the head off a third. Repro: two adjacent clips on V1, add_clip a long recording at the first clip's start
4. track bookkeeping: add_track_above/below don't return id; read_document with layer dumps every track (~20k tokens); empty track deleted so id stale; move_clip reply sometimes names the wrong track
5. set_keys pivot refused for scale ("only rotation turns about a pivot"): hand compensation on every push
6. 47-54.3 keys after freeze or speed: position/scale/opacity keys did not follow reel clock in contact_sheet; gave up on release-notes hero (not fully sure; freeze on shot 5 looks right in export)
7. set_fade refuses video clips ("needs a picture or title in hand")
8. no shared camera/group: grid never drifts as one; Ease in out pull back measured faster than calculated
9. cannot colour one word inside a line
10. footage: HTML pane recordings show mojibake "â€”"; 11-15 20.35.50 goes to Mission Control at 3.0 s
audio stream ends 58.29 of 60
