# Spatial view

In standalone TunnelX, choose **View → Spatial view** to inspect open, nonempty
drawings together. The second 3D command opens the local Expo examples from
`~/data/cuccexpo/drawings` using the editor's usual open-sketch list.
It reuses drawings that are already open, including unsaved edits. This
preset and its refresh include only 1623, Upper B and Fish Face. The general
Spatial view command includes all open drawings and assumes compatible grids.

Drag to orbit, middle or right drag to pan, and use the wheel to zoom at the
pointer. Double-click a passage surface, wall or survey leg to centre the
orbit at that depth. The frontmost hit wins, so hide a foreground layer
to pick behind it. Double-click a drawing in the list to fit it. **Fit all** includes the visible
master. **Plan** looks straight down. **Refresh** takes a new snapshot of
open drawings and derives passage surfaces from current paths and heights.
Node heights update with edits. **Update → Verify Node Z** checks the result.

**Depth** colours the centreline by elevation using the same ramp as the
passage surfaces. The key includes the drawing's vertical offset, in metres.
The range covers the full set of drawings at refresh time and stays fixed
while navigating or hiding layers. Turn Depth off for per-drawing leg colours.

**Labels** shows sketch text facing the camera at each Connective's start.
The pooled billboards use the subset label colour from fontcolours. Unmapped
survey subsets get a consistent hue from their name. Zoom in to reveal smaller
labels. Below six projected pixels only Area-sized or larger text is eligible.
Overlaps and the edge of the viewport can still hide a name.

**Symbols** shows the editor's provisional
symbol outlines at the Connective height using the selected symbol library.
Refresh after editing text, symbols or styles. The spatial window does not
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
prepares annotations on the same explicit refresh as the geometry. Its
Labels child shares up to 64 visible Label3Ds across all sketches and
uses the viewport camera, including perspective cameras. A standalone
OpenSketch can supply the drawing without an editor. If the symbol directory
is missing the viewer uses built-in text sizes and omits symbol previews.
Station picking and the measurement overlay belong to the desktop window.

The spatial view assumes a common coordinate system, subtracting the
master's offset (or the first sketch's offset) before converting to Godot
east, up and south. It makes no adjustments to surveyed heights. Paths and surfaces
with missing heights lie flat on one shared plane, 1 m below the lowest known
height across the refreshed sketches. With no known heights the plane is 1 m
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
