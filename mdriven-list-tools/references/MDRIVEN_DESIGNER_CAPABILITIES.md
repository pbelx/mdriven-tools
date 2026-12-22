# MDriven Designer MCP Capability Notes

These findings were verified against a local MDriven Designer on port `8888` using Designer revision `7.2.0.17528`. The MCP server identified itself as `MDrivenDesignerMCPServer 7.2.0.0` and negotiated protocol `2024-11-05`.

Revision `17526` introduced `MetaModelMetaInfo`, Wiki search/page lookup, and related improvements. Older builds can expose the same top-level evaluator tools without supporting these embedded functions, so always inspect the running server.

## Top-level tools versus embedded capabilities

`tools/list` reports the MCP tools. Much of the useful Designer API is then reached by sending expressions to:

- `MCPTool_MDrivenDesigner_EvaluateOCLOnMetaModel` for read-only queries
- `MCPTool_MDrivenDesigner_EvaluateActionLanguageOnMetaModel` for action expressions that can mutate the model

Other top-level tools:

- `MCPTool_MDrivenDesigner_SaveToUpdateRunningApp` saves the model (see below).
- `MCPTool_MDrivenDesigner_GetLoadedMDrivenDesignerFile` returns the full path of the open `.modlr`.
- `MCPTool_MDrivenDesigner_GetCurrentErrors` returns the model errors on their own, as JSON: `{"modelwideErrors":[]}` when there are none. **Newer Designer builds only:** seen on revision 17804 (21 Dec 2026), the latest at the time, and not recorded in the 17528 checks above. The MCP server reports `7.2.0.0` on both, so the server version cannot tell you whether the tool exists. Check `tools/list` before calling it, and fall back to `modelErrorCount` and `errors`, which every evaluation returns on all builds. Note that its description and that of `GetLoadedMDrivenDesignerFile` both read "Get all known model errors"; only the names tell them apart.

Use these discovery expressions before assuming an operation exists:

```ocl
MCPServerInfo.GetOverViewOfCapabilitiesForOCL
MCPServerInfo.GetOverViewOfCapabilitiesForActionLanguage
MCPServerInfo.MetaModelMetaInfo('Attribute')
```

`MetaModelMetaInfo(typeName)` returns metadata for a metamodel type, including its properties, associations, and callable operations. It is the best way to discover the exact API supported by the current Designer build.

## MDriven Wiki access

The Designer can search and retrieve MDriven Wiki content through the read-only OCL evaluator:

```ocl
MCPServerInfo.WikiSearch('OpenDocument report')
MCPServerInfo.WikiFetch('Documentation:MCP')
```

Search first when the exact page title is unknown, then fetch the selected title.

## Designer Vibe data

The following read-only expression returns the prompt currently associated with Vibe information:

```ocl
MCPServerInfo.GetVibeInformationPrompt()
```

On the verified build it returned `Please provide information about the Vibe.`

The richer Vibe methods must be invoked through the Action Language evaluator:

```ocl
Diagram.allinstances->first.GetTajsonInformationVibe()
MCPServerInfo.GetPromptToReachUserWishThatIncludesCurrentDiagramModel('Describe the requested change')
```

`GetTajsonInformationVibe()` returns TAJSON describing the current diagram: placed classes, attributes, placed view models, and association information. Association records can appear once in each direction, so consumers should normalize them before counting or displaying associations.

`GetPromptToReachUserWishThatIncludesCurrentDiagramModel(...)` returns instructions, the expected JSON response schema, current-model TAJSON, and the supplied user wish.

Although these calls can be observational, the Action Language evaluator itself is mutation-capable. Inspect `createdobjects`, `modelwideErrors`, and `expressionError` in every result.

## Associations and visible diagram lines

Semantic associations and their visible diagram connections are separate:

- `Association` represents the relationship in the model.
- `AssociationEndConnection` represents its placement/line on a diagram.

If associations exist but their lines are missing, inspect the `Diagram` metadata and run this through the Action Language evaluator with the intended diagram as context:

```ocl
self.RestoreAssociations()
```

`RestoreAssociations()` creates the missing diagram connection objects. It cannot reconstruct semantic associations when `Association.allinstances` is empty.

### Creating associations that survive save and reopen

An `Association` created through Action Language must be owned by the model package. Creating the association and its two ends without package ownership can make a line appear temporarily, but saving reports errors such as:

```text
AssociationEnd InvoiceLine.Invoice not part of association.
Probably due to incorrect or missing UmlElement attribute
```

The relationships then disappear when the model is reopened. The required ownership step is:

```ocl
pkg.OwnedElement.Add(assoc)
```

A complete creation pattern is:

```ocl
let pkg=Package.allinstances->first in
(
  let left=Class.allinstances->select(c|c.Name='Invoice')->first in
  (
    let right=Class.allinstances->select(c|c.Name='InvoiceLine')->first in
    (
      let assoc=Association.Create in
      (
        pkg.OwnedElement.Add(assoc);
        assoc.AssociationEnd.Add(AssociationEnd.Create);
        assoc.AssociationEnd.Add(AssociationEnd.Create);
        assoc.AssociationEnd.at0(0).Participant:=left;
        assoc.AssociationEnd.at0(0).Name:='Invoice';
        assoc.AssociationEnd.at0(0).Multiplicity:='1';
        assoc.AssociationEnd.at0(1).Participant:=right;
        assoc.AssociationEnd.at0(1).Name:='Lines';
        assoc.AssociationEnd.at0(1).Multiplicity:='0..*'
      )
    )
  )
)
```

When repairing a model whose prototype-data `ModelInfo` already references association-end IDs, assign those existing IDs to the recreated ends or update the prototype-data metadata. Otherwise, prototype data can point to obsolete model elements.

Before saving, verify that every association has a package and exactly two ends:

```ocl
Association.allinstances
  ->collect(a|a.Package_.Name.concat('|').concat(a.AssociationEnd->size.asString))
```

Each result should resemble `Package1|2`. Then restore the visual connections:

```ocl
Diagram.allinstances->first.RestoreAssociations()
```

Finally, save (`mdriven-eval/scripts/save.mjs`, or `Ctrl+S`), reopen the model, and verify that `Association.allinstances->size` and `AssociationEndConnection.allinstances->size` still have the expected values. A visible line alone does not prove that the semantic association is persistable.

After an MCP mutation, save the model with the `MCPTool_MDrivenDesigner_SaveToUpdateRunningApp` tool (`mdriven-eval/scripts/save.mjs`). It writes the `.modlr` like Ctrl+S and updates the running Turnkey prototype. It replies `Saved started` before the file is written, so confirm by the `.modlr` file time. Fall back to asking the user for `Ctrl+S` if the file does not change.

### Creating classes and subclasses

Observed while adding role classes to the ecommerce model (2026-11-25):

- **A new class needs a package too.** A class created with `Class.Create` but no package gave no error on its own, but the first association to it broke the model: `Failed to convert designtime model to a runtime model … Issue with Association <Name> … The given key was not present in the dictionary.` Set `c.Package_ := Package.allinstances->select(p|p.Name='Package1')->first` (pick the package by name; `Package.allinstances->first` was `AuthenticationPackage` in that model). Check with `Class.allinstances->select(c|c.Package_->isEmpty)`.
- **Subclass:** `c.Superclass := <parent class>`. The parent's subclasses then show in `parent.Subclasses`.
- **Attribute of a model type:** setting `a.AttributeType := '<TypeName>'` also fills the `a.Type` link (verified with an enumeration).
- **`OnCreate` on a class that has no superclass** must not start with `self.base.OnCreate`: that gives `"OnCreate" is not a member of "ECOModelRoot"`. Classes from the authentication pattern (such as `SysUser`) do have a base `OnCreate`.
- **Diagram placement:** a created class is on no diagram. `PlacedClass.Create` with `Class`, `Diagram`, `x`, `y` places it. In one run the Designer had already placed the new classes on the open diagram, stacked at `x=100, y=100`; check `PlacedClass.allinstances->select(p|p.Class.Name='<Name>')` before placing and move the existing one instead. Lines for the new associations still need `RestoreAssociations()` (above) or `AssociationEndConnection` pairs.
- **Changes live only in the open Designer until the model is saved** (save tool or Ctrl+S). If the Designer is closed without saving, all MCP edits are lost and must be redone; keep edits in a re-runnable script.

### Attributes: nullable, initial value, derived

Verified while building a 16-class savings-and-loans model from a SQL schema (2026-12-07):

- **Nullable:** `a.SetTaggedValue('Eco.AllowNULL','True')`. Without it, `AllowNull` is false and dates default to the minimum date. Make optional dates and amounts nullable.
- **Initial value:** `a.InitialValue:='True'` (a literal, not an expression).
- **Derived:** `a.AttributeMode:=#Derived; a.SetTaggedValue('Eco.DerivationOCL','<ocl>')`. Setting the mode adds the `persistence=transient` and `derived=True` tags on its own. Create derived attributes after the associations they navigate.
- **Enumerations:** `Enumeration.Create` with `Package_` and `Name`, then `EnumValue.Create` (`Name`, `IntValue`) added to `en.EnumValues`. An attribute uses the enumeration by `a.AttributeType:='<EnumName>'`. In OCL, qualify literals (`TxnDirection::Credit`) when two enumerations share a literal such as `Pending`.
- **Composite (cascade-delete) ends:** set `Aggregation:=#Composite` on the end whose `Participant` is the owner.
- **Bad derivation OCL is not in the evaluator's `modelErrorCount`.** `self.Nope->sum` returned 0 errors from the evaluator, but `mdriven-doctor` reported it: run the doctor after adding derivations.
- **Errors that pass:** while a batch creates classes and associations, results can carry `A class ... is damaged somehow` or `Failed to convert designtime model to a runtime model ... Transition has no target` from the half-built moment. They cleared once the batch finished; judge by the doctor run afterwards.

### One-to-one associations

`0..1`–`0..1` gave `Both ends of association ... are single and embedded`. On build 7.2.0.0, neither `SetTaggedValue('Embed','False')` nor `Eco.Embed` on one end cleared it. The fix used was to make one side `0..*` where the business allowed it. If the 1:1 must stay, set Embed in the Designer UI and read back the tag it writes.

### Class diagrams: several diagrams, readable boxes

- **Several diagrams:** `Diagram.Create` (set `Name`; it needs no package), then one `PlacedClass.Create` per class with `Diagram`, `Class`, `x`, `y`. A class can be on many diagrams. `RestoreAssociations()` on a diagram draws only the associations whose two classes are both placed on it. Split a large model by business area and repeat the hub classes on each diagram.
- **Colour and text size, every time:** a `PlacedClass` made through MCP has `Color = 0` (drawn transparent) and `Size = 0` (smaller text than boxes Designer places, which get `Size = 1`). Set both when placing: `p.Size:=1; p.Color:=-939524096 + 0xRRGGBB` (alpha `0xC8`). Use one colour per business area, the same on every diagram. Before reporting done, check that `PlacedClass.allinstances->select(p|p.Color=0)` is empty. Size 1 boxes need about 30% more spacing than size 0.
- **Self-associations** (such as `ReversedTransaction`/`Reversals` on one class) put both labels on the same box. Draw that line only on the diagram where it matters.
- **Removing lines:** delete only one `AssociationEndConnection` per association; its partner end is deleted with it. Deleting both in one `forEach` fails with `Cannot delete an object that is already deleted`. Select one end per association with `a.AssociationEnd=a.AssociationEnd.Association.AssociationEnd->first`.

## Evaluator response envelope

Evaluator results are nested JSON. The outer text object contains:

- `OCLOrActionExpression`
- `RawJson`, itself encoded as a JSON string

After parsing `RawJson`, inspect:

- `resultfromexpression`
- `expressionError`
- `createdobjects`
- `modelwideErrors`
- `context`

Do not rely only on the transport-level MCP success response; an expression can fail inside an otherwise successful tool call.
