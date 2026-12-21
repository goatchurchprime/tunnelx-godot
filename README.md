# TunnelX for Godot

Open project.godot with Godot 4.7 and press F6 on editor/Main.tscn or F5 from anywhere.
Choose a TunnelX sketch XML, drop one onto the window, or supply an absolute filename.

```sh
godot --headless --import  # Once on a fresh checkout to import the editor icons
godot --path . -- "$HOME/data/cuccexpo/drawings/290/fishfacerazor3.xml"
```

The desktop editor remembers the last opened file in user://last_sketch.
No external addons or survey files are bundled.

Use **File → Save As…** (Ctrl+Shift+S) to write a TunnelX XML copy. Finish or
cancel the current path first. The editor requires at least one completed path
and protects the file you opened. An asterisk marks unsaved edits. Save before
closing the application. Saving keeps the undo history.

Keep the copy beside the original if it refers to other sketches or images
by relative path. Open the copy in Java TunnelX as an ordinary sketch.
An unedited drawing retains its original bytes. Edited paths retain the
TunnelX metadata preceding their points, including labels, symbols and subsets.
Split copies that metadata onto both halves. A two-path Fuse keeps the first
path’s metadata and combines the subsets. Check labelled or symbol-bearing
paths after these operations. Only surveyed Z values are written.

Use File → New sketch to start on a blank plan. Choose a line style, for example
W for Wall or N for Connective, then click in the plan. The magenta preview
follows the cursor. Ctrl-click the first node after at least two segments to
close a loop. Only Ctrl-click joins nodes. A plain click at the same position
can create a separate node.

| Control | Action |
| --- | --- |
| O | Open sketch |
| Left click | Start a path or add a point |
| Shift + left click or double click | Finish at a new node |
| Ctrl + Shift + left click | Split the selected path, or finish and continue if already drawing |
| Escape or Back during drawing | Remove one point, then cancel at the start |
| Ctrl + Z / Ctrl + Shift + Z | Undo or redo a completed edit |
| Wheel | Zoom about the pointer |
| Middle drag | Pan |
| Right click | Select a path or its label in magenta. Repeat to cycle through nearby visible paths |
| Ctrl + right click | Add or remove a path without clearing the others |
| Ctrl + left click | Start or finish at a node. Drag off and release to cancel, then press again to cycle |
| Delete button, Delete or Ctrl + Delete | Delete selected paths, keeping protected survey legs |
| Escape or right-click empty space | Clear selection |
| P | North-up plan |
| F | Fit the complete drawing, including distant Connective and Invisible paths |
| Display menu or view tab | Toggle Centreline, Connective and Show Nodes independently |
| Stroke >> / Stroke << | Double or halve the base stroke width |
| Update Areas | Trace boundaries and colour areas using the current node heights |
| Update Symbol Lay | Place symbols in the current view after Update Areas |
| Update → Update Symbol Lay All | Place symbols across the whole drawing |
| Action → Allow Delete Centrelines | Enable Centreline deletion for this session. Off by default |
| Action → Pitch Undercut | Add dropdowns and an Invisible copy of the selected Pitch Boundary |
| Area signal | Choose a signal for one selected Connective |
| Write Text | Edit the label on one selected Connective |
| Shift + right click | Select an area and cycle through overlapping areas |
| Display → Stripe Areas | Hatch areas in blue and cyan until motion |
| Colour → Default / Height / Proximity / CNode Weights / By Subset | Change area colours without retracing |
| Display → Areas | Hide or show computed fills and the height scale |
| Update Node Z | Recalculate node heights from the centreline |

Nodes are path endpoints. A square marks the first node, then a diamond,
pentagon and further shapes distinguish nearby nodes. While holding Ctrl-left,
drag back onto the same node to restore the highlight before releasing.
A single path has light and dark magenta endpoints. Multiple paths mark
nodes with an odd number of selected ends. Node overlap uses the current stroke width in drawing coordinates. Changing width recalculates the shapes without merging any nodes.

The initial base stroke is 0.625 drawing units (6.25 cm). Widths, node outlines
and dash lengths scale with zoom. Very thin lines keep a one-pixel minimum
for visibility. The pick window extends five screen pixels in each direction.

## Area signals and Pitch Undercut

Select a Connective and click **Area signal**. Existing signals open automatically
unless the path has symbols or a label. The choices follow TunnelX's default
fontcolours.xml in order — plan, rock, hole, verysteep, dropdown, zsetrelative,
frame and elev. Use **hole** for a pitch hole. **Cancel Area-signal** returns
the path to plan. Leave the text box to commit a zsetrelative number in drawing
units. Run **Update Node Z** or **Update Areas** when ready.

For a frame, edit the sketchframe XML and press **Copy** to apply the edit
and remember it. **Paste** applies that XML to another frame. Leaving the
selection without pressing Copy discards uncommitted frame text.

**Action → Pitch Undercut** connects both ends of the selected Pitch Boundary
to coincident lower nodes with dropdown Connectives. It reuses existing
outgoing dropdowns. An Invisible path follows the pitch between the lower
nodes. The new paths inherit the pitch subsets. Back undoes the whole edit.

## Scanned backgrounds

Open **img** and pick a scan from the dropdown. It lists plan images whose
frames intersect the current view and keeps the active image available when
you pan away. Alternatively, right-click an image frame and press **Select
Image** in **img**. **Show Background** is also on the Display menu.

With nothing selected, **Add Image** fits a scan into the current view and
adds a closed frame Connective. Select its outline to use **Max** (fit and
centre) or **Centr** (keep the scale). Scans remain external image files.

Use **Shift Ground** in **img** or the Action menu with a selected guide path.

- Draw two points from a feature on the scan to its correct position.
- For rotation and scaling, draw three points. Start at a fixed landmark,
  click a second feature on the scan and finish at its desired position.

Shift Ground consumes the guide and updates the frame XML and closed outline.
Back undoes the move and restores the guide. Use Save As to write a copy.
No node height or area recalculation is required.

The reader searches the drawing directory and its ancestors, including
surveyscans wallet paths. It can locate older wallet filenames and some
PNG or drawup files converted to same-size JPEG plans. It keeps the original
reference in the XML. Unresolved images are marked unavailable. To relink
one, edit sfsketch in the frame XML and press Copy.

## Split, Reflect, Fuse and Component

Select one non-centreline path and click **Reflect** to reverse it. The light
magenta start and dark magenta finish swap places. The path stays selected,
so you can press Fuse immediately. Reflect and Fuse undo separately.
Station-labelled survey legs are protected even if restyled.

Right-click a non-centreline path, then Ctrl+Shift+left-click inside it.
A bend within five pixels has priority. Drag off before releasing to cancel.
Release on the marker to create a shared junction and start a new path there.
Press Escape once to keep the split without drawing a branch.

Fuse uses the current selection.

- **Move or merge a node.** Ctrl-click an attached node and Shift-click a free point
  or Ctrl-click another node. With that straight guide selected, press Fuse.
  The start moves onto the finish. The other incident paths rotate and scale
  about their far endpoints. Motion → Shear Warp selects Java's shear mode.
  Two survey stations cannot be fused together.
- **Join paths.** Right-click one path and Ctrl-right-click another. Fuse joins
  matching non-centreline paths at a node with exactly two ends. The former
  junction remains a bend, and the joined path keeps both sets of subsets.
- **Move a component.** Draw a straight non-centreline guide from an attached
  node to a free end. Press Component once and check the highlighted group
  and path count before pressing Fuse. The entire group moves by the guide
  vector, including hidden paths and connected survey legs. The guide is consumed.
  Sharing a position alone does not connect nodes.

Component follows shared endpoint IDs across all line styles. Repeated presses
cycle through the whole group, any disconnected remainder, each branch separated
by the selected endpoints, and the original selection. Translation applies only
to the whole group with a single original guide.

For an elevation centreline, Fuse uses the elevation subsets to move the drawing
while keeping its reference Connectives in plan. A Ceiling Bound guide forces
ordinary node movement. Incomplete elevation structures are rejected.

Each Fuse is one undoable edit. Undo also restores the guide, and another undo
removes it if drawing it was the preceding edit. No operation runs Update Node Z.

## Subsets and colours

Open **subs**. The upper branches come from the selected subset style.
Expand `_Unattributed_` for the drawing’s own names. Ctrl-click to select
multiple branches. **Display → Transitive Subset** includes descendants
by default. **Inverse Subset** reverses the match. Clear subset selection
restores the full drawing. Other paths stay pale blue in the editor so
you can still pick them. Detail Render omits them. Only nodes with matching
paths and areas with a fully matching boundary are shown.

Right-click a path, Ctrl-right-click further paths or Shift-right-click an
area. The bottom list shows common memberships and marks partial ones with
**Part**. Choose an entry to jump to it in the tree. **Add to Subset** and
**Remove from Subset** use the first directly selected name in tree order.
An area edit includes its connected Connectives. **Subset → Add new paths
subset** assigns all directly selected names to new paths. Back undoes
membership edits. Changes are written to the paths on Save As.

On fishfacerazor3, choose **img → Subset colours 67** to load the drawing’s
frame mapping. Return to **subs**, expand **visiblesets** and a colour to
see its mapped names in parentheses. Choose **Update Areas** and leave **Colour → Default** selected for
coloured areas with the usual Detail Render ink. Choosing a mapping changes only the view. Editing a frame and
pressing Copy also applies its mapping.

The **subset style** selector uses selectable groups in the TunnelX
fontcolours files. It refreshes the hierarchy, symbol buttons, Write Text
styles, label sizes and Detail Render line weights. The editor retains its
own stroke controls. Style changes discard the old symbol layout. Run
Update Symbol Lay when ready. The style selector in Add symbols is linked
to the same choice.

The Colour menu provides five modes.

- **Default** keeps the editor line colours and uses the shared subset fill,
  normally pale grey until a mapping is applied.
- **Height** samples the mean endpoint heights of visible paths when you
  choose the command. The footer shows the range in metres. Pan and zoom
  keep that range fixed. Choose Height again to sample the new view.
- **Proximity** uses shortest paths from the selected node or path start,
  with zero cost for dropdowns and ten times the length for Centrelines.
- **CNode Weights** uses the squared ratio of the nearest survey station
  distance to each node distance, capped at one. Select either distance mode
  again after editing to recalculate from the new selection.
- **By Subset** returns to the mapped area fills, as in Default. Paths keep
  their editor line colours or the style’s Detail Render ink in every mode.

Detail Render uses the last attribute shared by the reduced boundary for
the area mask and fill. Higher passages lighten lower ones through the
style’s translucent mask. Styles such as baseBW4000 also draw a wide white
stroke beneath walls and estimated walls. Shared junctions wait for their
adjoining fills before the final ink is drawn.

## Labels and Write Text

Right-click the text or its Connective to open **Write Text** automatically. To add
a label, draw a Connective with its first node at the label and its last node
at the feature and press **Write Text**. The editor replaces the subtype
buttons in the side pane. Spaces, newlines and `%` update the drawing as
you type. Leaving the field, changing selection or saving commits the
last word. Style, arrow, box and anchor changes take effect immediately.
**Clear text** removes the label and keeps the Connective.

The nine positions place the first node on the corresponding point of the
whole text rectangle. X goes from −1 at the left to +1 at the right. Y goes
from +1 at the top to −1 at the bottom. Numeric values allow other positions.
The arrow points straight to the finish, even if the path has bends. Box
encloses the whole block. A line beginning with `%right%`, `%centre%`,
`%center%` or `%left%` sets alignment for that and subsequent lines.

The plan reads font settings from the selected style with system font
fallbacks. Widths can differ from Java. Unknown styles retain their names
and fall back to default. Typesetting commands for tables and scale bars
are not implemented.
Survey text is kept in the XML and excluded from label editing.

## Symbols

Right-click a symbol or its Connective to inspect its assignments. On a plain
Connective press **Add symbols**. Click a button in the three-column grid
to append a symbol or replace the list, as specified by the style. The field
beneath the grid shows the assignments in order, joined by `+`. **Clear**
removes them all and leaves the grid open. Each change updates the preview
immediately and supports undo and redo. When both text and symbols are
present, symbols take precedence on selection.

The editor looks for the Java library at `../tunnelx/symbols` relative to this
project. **Symbols…** selects another folder containing `fontcolours*.xml` and
the referenced symbol sketches. This is read-only. Missing names stay in
the drawing. Hover over a button to see its action, source group, subset,
sketch files and scale.

**Editor 1:1** uses the standard base250 symbol definitions in sketch units.
Zoom never switches typesetting rules. Other groups use their own definitions.
The choice belongs to this view and is never saved in the sketch. Group
imports, upper subsets and nested symbol attributes are resolved for symbols.
The loader resolves direct variable references. Nested poster composition and arbitrary expressions are outside this preview.

## Update Symbol Lay

Run **Update Areas**, then **Update Symbol Lay** for the view or **Update →
Update Symbol Lay All** for the complete sketch. After changing the path
network, update areas again. Neither command runs Update Node Z. Layout is
synchronous and the footer reports the number of placements and elapsed time.
It is derived from the drawing and never written into the XML.

Before layout, each component shows up to two pale examples. Layout produces
dark blue symbols. Right-click a copy to select its owning path. Changing
symbol assignments returns that path to preview. Updating areas resets the
layout, and changing stroke width clips the existing placements again.

Connectives carry symbols into the areas at their ends. They propagate through
nodes containing only Connectives and Centrelines, excluding dropdown links.
Groups sharing an area compete for space. The visible command includes the
whole group so a view edge never becomes a clipping boundary.

The symbol sketch’s first Centreline defines its axis. Its outer contour,
including Invisible guides, defines the collision footprint. Single symbols
and necklaces go first. Random fills then take turns trying positions from
scanlines in lattice coordinates. Fixed lattices such as hexmud and puddle
share a phase across adjacent areas. The placement limits are 1,800 candidate
positions per component and 20 consecutive misses for random scatter.
Random sequences, pullback sampling and edge coverage differ from Java.
The shipped fixed and random symbols, lattice fills and necklaces have
placement code. The tracedmap25000 puddle override (`symbolareafillcolour`)
does not yet replace a pattern with a solid area colour.

| Area interaction | Placement |
| --- | --- |
| `no-overlap` | Keep the entire footprint inside the connected areas and avoid other symbols |
| `allowed-outside` | Allow crossings and overlaps. Later symbols can still avoid this footprint |
| `allowed-outside-no-overlap` | Permit crossings while avoiding other symbols |
| `trim` | Require some intersection, avoid other symbols and clip the visible ink |

For trimming, Godot expands each stroke to a polygon at its current width,
then intersects it with the area using Geometry2D. The plan caches the cut
polygons for drawing and selection. Even-odd tessellation handles split
pieces and holes. The source symbol sketches stay unchanged.

## Update Areas

Press **Update Areas** to trace the drawing, including hidden paths. Adding
paths leaves the previous fills in place. Removing or replacing a bounding
path drops the affected areas. Run Update Areas again to pick up new
boundaries, signals or recalculated heights. Areas are never written to XML.

Shift-right-click highlights the boundary walk and attached Connectives in magenta. The fill stays unchanged.
The info tab shows the height, boundary count and shared subsets. Path editing
commands remain inactive. Repeat to cycle from lower to higher passages.

Height cycles twice through the Java depth palette.
Display → Stripe Areas gives each area a different hatch angle. Stripes stay
until the pointer moves over the drawing or you pan, zoom, fit or reset the
view. Stroke >> and Stroke << also change the stripe spacing.

Invisible paths are always visible in the editor. Detail Render draws one
frame with the active style and current layout, hiding Invisible paths,
Connectives, node markers and drawing overlays. The frame stays on screen
until the next sketch redraw. Pan, zoom, edit or press Esc to return to
the editor. The command leaves symbol layout and area generation alone.
With base250 from fontcolours_b.xml the following conventions apply.
Pitch Bound has continuous ink with repeated right-hand ticks. Ceiling Bound
has a tick at the centre of each dash. Estimated Wall uses short black dashes.
These dimensions are fixed in drawing coordinates while previewing.

At a node, the walk turns from the incoming path to the next bounding path in
angular order. It collects Connectives within that angle, regardless of where
their far endpoints lie. Centrelines and Connectives do not bound areas.
Dead ends cancel on the way back. The exterior and rock areas are discarded.
Pitch holes keep their outlines. A repeated bridge to an inner contour cancels
under the even–odd fill rule.

The area height includes one destination node per directed path in
the reduced walk. A missing height contributes zero. Higher areas blend over lower
ones, with path strokes visible over the fill. These are flat plan fills.

## Editing the interface

Open editor/Main.tscn in the 2D workspace. The top-level VBoxContainer holds
Menus, Workspace and Footer. Expand Workspace → SidePanel → SketchLineStyle
to edit the line style controls, path commands and update grid. Panels holds
the lower tabs. Workspace → Drawing → Plan contains the orthographic sketch scene.
The split bars resize both panels. Use the style buttons or dropdown to change the type of all selected paths.
Clear selection first to choose the next drawing style independently.
Deleting a path retains shared nodes. Undo restores the original path order
and node IDs. Centreline deletion is disabled by default.
Spline rendering, hit testing against curves and the spline button are disabled.
The reader retains the XML spline flag.

Opening a sketch frames the centreline when possible. The white plan uses
TunnelX editing colours. Walls and details are blue, estimated walls blue,
pitch and ceiling boundaries purple and cyan, Centrelines red, Invisible
paths green and Connectives yellow-green. Connectives are visible by default.
Estimated Wall, Pitch Bound, Ceiling Bound and Connectives start dashed.
Display → Not dotted makes them solid in the editor. Dashes continue around
bends and scale with stroke width. While drawing, the whole unfinished path
uses a solid magenta Detail line. A finished, selected Pitch Bound or
Ceiling Bound has one magenta tick on the right at the end of its first
segment. Reflect reverses the tick direction. The scale bar measures projected distance.

## Implementation

The reusable code in addons/tunnelx reads node IDs, paths, station names, offsets
and endpoint heights. Scene composition and input live in editor. Geometry stays
local to the sketch. Ten drawing units make a metre, with XML X, Z and Y mapped
to Godot X, Y and Z respectively. The world offset is retained separately.
Rendering batches segments by layer and expands strokes in screen space.

On load and on explicit Update Node Z, elevations use up to four reachable survey nodes weighted by inverse squared
distance along the sketch graph. Path lengths use the original polyline and
height varies by distance along each rendered stroke. Drawing a path copies a
known height from its existing endpoint to a newly created endpoint, if any.
Edits leave all surviving nodes at their current heights until Update Node Z.
The search can pass through a station on drawing paths while keeping its
surveyed height fixed. It skips Centreline and dropdown edges. A zsetrelative
or frame Connective adds its signed offset from start to finish and subtracts
it in reverse. Nodes without a reachable station appear at local zero and are
counted in the footer. Sloping 3D passage surfaces,
vertical image planes, nested sketch rendering and direct dragging of
existing points are out of scope for this version.

## Tests

Run with a debug-capable Godot 4.7 executable from the project directory.

```sh
godot --headless --script tests/scans.gd -- res://tests/network.xml
godot --headless --script tests/scans.gd -- "$HOME/data/cuccexpo/drawings/290/fishfacerazor3.xml"
godot --headless --script tests/viewer.gd -- res://tests/network.xml
godot --headless --script tests/drawing.gd -- res://tests/network.xml
godot --headless --script tests/path_edits.gd -- res://tests/network.xml
godot --headless --script tests/delete_click.gd -- res://tests/network.xml
godot --headless --script tests/topology.gd -- res://tests/network.xml
godot --headless --script tests/roundtrip.gd -- res://tests/network.xml
godot --headless --script tests/labels.gd -- res://tests/network.xml
godot --headless --script tests/labels.gd -- "$HOME/data/cuccexpo/drawings/290/fishfacerazor3.xml"
# Subset and symbol tests require the standard sibling TunnelX symbols folder.
godot --headless --script tests/subsets.gd -- res://tests/network.xml
godot --headless --script tests/subsets.gd -- "$HOME/data/cuccexpo/drawings/290/fishfacerazor3.xml"
godot --headless --script tests/symbols.gd -- res://tests/network.xml
godot --headless --script tests/symbols.gd -- "$HOME/data/cuccexpo/drawings/290/fishfacerazor3.xml"
godot --headless --script tests/symbol_layout.gd -- res://tests/network.xml
godot --headless --script tests/symbol_layout.gd -- "$HOME/data/cuccexpo/drawings/290/fishfacerazor3.xml"
godot --headless --script tests/area_signals.gd -- res://tests/network.xml
godot --headless --script tests/area_signals.gd -- "$HOME/data/cuccexpo/drawings/290/fishfacerazor3.xml"
godot --headless --script tests/areas.gd -- res://tests/network.xml
godot --headless --script tests/areas.gd -- "$HOME/data/cuccexpo/drawings/290/fishfacerazor3.xml"
```

The synthetic sketch checks vertical legs, shared nodes, disconnected geometry,
straight segments, selection, inverse-square heights, layer visibility and camera behaviour.

Run `godot --script tests/strokes.gd` with a graphical display to check diagonal joins, dash continuity and selection colour.
