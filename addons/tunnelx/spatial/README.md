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

**Measure** snaps two clicks to named endpoints of displayed centreline legs.
The readout gives straight-line and horizontal distances, signed height change
and grid bearing from A to B. A third click starts another measurement.
Picking uses projected distance, so a station behind a surface can still be
selected. Rotate the view to separate overlapping stations. Toggling layers or
refreshing clears the measurement.

The standalone window owns the camera and controls. SpatialView.tscn contains
the geometry alone. It assumes a common coordinate system, subtracting the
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
