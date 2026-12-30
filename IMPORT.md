# Import workflows

| What you want to do | Where to start |
| --- | --- |
| Start a new sketch from survey data | **File → Open Survex…** |
| Add survey data to the sketch you are editing | **Import → Import Survex File** |
| Open a Therion project or a single drawing | **File → Open th2…** |
| Connect stations to passage walls | **Import → Preview Centreline Connections** |
| Move artwork onto an updated survey | **Import → Preview Down Sketch** |

## Add survey legs to an existing sketch

1. Finish the current path. Choose **Import Survex File** and select the
   `.svx` file. TunnelX expands includes and stores the text in an S-shaped
   Connective. You can inspect the text before adding any legs.
2. Select the S you want. With no survey selected, **Import Centreline**
   uses the first survey Connective in the sketch.
3. Set **Include splays** if you want the extra shots to walls and features.
   **\*title Subsets** and **\*date Subsets** tag new legs by survey title
   and date. These settings also apply to **File → Open Survex…**.
4. Choose **Import Centreline**. TunnelX runs Survex’s `cavern` and adds
   new legs. An existing network needs a shared station. If the command
   cannot be found, use **Locate cavern…** to select the executable.

To reprocess an edited S, repeat steps 2–4. Legs already in the drawing
are skipped. To move artwork to a newly solved centreline, use Down Sketch.

## Review one Therion scrap

Open a `.th` project for the full set of drawings and joins, or a `.th2`
file for just its plan scraps. Choose a Survex v8 `.3d` file if prompted.
The master opens first. In **Sketches**, tick **Show** beside a scrap and
double-click its name. Each drawing has its own undo history and save location.
See the [Gemshöhle example](addons/tunnelx/editor/README.md#opening-a-therion-plan-project)
for the replacement centreline and optional background images.

With the scrap open, choose **Preview Centreline Connections**. Inspect the
pink lines on both sides of the passage, particularly near junctions and
overlapping levels. Zooming or moving the view clears the preview. Run it
again after moving. **Apply Centreline Connections** recalculates for the
whole active sketch, splits walls where necessary and adds Connectives.
One Undo reverses the batch. Check any remaining gaps by hand.

## Transfer artwork with Down Sketch

In **Sketches**, the row marked **Editing** is the destination. A single
click selects another sketch as the source. Double-clicking changes which
drawing you edit. The **Master** checkbox alone does not choose a destination.

1. Edit the drawing with the centreline you want to keep. Single-click the
   source scrap. The drawings need at least one matching survey leg.
2. Choose **Preview Down Sketch** to check the approximate position in pink.
   The final import adjusts the drawing locally around matched survey legs.
3. Check the three switches below. **To preserve the destination’s survey
   tags exactly, turn off both Cen-Subsets switches.** Both start checked.
4. Choose **Import Down Sketch** once. Inspect the result and undo if needed.
   Importing again can duplicate the artwork. Save the destination when ready.

| Switch | Effect when checked |
| --- | --- |
| **Exclude Centrelines** | Keep the destination survey. Uncheck to bring in unmatched source plan legs too. Matched legs are never duplicated by this switch. |
| **Import Cen-Subsets** | Add source subset tags to matched destination legs. |
| **Clear Cen-Subsets** | Remove existing tags from matched destination legs before copying. With both switches on, source tags replace destination tags. With only Clear on, matched legs lose all their tags. |

### Check where the networks meet

These commands select legs for inspection. Neither deletes anything.

- **Find Centreline Joins** — edit the detail sketch and single-click the
  master. This selects matched detail legs touching additional master legs.
- **Select Downsketch Centreline** — edit the larger network and single-click
  the detail sketch. This selects **outside** legs in the edited network.
  The search starts at matched interior legs and stops at legs tagged
  `_CentrelineCut_` in the detail sketch. Cut legs are retained. Without
  cuts, connected branches remain inside and disconnected networks may be
  selected. Check the selection before deleting anything.
