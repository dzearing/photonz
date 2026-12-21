# Where a person finds what an agent can do to a model

Before and after, 2026-12-20. Read from `ModelerReach.swift`, which
`ModelerReachTests` holds to the tool's own schema and to the window's source.

| | Before | After |
| --- | --- | --- |
| Steps, values and arrange words an agent has | 79 | 79 |
| With no place in the window | 5 | 0 |
| With only a hidden key or three clicks | 5 | 0 |

The commands that did have a menu row sat in one long Edit > Tools list that
said nothing about why a row was grey.

`panel` had a place for putting back and taking out, none for keeping only
one; it is counted under `value: only`. `with` is "none": a trim or a cut taken
off.

| What an agent says | Before | After |
| --- | --- | --- |
| draw rectangle | tool bar: Rectangle | tool bar, Model: Rectangle |
| draw circle | tool bar: Circle | tool bar, Model: Circle |
| draw polygon | tool bar: Line | tool bar, Model: Line |
| line | tool bar: Line | tool bar, Model: Line |
| split | tool bar: Line | tool bar, Model: Line |
| erase | tool bar: Eraser | tool bar, Model: Eraser |
| delete | right-click: Delete; tool bar: Eraser | right-click: Delete; tool bar, Model: Eraser |
| divide | Edit > Tools (one long list): Divide; right-click: Divide | Model: Divide; right-click: Divide |
| pushPull | tool bar: Push Pull; right-click: Push Pull | tool bar, Model: Push Pull; right-click: Push Pull |
| offset | tool bar: Offset; right-click: Offset | tool bar, Model: Offset; right-click: Offset |
| move | tool bar: Move | tool bar, Model: Move |
| rotate | tool bar: Rotate | tool bar, Model: Rotate |
| scale | tool bar: Scale | tool bar, Model: Scale |
| followPath | tool bar: Follow Path; right-click: Follow Path | tool bar, Model: Follow Path; right-click: Follow Path |
| blend | right-click: Blend | Model: Even; right-click: Blend |
| drawPath | tool bar: Path; tool bar: Pen; tool bar: Helix | tool bar, Model: Path; tool bar, Model: Pen; tool bar, Model: Helix |
| erasePath | tool bar: Eraser | tool bar, Model: Eraser |
| movePoint | tool bar: Select | tool bar, Model: Select |
| reverse | Edit > Tools (one long list): Reverse Faces; right-click: Reverse Faces | Model: Reverse Faces; right-click: Reverse Faces |
| soften round | tool bar: Bevel; right-click: Round | tool bar, Model: Bevel; right-click: Round |
| soften bevel | tool bar: Bevel; right-click: Bevel | tool bar, Model: Bevel; right-click: Bevel |
| soften sharp | Edit > Tools (one long list): Make Sharp; right-click: Make Sharp | Model: Make Sharp; right-click: Make Sharp |
| smooth | Edit > Tools (one long list): Make Smooth; right-click: Make Smooth | Model: Make Smooth; right-click: Make Smooth |
| surface | Edit > Tools (one long list): Surface; right-click: Surface | Model: Surface; right-click: Surface |
| eraseSurface | right-click: Delete | right-click: Delete |
| trim | Edit > Tools (one long list): Trim; right-click: Trim | Model: Trim; right-click: Trim |
| join | Edit > Tools (one long list): Join; right-click: Join | Model: Join; right-click: Join |
| unjoin | Edit > Tools (one long list): Separate; right-click: Separate | Model: Separate; right-click: Separate |
| cutPanel | Edit > Tools (one long list): Cut Panel; right-click: Cut Panel | Model: Cut Panel; right-click: Cut Panel |
| panel | Edit > Tools (one long list): Put Panels Back; right-click: Delete; keep only: **nowhere** | Model: Put Panels Back; Model: Keep Only This Panel; right-click: Delete |
| thicken | Properties: Thickness | Model: Thicken; right-click: Thicken; Properties: Thickness |
| shell | Edit > Tools (one long list): Shell; right-click: Shell | Model: Shell; right-click: Shell |
| cage move | tool bar: Move; tool bar: Select | tool bar, Model: Move; tool bar, Model: Select |
| cage rotate | tool bar: Rotate | tool bar, Model: Rotate |
| cage scale | tool bar: Scale | tool bar, Model: Scale |
| cage extrude | Edit > Tools (one long list): Extrude; right-click: Extrude | Model: Extrude; right-click: Extrude |
| cage inset | Edit > Tools (one long list): Inset; right-click: Inset | Model: Inset; right-click: Inset |
| cage loopCut | Edit > Tools (one long list): Loop Cut; right-click: Loop Cut | Model: Loop Cut; right-click: Loop Cut |
| cage slide | Edit > Tools (one long list): Slide; right-click: Slide | Model: Slide; right-click: Slide |
| cage bridge | Edit > Tools (one long list): Bridge; right-click: Bridge | Model: Bridge; right-click: Bridge |
| cage merge | Edit > Tools (one long list): Merge; right-click: Merge | Model: Merge; right-click: Merge |
| cage dissolve | Edit > Tools (one long list): Dissolve; right-click: Dissolve | Model: Dissolve; right-click: Dissolve |
| cage crease | Edit > Tools (one long list): Crease; right-click: Crease | Model: Crease; right-click: Crease |
| cage levels | Edit > Tools (one long list): View 2; Edit > Tools (one long list): Render 2; Properties: Smoothness | Model: View 2; Model: Render 2; Properties: Smoothness |
| cage delete | right-click: Delete | right-click: Delete |
| value: newFace | **nowhere** (Option with Push Pull, only) | Model: Leave the Outline |
| value: round | Edit > Tools (one long list): Round Corners | Model: Round Corners |
| value: whole | **nowhere** (three clicks, only) | Model: Pick Whole Solid |
| value: copies | **nowhere** (Option while moving, only) | Model: Leave a Copy |
| value: between | **nowhere** (Option while moving, only) | Model: Leave a Copy |
| value: ease | right-click: Blend | Model: Ease In; right-click: Blend |
| value: turn | surfaces: nowhere; a blended sweep: right-click | Model: Turn Seam Left; Model: Turn Seam Right |
| value: meet | Edit > Tools (one long list): Curvature; right-click: Meet; Properties: Meets | Model: Curvature; right-click: Meet; Properties: Meets |
| value: ends | **nowhere** | Model: Solid from Sections |
| value: keepHeight | **nowhere** | Model: Keep Section Height |
| value: with | **nowhere** | Model: Remove Trim; Model: Remove Cut |
| value: gap | Edit > Tools (one long list): Cut Panel; Properties: Gap | Model: Cut Panel; Properties: Gap |
| value: roll | Properties: Roll | Properties: Roll |
| value: depth | Properties: Depth | Properties: Depth |
| value: thickness | Properties: Thickness | Model: Thicken; Properties: Thickness |
| value: radii | Properties: Radius | Properties: Radius |
| value: open | right-click: Delete; Edit > Tools (one long list): Put Panels Back | right-click: Delete; Model: Put Panels Back |
| value: only | **nowhere** | Model: Keep Only This Panel |
| arrange hide | Layers: Visible | Layers: Visible |
| arrange show | Layers: Visible | Layers: Visible |
| arrange solo | Layer menu: Show Only This; Layers: Show Only This | Model: Show Only This; Layers: Show Only This |
| arrange showAll | Layer menu: Show Only This | Model: Show Only This |
| arrange lock | Layers: Lock Part | Layers: Lock Part |
| arrange unlock | Layers: Unlock Part | Layers: Unlock Part |
| arrange group | Layer menu: Group; Layers: Group | Model: Group; Layers: Group |
| arrange ungroup | Layer menu: Ungroup; Layers: Ungroup | Model: Ungroup; Layers: Ungroup |
| arrange regroup | Layers: drag onto a group | Layers: drag onto a group |
| arrange rename | Layers: Rename | Layers: Rename |
| arrange move | tool bar: Move | tool bar, Model: Move |
| arrange rotate | tool bar: Rotate | tool bar, Model: Rotate |
| arrange scale | tool bar: Scale | tool bar, Model: Scale |
| arrange copy | **nowhere** (Option while moving, only) | Model: Leave a Copy |
| arrange component | Layer menu: Make Component; Layers: Make Component | Model: Make Component; Layers: Make Component |
| arrange unique | Layer menu: Make Unique; Layers: Make Unique | Model: Make Unique; Layers: Make Unique |
