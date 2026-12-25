# Embedding the plan editor

Install `addons/tunnelx` and `addons/tunnelx-filesystem` from the same checkout.
Instance `res://addons/tunnelx/editor/Editor.tscn` as a Control. The embedded
editor starts with a new sketch. Use its File menu or Files tab to open a
drawing. A host can give the editor a dedicated SubViewport and route keyboard
and pointer events there while editing. Its internal Plan viewport has a
separate World3D so the plan camera only sees drawing geometry.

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
`tests/network.xml` into a clean Godot 4.7 project with the two addons.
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
