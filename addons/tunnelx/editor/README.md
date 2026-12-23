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
There is no host change notification or shared spatial view contract yet.

For a standalone test of embedding, copy `tests/embedded_editor.gd` and
`tests/network.xml` into a clean Godot 4.7 project with the two addons.
Run `godot --headless --import` and then
`godot --headless --script tests/embedded_editor.gd -- --host-option`.
