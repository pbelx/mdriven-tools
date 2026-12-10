---
name: mdriven-viewmodel-layout
description: Edit MDriven ViewModel placing containers to arrange fields into rows and columns, control widths and vertical spacing, and preserve dropdown bindings. Use for layout changes in an existing Designer model through MCP.
---

# MDriven ViewModel Layout

Use the local Designer MCP evaluator to change an existing ViewModel's layout. A ViewModel is a `Span`; a widget is a `Column`; a vertical layout is a `PlacingContainer` with `Type := #Column`. Do not confuse the last two.

## Scope and connection

- Use the user's port and ViewModel name. Query the live model rather than relying on a previous session's names or IDs.
- Read the sibling [evaluator skill](../mdriven-eval/SKILL.md) for transport. The sibling [inspector skill](../mdriven-viewmodel/SKILL.md) covers inspection.
- A request to move or resize fields authorizes layout changes, not colors, card styling, data-model changes, or action changes. Preserve existing expressions and behaviour unless the user asks to change them.
- Clarify ambiguous left/right wording when necessary; otherwise state the intended order before editing.

## Inspect before editing

Export a before-state of the Span, its columns, nestings, and relevant placing containers. Preserve actual IDs, order, bindings, size settings, and existing styles so a rollback can restore them without guessing.

Inspect these properties with the read-only evaluator:

```ocl
Span.allinstances->select(s|s.Name='TargetView')->first.OwnedColumns
Span.allinstances->select(s|s.Name='TargetView')->first.Nesting
Span.allinstances->select(s|s.Name='TargetView')->first.PlacingContainer
MCPServerInfo.MetaModelMetaInfo('PlacingContainer')
MCPServerInfo.MetaModelMetaInfo('Column')
```

Include column `Expression`, `ColumnForPickList`, `ReferedNesting`, `PCIndex`, `PlacingContainer`, size/margin properties, and `ErrorText`. Walk the root's `ChildContainers` to establish the actual render order. Do not dump the whole model when a filtered query is sufficient.

## Build rows without losing fields

- Keep an outer Column containing ordered child containers: title, first row, second row, and remaining content.
- A container should contain either widgets in `Columns` or child containers in `ChildContainers`, without mixing them.
- Assign unique, task-specific names to new containers. Re-query by immutable ID or unique name when moving widgets. Do not keep a binding such as `let parent=field.PlacingContainer` across moves and assume it still identifies the original container; paths can change as associations change.
- Move existing widgets with `destination.Columns.Add(existingColumn)`. Do not recreate widgets just to move them.
- Set the row's `Type := #Row` after assigning its members, then read back `TypePresentation` to confirm it remains a Row.
- Set widget `PCIndex` explicitly for left-to-right order. When reordering existing widgets, also reorder the container's `Columns` list with `box.Columns.Remove(c)` and then `box.Columns.Add(c)` in the new order. Otherwise Designer saved the old order to the `.modlr`, even though the live `PCIndex` values read back correctly (verified). Check the saved file before uploading. Inspect `ChildContainers` order separately for top-to-bottom order.
- A widget added later to an existing row can still render last after both of the above (ecommerce v15 dashboard, 2026-12-10). It moved into place only after the ViewModel's own `OwnedColumns` were reordered the same way (`span.OwnedColumns.Remove(c); span.OwnedColumns.Add(c)` for the columns that follow it) **and** the browser logged in again. A tab or session already open keeps the old layout, so test with a fresh login before concluding a reorder failed.
- To insert new rows before an existing final container, remove that final container from the root's collection, append the new rows, then add the final container back. This is a reparenting operation, not deletion.
- **Moving existing widgets or containers can crash Designer (seen twice, ecommerce v15, 2026-12-09/10).** Re-parenting an existing column (`newBox.Columns.Add(existingColumn)`) or container (`root.ChildContainers.Remove/Add`) raised an Eco assertion, "Assertion Failed" in `SingleAssociationEndPolicies.Unlink_Current`. Once Designer then stopped answering MCP and closed, losing the unsaved edits. Creating new objects never triggered it. So:
  - **Save immediately before any move**, and do the move as a single call.
  - Prefer creating new containers at the end of the root, and move as few existing objects as possible (one column rather than a container).
  - If the assertion dialog appears, press **Ignore**. Designer carries on and can still save. Abort closes it.
  - Save again straight after the move, then read back the container tree.
- Preserve every existing field, including photos and helper columns. Do not delete an apparently unused container until its contents and role are known.

### Dropdown invariants

A dropdown field generally needs all of:

1. Its object expression, such as `self.Farmer`.
2. `ColumnForPickList` referencing a source column in the same ViewModel.
3. A source expression returning the relevant objects, such as `Farmer.allinstances->orderBy(x|x.FarmerName)`.
4. The source's `ReferedNesting` and its presentation column, such as `Pres` with `self.FarmerName`.

Keep source columns and presentation nestings when rearranging fields. Source columns can be required to have a placing container even though they supply options rather than independent controls. Preserve the original arrangement or place the source alongside its associated field, then validate.

The high-level layout application API can drop omitted columns, including pick-list sources and nesting presentation columns. **Do not apply an incomplete tree.** A message listing dropped columns is a warning that the operation may remove bindings; do not assume transport success means the dropdowns survived. Prefer direct reparenting for a small row edit.

## Size by container direction

`PCMinSize` / `PCMaxSize` act along the parent container's primary axis. `PCMinSizeSecondary` / `PCMaxSizeSecondary` act across it:

| Parent | Primary size | Secondary size |
|---|---|---|
| Row | Width | Height |
| Column | Height | Width |

- In a Row, equal width settings, `PCGrow`, and margins give consistent paired fields. For example, a user-approved 320px width uses primary min/max 320 and a 16px right margin on the left field.
- In a Column, use secondary min/max for that same width. Remove fixed primary sizes when natural control heights are intended. Setting primary min/max to 320 here produces tall controls and large apparent gaps.
- When moving a widget from Column to Row or vice versa, migrate or clear axis-dependent constraints. Review both axes; changing the container direction alone is insufficient.
- Use `PCGrow := 0` for natural-height widgets in vertical content, `JustifyContent := #Start`, and modest explicit margins for compact stacking. Preserve useful textarea/photo height.
- A container can remain wide even when its fields are narrow. Inspect its own cross-axis alignment and parent stretch behaviour. Use native sizing/alignment first. Add scoped layout-only CSS only if necessary; do not add a visual theme to solve a width problem.
- A button in a Row next to labelled fields sits too high. Items in a Row line up at the top, and a field (label above its input) is taller than a button, so the button lines up with the labels. Set `PCSelfAlign := #End` on the button's column. It moves only that item to the bottom of the row, where the inputs end. Nothing else moves and no CSS is needed (in Designer: the column's SelfAlign). Verified on ecommerce v15 (2026-12-10): Clear and Refresh beside date boxes; the button and input bottoms matched (256/256 and 187/187 px). Check it by comparing `getBoundingClientRect().bottom` of the button and the field's `input`/`select`.
- A grid fills to the bottom only when every container above it has height to give. Set `Grow := 1` on the grid's container and `PCGrow := 1` on the grid column (Turnkey renders `flex-grow:1; min-height:160px`).
- A ViewModel mounted inside another (`Column.MountedViewModel`) renders its root container as a plain flex item of the host container. A standalone page's root is sized to the window, but a mounted root with no `Grow` stays content-height, so its grid stops short. Set `Grow := 1` on the mounted ViewModel's root `PlacingContainer`; the standalone page is unaffected (verified). That alone is not enough when the host's own containers do not grow: every container from the host root down to the one holding the mount needs `Grow := 1` too. On ecommerce v15 (2026-12-09) the admin shell had a Row (`AdminHome_Row`) and one tab container per mounted page; with only the mounted roots growing the grid stopped at 548 of 1000 px, and with the Row and all tab containers at `Grow := 1` every grid reached the window bottom at 1920x1080 and 1366x768. This replaces a CSS stand-in (`.<Host> .tk-data-table__content--min-height { min-height: calc(100vh - 300px) }`).
- To find which element limits height in the browser, walk up from the grid in the console and print each ancestor's computed `height`, `display`, `flexGrow` and `overflowY`. The first ancestor whose height drops below its parent's is the cause. Generated class names such as `pcHost_0_1_0` are positional, so prefer a model fix over CSS that targets them.
- Preserve wrapping when requested. Fixed widths can wrap but may still overflow very narrow screens; do not claim full responsiveness without checking it. For breakpoints, class hooks and mobile recipes, see the [responsive UI skill](../mdriven-responsive-ui/SKILL.md).
- A container's own `MinSize` / `MaxSize` also act along its parent's primary axis. A Column nested in a card Row is a vertical box, so `MaxSize := 200` on it rendered as `max-height:200px`, not a width. A 200px photo filled it and pushed the text out of the card (verified). Constrain card width on the card itself, or with CSS.
- A model Style with padding (for example a Card style with 20px a side) reduces the space available to fixed-width children. Use `width:100%` inside it rather than a pixel width.
- After building a container, check that no container has both `Columns` and `ChildContainers`. If a widget must sit beside child containers, give it its own child container.

To clear a nullable size through Action Language, copy a verified null value from a known unchanged property of the same type if the evaluator does not accept an untyped null literal. Never copy from an arbitrary property without checking its current value. Wrap the assignment in parentheses when it follows `let ... in`: `(b.MaxSize := a.MaxSize)`. Without them, the evaluator reported `"a" is not a type name` (verified).

## Verify and save

After mutation, inspect `expressionError`, `createdobjects`, and `modelwideErrors` in the nested evaluator response. Validation can lag behind a mutation; perform a fresh read after Designer has recalculated before deciding whether an error remains.

Verify meaningful invariants:

- Requested root row order and each row's `TypePresentation`.
- Each row's widgets ordered by `PCIndex`.
- Every original field still belongs to the ViewModel and the intended rendered container.
- Dropdown source references, collection expressions, presentation nestings, and labels remain intact.
- Correct width axis, natural heights, margins, and no new model errors.

When app access is available, inspect the rendered form and check spacing and dropdown options without submitting a delivery or deleting data. Metadata validation alone does not prove visual correctness or that runtime reference data exists. State any unverified appearance or runtime behaviour explicitly.

Save the model with the [save script](../mdriven-eval/SKILL.md#save-the-model-instead-of-asking-the-user-for-ctrls). If it reports that the file did not change, report that changes are only in the active model and ask the user to save (Ctrl+S). Do not claim they were persisted.
