# Embedding the plan editor

Install `addons/tunnelx` and `addons/tunnelx-filesystem` from the same checkout.
Instance `res://addons/tunnelx/editor/Editor.tscn` as a Control. The embedded
editor starts with a new sketch. Use its File menu or Files tab to open a
drawing. A host can give the editor a dedicated SubViewport and route keyboard
and pointer events there while editing. Its internal Plan viewport has a
separate World3D so the plan camera only sees drawing geometry.

**View → Click Tools** adds a row for a single-button pointer or a touchscreen
with mouse emulation. Zoom + and Zoom − immediately zoom about the centre
of the drawing. Choose Zoom drag and drag up to zoom in or down to zoom out.
The starting point stays fixed. Shift + middle drag does the same with a mouse.
Arm Ctrl or Shift, optionally with Right, Double or Pan.
The next left click or drag on the plan or a tree uses
that combination until release. For example, Shift + Right picks an area,
Ctrl joins a node and Double opens a sketch row. Esc clears an armed choice
first, then acts like keyboard Escape. Hosts should forward ordinary pointer
events and avoid arming a second set of modifiers at the same time.

The standalone project still runs `res://editor/Main.tscn`. This inherited
scene handles window file drops, command-line arguments and reopening the
last drawing. Neither launcher files nor host autoloads are needed to embed
the editor.

The full symbol palette and fontcolours use an external TunnelX symbols
directory. Choose it in the symbols panel if the default sibling checkout
is absent. Compiling a Survex survey requires cavern.

Each drawing under OpenSketches owns its document and undo history. The
Sketches list can select a source for import independently of the edited
drawing. The node internals and tree metadata are private to the editor.
A [SpatialView](../spatial/README.md) can follow those same drawings.

A closed image frame connected to a matched station follows that station
during import. A second matched station sets rotation and uniform scale.
The importer favours long baselines with short connected routes on the sheet,
then tries the nearest exit. With only one match it translates the scan.
The outline moves with the paper. Unlinked scans retain the usual warp.
No extra Connective or image download is needed.

In **img**, select a scan and press **Select centreline legs**. Selection
follows the scan’s station connections and stops at the paper edge, including
bends that leave and return. **Trim** uses the saved outline. Thin Z limits
which of the resulting legs are selected.

In **subs → Colour by**, choose **Subset** (the default) for mapped colours, **Height** for the visible altitude range or **SubsetCut random** to see all connected regions and edges regardless of subset selection. Select `_SubsetCut_` and use **Add to Subset** on a boundary to block that crossing. A red-to-blue gradient traces a remaining route around the cut. Orange marks parallel crossings. Select a different incomplete cut (purple) to trace it. Clearing the selection leaves the colour mode unchanged. Only the path memberships are saved.

In **Sketches**, click a row to choose its subset style and colours. Double-click
to edit. **Automatic** uses the first non-image mapping frame in drawing order.
**None** keeps the original subset names. An explicit frame selection follows
its session path ID. Deleting that frame leaves the selection marked missing
and undo restores the mapping. Copying scan XML leaves the choice alone.

**Show** controls one drawing’s 3D visibility and grey plan underlay for
everyone. Each player's active plan remains visible and editable.
**3D area colour** chooses Altitude or Subset for the whole session,
including future drawings. The observer’s **By Subset** switch controls
the same setting. The plan colour menu and centreline Depth stay independent.
**Master** designates one shared survey
for display suppression. Choosing it does not trim legs or change the import
source. These settings live for the session, outside XML and drawing undo.

**Display → Share display** copies the current 2D switches once to connected
players editing the same sketch. Players with a path, split or unfinished
form in progress, or a plan awaiting installation, skip the request. The
sender sees a send notice. Only recipients who apply it see an applied notice.
Camera, selected scans, subset filters and 3D controls stay local.

SketchLink forwards this live `display` message with a drawing `key`, Boolean
`flags` (centreline, connective, nodes, station_names, areas, not_dotted,
hide_splines, show_background, grey_tracing) and `thin_z` (Boolean enabled,
float lower and upper in local drawing units). It never enters the join
backlog, presentation registers or undo history. Older peers ignore it.

Collaboration sends a `presentation` dictionary over the existing ordered link.
Forward it unchanged, including after the catalogue on late join. It contains
`kind`, sketch `key`, `id` (presentation Lamport counter shifted left eight bits
plus author slot), `field` and `value`. The highest ID wins independently for
each row of the following table. Per-sketch fields have separate registers
for each positive drawing key.

| Field | Key | Value |
| --- | --- | --- |
| `style` | drawing | style name |
| `frame` | drawing | integer, 0 automatic, -1 none, positive path ID |
| `shown` | drawing | Boolean, including false |
| `master` | drawing or 0 to clear | true |
| `area_colour` | 0 | string `altitude` or `subset` |

Any peer can relay the latest choices on join. Preserve the original ID
and allow a different forwarding peer. Dispatch by field before interpreting
key zero. A missing visibility setting defaults to shown. Each peer needs
the same fontcolours library. The link carries no style files.

For TunnelXR, accept the two new fields in SketchLink's presentation
validator on both send and receive, keeping the existing local-file guard
for positive keys. Pin matching copies on all devices. Older validators
drop these choices. No new RPC is needed. The existing host reads
`source._state.shown` and `editor.get_node("%sketches")._by_subset`.
After a successful progressive build or manual Refresh, read the current
choices again. Set the lit area shader’s `by_depth` to the inverse of
`_by_subset`. On layer visibility changes, remask covered legs and update
the floor footprint. Remove the host's direct local colour toggle when
switching to the shared dropdown. These host integration details refer to
the current private implementation.

For a hidden multiplayer replica, call `hide()` on the Editor Control itself.
Disabling only the enclosing SubViewport leaves the nested Plan drawing.
Keep the editor in the scene tree and processing so Collaboration continues
receiving edits. Geometry, path meshes, annotations and optional verification
remain live. The editor defers subset, selection, image and fill refreshes
after replay until `show()`. Ordinary wall moves reuse the subset tree and
image index. Area repair flags new or reheighted faces for recolouring,
and subset edits also invalidate the faces on either side of each changed
path. Opening or switching sketches still prepares the new sketch's layout.
A draft still holds incoming edits until it ends.

Run `godot --headless --script tests/hidden_editor.gd -- /path/to/fishfacerazor3.xml`
from tunnelx-godot to compare the visible and hidden recipients and check
the plan after reopening.

For a standalone test of embedding, copy `tests/embedded_editor.gd` and
`tests/network.xml` into a clean Godot 4.8 project with the two addons.
Run `godot --headless --import` and then
`godot --headless --script tests/embedded_editor.gd -- --host-option`.

## Saving and drawing generations

**File → Save** (Ctrl+S) writes the current local XML file. New sketches,
web drawings and Survex imports first prompt for a local XML destination.
After **Save As** (Ctrl+Shift+S), Save writes to that copy.

Each save creates or updates a visible text Connective in `_TunnelXInfo_`.
The XML records the TunnelX Godot version, a new positive 63-bit generation
number and the UTC save time. The current session keeps the generation it
loaded, or zero for a drawing without a recognised label. A Java resave can
retain the number even when the drawing changes. Check drawing agreement
separately before replaying edits.

After a successful local save the editor appends the OS username and the
parent folder and filename to the live label. This ordinary text edit
explains the unsaved star. Undo once to return to the saved state, then
again to undo the generation label edit. The next save replaces the
receipt. Anyone viewing the live sketch can see it, and diagnostic copies
of the live state can include it.

## Opening a Therion plan project

Use **File → Open th2…** to open one drawing (.th2) or a project (.th).
A drawing opens just its own plan scraps. Choose the Survex v8 centreline
when prompted. If nearby projects agree on the enclosing survey name,
the reader uses it to disambiguate station names. Open the project to
include neighbouring drawings and their joins.

For a local project the importer follows relative
`input` paths and uses the project's Survex v8 `.3d` import. If that file is
missing, select a replacement. For CUCC's `gemse.th`, use `loser/1623.3d`
in place of the missing `all.3d`. The historical `0728` survey in
`colstest_1` is provisionally matched to `1623.107.coldest`. Check it before
using the drawing.

Choose **Open without images** or **Choose drawings…**. The latter reads
existing TunnelX XML files named after the scraps, such as `diamond.xml`.
Select the directory containing those files. Each first usable registered
image is referenced by its resolved path. Keep the image files available.
This step does not run Therion.

The master opens first. In **Sketches**, check **Show** and double-click
a scrap to edit it. Each drawing is independent and unsaved. Use **Save As**
for drawings you want to keep or **Unload** to discard one. The source files
stay untouched. No project file is required to reopen a saved XML drawing.

The reader handles the plan subset used by Gemshöhle, including nested
surveys, stations, linework, labels, point symbols and joins. It fits each
scrap by translation, rotation and uniform scale. Intermediate stations on
survey routes inherit interpolated offsets. The compiled centreline has
coordinates for leg endpoints, so coincident station names share a node.
Check import warnings for missing controls and skipped scraps. Extended
elevations, Therion area fills, layout code and exact symbol styling are
outside this importer. Curves become sampled paths. Snow and unrecognised
point symbols become text. Use the TunnelX symbol library for symbol previews.

**Therion-neighbours** contains editable arrows. “To?” means the exit was
inferred or needs checking. A join with multiple contacts gets one indication
in each direction. No cross-sketch geometry is joined automatically.

**Import → Apply Centreline Connections** works on the active plan.
One **Undo** removes the station ties, boulder links and associated splits.
The search reaches eight metres on either side of simple survey stations.
At an open end it also tries directions up to 30 degrees from the normal.
It skips branches, existing ties and obstructed directions. A wall endpoint
within ten centimetres is reused, otherwise the wall is split. Review
crossing levels and remaining gaps before using **Import Down Sketch**.

Therion rock borders and edges import as **Detail** paths in
**Therion-boulders**. The command also recognises closed Detail paths in
older drawings. It adds one **Invisible** line at a time, choosing the
shortest clear gap from a boulder corner to a wall or an already connected
boulder corner. It checks each gap against the drawing and previous links.
Groups without a clear route are left for manual review.
