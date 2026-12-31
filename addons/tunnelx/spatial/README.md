# Spatial view

In standalone TunnelX, choose **View → Spatial view** to inspect open, nonempty
drawings together. The second 3D command opens the local Expo examples from
`~/data/cuccexpo/drawings` using the editor's usual open-sketch list.
It reuses drawings that are already open, including unsaved edits. This
preset and its refresh include only 1623, Upper B and Fish Face. The general
Spatial view command uses the Master or the first nonempty drawing as its
anchor. Select a different Master to inspect a separate local drawing.
Switching the active plan leaves the 3D anchor alone.

An anchor always works on its own. Automatic overlays require complete, finite
offsets and horizontal origins at most 20 km apart. An XY origin within 20 km
of (0, 0) is treated as local-only. This heuristic can exclude valid small
grids and cannot identify a CRS. Excluded drawings stay open for editing and
downsketch import. The 2D underlays use the active plan as their anchor.

The **Show** column in **Sketches** controls visibility for everyone in both views.
Compatible checked neighbours appear as thin grey lines behind the active 2D drawing,
aligned by the sketches’ survey offsets. Only the active sketch accepts picks
and edits. It stays visible in plan even when unchecked. The checkbox still
controls its visibility in 3D. Each player keeps their own editing target and camera.

Drag to orbit, middle or right drag to pan, and use the wheel to zoom at the
pointer. Double-click a passage surface, wall or survey leg to centre the
orbit at that depth. The frontmost hit wins, so hide a foreground layer
to pick behind it. Double-click a drawing in the list to fit it. **Fit all** includes the visible
master. **Plan** looks straight down. Open views follow committed edits, undo,
redo and multiplayer replay automatically. **Refresh** rebuilds the view
and includes newly opened sketches.
Node heights update with edits. **Update → Verify Node Z** checks the result.

**Pitch curtains** starts on in the standalone observer. Toggle it at the same
camera position to compare the usual slopes with a second elevation solve.
Dark horizontal stripes mark even metres of survey elevation and fade as
you zoom out. The plan's **Pitch whiskers** also starts on. Both switches
are local and independent of Share display. A pitch between two filled areas separates
the survey routes on its two sides. Whiskers point from the lip towards the
presumed lower passage, whose colour is used for the curtain. Directly
attached P and C number labels follow the lip. No label supplies a height.
An isolated sector keeps its ordinary Z. Survey evidence may put the
whiskers on the higher side. Inspect the direction and connections before
changing the drawing. Edits recalculate pitch levels for the changed drawing
and update affected mesh groups. Turn curtains off to skip the extra solve. It leaves the plan, station coordinates,
saved XML and shared display settings alone.

In the plan, enable **Z → Pitch inspection** and hover over a pitch boundary.
Right-click to select one to keep inspecting when the pointer moves away.
Blue traces the lip to its contributing survey stations, orange traces the
whisker side. The panel lists heights and drops in path start-to-end order
and counts stations used on both sides. Shared routes can help explain a
small drop where the lower passage has no independent survey connection.

Green marks a drop, red a reversed drop and orange a change of sign along
the boundary. Grey means unpaired areas, missing evidence or a drop within
0.1 m of zero. Purple flags a drop whose endpoint average differs from a
single directly attached numeric P or C label by more than the greater of
1 m and 20% of the label. These are inspection hints. The plan runs the
pitch calculation on activation and after geometry changes, reuses its routes
on hover and releases them when you leave the tab.

The plan cursor draws a vertical line across the survey height range in
the second window, including when working alone. A disc marks its sampled
height or the fallback plane and remains visible from above. During a draft
the current segment and disc are level at the anchor height in orthographic
views. In perspective they follow a plane 60 cm below the viewer's eyes.
The committed stroke uses the drawing's normal node heights. These previews
are local to the viewing camera and do not change the drawing or the pose.

**By Subset** and **Sketches → 3D area colour** control the same shared
choice. **Subset** is the default and uses each drawing’s style and mapping.
**Altitude** colours areas, sketch labels and station names on the same
elevation ramp. Labels use their anchor elevation, including the sketch offset. The setting applies to drawings opened later as well. **Depth** independently colours
the centreline by elevation using the height ramp. The key includes the drawing's vertical offset, in metres.
The range covers all layers, follows changes to height extremes and stays fixed
while navigating or hiding layers. Turn Depth off for per-drawing leg colours.

**Labels** shows sketch text facing the camera at each Connective's start.
In subset mode the pooled billboards use the label colour from fontcolours. Unmapped
survey subsets get a consistent hue from their name. Zoom in to reveal smaller
labels. Ordinary text enters at 6.5 projected pixels and remains down to 5.5.
Area-sized and larger text has no minimum projected size.
Overlaps and the edge of the viewport can still hide a name. Visible labels
have dotted leaders along their Connectives. The orthographic observer
uses the current zoom for spacing. In perspective, leaders appear within
15 m and remain until 17 m. Ordinary nearby station links stay solid.

Turn off **Areas** to inspect the centreline without drawing paths, symbols
or sketch labels. **Nearby scans** outlines sheets within 30 m of the orbit
centre or picked station, brighter within 15 m. Coverage follows centreline
legs from a linked station with a 5 m margin around the paper. Hover an edge
or choose a sheet from the list. **Show scan** loads it for the active sketch.
Loaded sheets remain listed when you move away. **Hide scan** and **Hide all
scans** also uncheck them in the plan. These choices are local to the player.

The **img** tab can show multiple sheets. **In view** filters their list by
plan overlap, keeping checked sheets accessible. **Trim** clips to the frame
outline in both views. **In**, **Out** and **Reset outline** edit that path
and can be undone. **Shift Ground** transforms the outline with the scan.
Paper sits 2 m below the frame in 3D. Its blue edge fades over at least 1 m.

**Symbols** shows the editor's provisional
symbol outlines at the Connective height using the selected symbol library.
Refresh after replacing the external style library. The spatial window does not
run the full symbol layout.

**Stations** shows named survey endpoints. Hover or click a dot or name to
read its full station name, elevation and source sketch. Click to keep a
station highlighted as you move the camera. When names overlap, the other
stations can still be picked at the ends of their legs.

**Measure** snaps two clicks to named endpoints of displayed centreline legs.
The readout gives straight-line and horizontal distances, signed height change
and grid bearing from A to B. A third click starts another measurement.
Picking uses projected distance, so a station behind a surface can still be
selected. Rotate the view to separate overlapping stations. Toggling layers or
refreshing clears the measurement.

The standalone window owns the camera and controls. SpatialView.tscn
updates annotations with their owning paths. Its
Labels child shares up to 64 visible Label3Ds across all sketches and
uses the viewport camera. In perspective views, including VR, visible
centreline stations enter within 15 metres and leave beyond 17 metres.
Station and sketch labels compete by distance with a 10% preference for
names already on screen. Both keep a minimum em size of 6 cm at close
range and can extend off screen. The station font uses mipmaps like the
sketch fonts. Names use the same colour mode as
sketch labels, independently of the centreline depth ramp. In subset mode the last
displayed leg at a junction supplies the station colour. The desktop
orthographic window keeps its pickable **Stations** overlay.

For small head movements the pool checks placement every 120 ms. Larger
moves, projection changes and layer switches bypass the wait. Existing
labels can overlap for 250 ms before the next placement check removes a
losing label. Surface occlusion is independent of pool membership.

In perspective, **Labels** also shows the actual Connectives of nearby
visible text and plain Connectives incident on nearby survey stations.
Hiding centrelines removes the station links. The mesh follows the same
15/17 m range, including bends and interpolated heights. Frame, symbol,
area-signal and elevation guides are excluded. Run
`godot --headless --script tests/nearby_labels.gd -- /path/to/fishfacerazor3.xml`
for the two Claw Crane tracks. Without `--headless` this also captures a
depth comparison in `user://`.

A standalone OpenSketch can supply the drawing without an editor. If the symbol directory
is missing the viewer uses built-in text sizes and omits symbol previews.
Station picking and the measurement overlay belong to the desktop window.

The spatial view assumes a common coordinate system, subtracting the
anchor's offset before converting to Godot
east, up and south. It makes no adjustments to surveyed heights. Paths and surfaces
with missing heights lie flat on one shared plane, 1 m below the lowest known
height across the displayed sketches. With no known heights the plane is 1 m
below the view origin. These display heights stay out of station measurements,
the depth scale and the drawing itself.

Select a master to suppress matching centreline segments. The newest open
detail has priority, then the earlier details, then the master. Hiding a
drawing returns the covered legs to the next visible source. With no master
selected the view shows each drawing independently. Matching treats repeated
straight shots between identical named nodes as one correspondence. A terminal
shot can also match by one unique full station name and a compatible vector
within 5 cm. These rules affect display only.

The optional integration test `godot --headless --script tests/spatial.gd`
uses the three local Expo examples. Run in an empty Godot user profile.

## Embedding and live updates

Call `SpatialView._rebuild(sources, master)` on initial placement and when
changing the drawing list, master or style library. Keep the OpenSketch nodes
in the tree and the view processing. Removing a source discards its queued
work and restores covered legs. Independent views may share the same sketch.
A view keeps its original coordinate frame during edits. Both build paths
filter sources before computing the height range or matching centrelines.
Use the published layers for picking and placement. A moved neighbour outside
the frame drops out. Refresh to admit newly compatible drawings.

For latency-sensitive hosts, use the opt-in progressive build. Pass the same
OpenSketch nodes and master as for `_rebuild`. Only read the new layers, light
their materials or use the new bounds after the call returns true.

```gdscript
if not await $SpatialView.rebuild_progressive(sources, master):
    return
```

The current layers stay live while a hidden replacement is prepared. A first
load remains empty until publication. Geometry edits restart preparation.
Removing a requested source or starting another build (including synchronous
Refresh) cancels the outstanding call, which then returns false. A successful
swap advances `_builds` once. Old meshes are released over subsequent frames.
Allow memory for both copies during the swap.

A shared 2 ms target covers staged work across layers. Individual mesh uploads,
a long boundary walk, matching against a master survey and final publication
can exceed it. Worker tasks finish in the background. The deadline is checked
between operations and does not limit GPU or host-side work.

The sketch emits `geometry_committed(path_ids, removed_face_ids, changed_face_ids,
origin_changed)` after local repair or a complete Lamport delivery. Path IDs
are session IDs. Face IDs are local Godot instance IDs and may already be
obsolete when the next frame starts. Each presentation coalesces those sets.
No additional network messages or external refresh calls are needed.

Paths and symbol previews share groups of up to 128 strokes. Areas share
groups of up to 16 faces. Groups target at most 8192 vertices, keeping an
oversized individual stroke or face intact. The original MeshInstance3D
holds group zero. Include its MeshInstance3D children when inspecting geometry.
Set the material override on the parent as before. The other groups follow it
on the next processing pass.

Lines update first. Stale triangles leave the picking mesh immediately on
that pass. Surface work has a soft 2 ms budget per view checked between faces.
One large triangulation, group uploads or bulk removals can exceed it.
Centreline changes can require rematching all layers. Origin changes and
changes at height extremes can require a new height range and fallback plane.
These costs are separate from the editor's own plan redraw and repair.

Run the following in a fresh Godot user profile with the local Expo data.

```sh
fish="$HOME/data/cuccexpo/drawings/290/fishfacerazor3.xml"
godot --headless --script tests/spatial_build.gd -- "$fish"
godot --headless --script tests/progressive.gd -- "$fish"
godot --headless --script tests/lamport.gd -- "$fish"
godot --headless --script tests/lamport_join.gd -- "$fish"
```

The progressive test separates editor command time from two synchronous
SpatialView processing passes. A separate live frame includes scheduling.
These headless times exclude GPU rendering and headset presentation.

## Share display

In ThreeEditors, press **3D** on each connected pane to open independent
observers. Press **Share display** in one observer to copy Centrelines, Areas,
Depth, Labels, Symbols, Stations and Nearby scans once. This works while
viewing without editing a sketch. Each observer keeps its camera and finds
nearby scans around its own focus. Sharing does not load images or change
plan settings. **By Subset**, **Master** and sketch visibility already apply
to everyone.

SketchLink sends `display_3d` with Boolean `flags` named `centrelines`,
`areas`, `depth`, `labels`, `symbols`, `stations` and `nearby_scans`.
The message has no drawing key. Hidden observers and observers in Measure
mode skip it. There is no replay on reopening or joining. Older peers ignore
it. This command currently controls the desktop observer only.

## Drawing presence

Run `godot --resolution 1920x900 res://tests/ThreeEditors.tscn -- /path/to/fishfacerazor3.xml`.
Connect P2 and P3 and join the offered sketch. **Claw** centres a plan on
`1623.290.claw_crane.3`. Press **3D** on P3 to open the spatial observer
at that station. Move the window beside the plans. Start a wall in P1 with
Ctrl-click on a node, move the mouse and Shift-click to finish. Delete
cancels a draft. The provisional segment follows the mouse immediately.
The wall reaches P3 after the selected P1 → P3 delay. Use **Refresh** to
include drawings opened since the observer was opened.

- Poll `editor.cursor_sample()` at the host's pose cadence. An empty
  dictionary means absent. Otherwise `drawing` is the existing session key,
  `position` is a drawing-local Vector3 in metres and `height_known` says
  whether Y can be used. During drawing only, `anchor` gives the last fixed
  point and `stroke` identifies this draft for this participant. No sample
  is produced for an unshared drawing.
- Send only poses for drawings shared with the recipient. Interpolate only
  within the same player, drawing, height validity and stroke. Replace the
  anchor when a bend is added. Do not interpolate across a gap.
- Pass the resulting sample to `set_remote_cursor(player, sample)` on the
  Editor and/or SpatialView. Call `clear_remote_cursor(player)` on loss,
  expiry or departure. An empty sample also clears the player. The host
  owns expiry. No cursor data travels through Collaboration or undo.
- Set `spatial_view.highlight_changes = true` after catch-up. A view flashes
  committed visible strokes for all authors, including deletions. It holds
  gold for 0.3 s and fades over 0.7 s. Survey legs, area surfaces, symbols
  and hidden paths are excluded. Refresh clears the transient marks.
- Run `godot --disable-vsync --resolution 1920x900 --script tests/presence.gd -- /path/to/fishfacerazor3.xml`
  for the automated demonstration, timings and screenshots in `user://`.

### Subset colours in 3D

Use each sketch's style and mapping even while another sketch is active. Map each path's
tags, ignore unknown attributes and use the last recognised attribute, or
default. For each face intersect the mapped attributes of all boundary
paths first, preserving the first boundary path's order. Resolve each side
of a shared edge independently and draw the edge once using its own stroke
style. Resolve inherited font, stroke and fill colours separately. Keep
altitude colouring as a separate choice.

The Claw Crane mapping check in `tests/nearby_labels.gd` uses base250 and
the sibling `../tunnelx/symbols` library from Java TunnelX revision
`7f1402cb8e515192c1b47a9e96421b1b84d5aa22`. Use that same library revision
for headset comparisons. Mapping coconutshy from red to blue without
reopening changes the plan fill from #e5334488 to #5555ff88 and the
claw_crane.3 station ink from #b50023 to #0033ff. This check covers plan
fills and spatial names. Spatial faces carry the mapped colour in their mesh vertices.
The standalone shader uses its RGB with slope lighting in **By Subset**.
Hosts replacing the shader must opt in to that vertex colour themselves.
Run `godot --headless --script tests/sketch_colours.gd` with the Expo drawings
and sibling symbols library to check the two sketches in ThreeEditors.
