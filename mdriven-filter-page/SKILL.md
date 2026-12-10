---
name: mdriven-filter-page
description: Build an MDriven list or dashboard page with dropdown filters, date ranges, KPI cards, a results grid and Material icons, using ViewModel variables and pick-list columns through MCP. Use when a seeker's text search is not enough, when a page needs "ALL / value" dropdown filters, summary cards or icons on buttons, or when designing a main/landing list page.
---

# MDriven Filter Pages, Cards and Icons

A filter page is an ordinary unrooted ViewModel (`Span`), not a seeker. The filters are ViewModel variables, each dropdown is a column bound to its variable, and one result column applies every filter live. No Search button is needed. Read the sibling [evaluator skill](../mdriven-eval/SKILL.md) for transport and [layout skill](../mdriven-viewmodel-layout/SKILL.md) for container rules.

## When to use a filter page instead of seeker criteria

| Need | Use |
| --- | --- |
| Free text across fields | Seeker criteria (see [mdriven-seeker](../mdriven-seeker/SKILL.md)) or a `vSearch` variable |
| Fixed choices (state, grade), linked-object choice (point, type), date ranges, several conditions combined | Filter page |
| Totals that follow the filters (count, kg) | Filter page: reuse the same filter expression |

Do not add dropdowns for long lists that text search already handles well (farmers, agents).

## Inspect a working example first

If another model is available, copy its conventions. Find dropdown-bound variables:

```ocl
Column.allinstances->select(c|c.ColumnForPickList->notEmpty and c.Expression.startsWith('v'))
  ->collect(c|c.Span.Name+'/'+c.Name+' expr=['+c.Expression+'] pick='+c.ColumnForPickList.Name+'=['+c.ColumnForPickList.Expression+']')
SpanVariable.allinstances->select(v|v.Span.Name='<Page>')->collect(v|v.Name+':'+v.TypeName+' init=['+v.InitialValue+']')
```

## Build pattern (verified)

1. **Span:** `Span.Create`, `Name`, `Class` (the main result class), `RequiresRootObject := false`, `UsePlacingHints := true`. Model errors "Must have a class reference" right after creation clear once `Class` is set.
2. **Variables:** `SpanVariable.Create`, `Name`, `TypeName`, `InitialValue`, then `span.SpanVariables.Add(v)`.
   - `TypeName` values seen: `String`, `Boolean`, `Integer`, `DateTime`, `Collection(<Class>)`.
   - `InitialValue` is raw text without quotes, such as `ALL`.
3. **Dropdown:** two columns in the same container:
   - The visible column: `Expression := 'vState'`, `PresentationString := 'State'`, `ColumnForPickList := <list column>`.
   - The list column: `Expression := Sequence{'ALL','Draft','Confirmed'}`, or for object names `Sequence{'ALL'}->union(CollectionPoint.allinstances->orderBy(p|p.Name)->collect(p|p.Name))`.
   - String dropdowns over names are simplest and give an "ALL" entry. Object dropdowns need a pick-values nesting with a presentation column (see the layout skill's dropdown invariants).
4. **Date filters:** a `DateTime` variable bound to a column renders as a date field. Test with `vFrom.isNull or (d.DeliveryDate >= vFrom)`.
5. **Result grid:** a `Nesting` with `Class` and its own columns, plus a span column whose `Expression` returns the filtered collection and whose `ReferedNesting := <nesting>`. Put an action button in the nesting (`IsAction := true`, `ActionToExecute := <ClassAction to the details page>`).
6. **Combined filter:** each condition ignores "ALL" or empty:
   ```ocl
   X.allinstances->select(d|
     (vSearch.isNullOrEmpty or d.Ref.toLower.contains(vSearch.toLower))
     and ((vState='ALL') or vState.isNullOrEmpty or (d.State=vState))
     and ((vPoint='ALL') or vPoint.isNullOrEmpty or (d.CollectionPoint.Name=vPoint))
     and (vFrom.isNull or (d.DeliveryDate >= vFrom)) and (vTo.isNull or (d.DeliveryDate <= vTo)))
   ```
   Reuse the same expression for totals: `->size`, `->collect(d|d.WeightGrams)->sum / 1000.0`.
7. **Clear button:** an action column whose expression resets the variables: `vSearch:=''; vState:='ALL'; vFrom:=DateTime.nullValue`. Put it in the same Row as the filters and set `PCSelfAlign := #End` so it lines up with the input boxes, not their labels (see the [layout skill](../mdriven-viewmodel-layout/SKILL.md)). On a page mounted inside another page, give the filter columns and variables page-specific names (`StockFromDate`, `vStockFrom`). Clashing column names across mounted pages broke the host page.
8. **Nav entry:** a `GlobalAction` with `BringUpViewModel := <span>` and `Presentation`.
9. **Hide unrelated class actions:** a new page on a class picks up every `ClassAction` of that class in its action menu. Opt out the ones that do not belong with `OptOutActionInSpan.Create`, `o.AbstractAction := a`, `o.Span := span`. **This covers only the page's top level.** A nesting of the same class on that page (a list of orders, a grid of users) still offers the action, and shows `OptedIn: True` under that nesting in the markup export. Add `OptOutActionInNesting.Create` with `AbstractAction` and `Nesting` for each such nesting. To find them: `Nesting.allinstances->select(n|n.Span.notNull and (n.Class.Name='<Class>'))`. Verified on ecommerce v15, 2026-12-10: an admin-only order Details button showed up on the customer's My Account order list until its nesting was opted out.

Large data: `allinstances->select` filters in memory. For thousands of rows, wrap the query in `X.PSEval(<query>, <maxfetch>, <offset>, <dependon>)` so the database filters (wiki: Documentation:OCLOperators PSEval). Verified on ecommerce v15 (2026-12-10; temp page, same counts as the in-memory page for search, case and status):

```ocl
Delivery.PSEval(Delivery.allinstances->select(x|
    (x.Order.OrderNo.sqlLikeCaseInsensitive('%' + vSearch + '%')
     or x.Driver.Name.sqlLikeCaseInsensitive('%' + vSearch + '%'))
    and ((vState = 'ALL') or (x.State = vState)))
  ->orderDescending(x|x.Order.OrderDate), 500, 0, vSearch + vState + vRefresh.asString)
```

- Only the PS subset of OCL works inside: `vSearch.isNullOrEmpty` fails ("Attributes can not have members"). Drop it; an empty variable gives `LIKE '%%'`, which matches all. Comparing a variable with a constant (`vState = 'ALL'`) type-checks and works.
- Use `sqlLikeCaseInsensitive`, not `toLower.Contains`. The built-in Turnkey database is case-sensitive.
- Filter on persistent attributes only (`State`, not a derived `StateText`).
- PSEval does not follow data changes. The 4th argument ("dependon") reruns it; put every filter variable and a refresh counter there.
- `x.Driver.Name` in an `or` kept deliveries without a driver in the prototype (XML) run. On SQL Server the join could differ, so test there before relying on it.

## KPI cards

Cards are read-only columns (`ExpressionForReadOnly := 'true'`) with a card style class in `StyleRef`, placed in a wrapping Row (`Type := #Row`, `Wrap := true`). Return strings for formatted values: `(... / 1000.0).asString+' kg'`. Guard percentages: `if g=0 then '0%' else ((a*100) div g).asString+'%' endif`.

## Header with title, subtitle and primary button

Make the header container a Row with two child Columns: text (title, subtitle as `IsStatic := true` columns) and actions (the button). A container holds either columns or child containers, so move the existing title into the new text column first, then set the header's `Type := #Row`.

## Icons

Use the `Icon` and `IconPosition` tagged values (built-in Material Icons), for example `Icon=add` and `IconPosition=before` on the primary button. See the [icons skill](../mdriven-icons/SKILL.md) for names, patterns and pitfalls.

## Pitfalls observed

- `sortedBy(n|n)` is rejected ("may not define a loop variable"). Order objects before collecting: `->orderBy(p|p.Name)->collect(p|p.Name)`.
- `and`/`or` comparisons need parentheses.
- **Variables with the same name are one value across pages mounted in the same host.** With `vSearch` on Orders, Products, Deliveries, Customers, Categories and Users & roles, typing ORD-020 in one tab filled every other tab's search box and filtered those lists too (ecommerce v15 Admin Home, 2026-12-11). `vStatus` and `vPeriod` were shared the same way between Dashboard and Orders, and Dashboard and Stock. Give each page's variables page-specific names (`vOrderSearch`, `vDashStatus`, `vStockPeriod`), and rename in every column expression, read-only, visible and `StyleRef` of that page, including nested columns: select them with `c.SpanUniqueId.startsWith('<Page>.')` (nested columns have an empty `Span`). Change the expressions first, then the `SpanVariable.Name`. Check: the variable names of all mounted pages and the host are distinct (`->asSet->size` equals the count).
- Pages mounted together in one host page (tabs through `MountedViewModel`) must not reuse pick-list column names. In Turnkey, if the Dashboard and Orders tabs both have a `StatusList`, the later tabs render empty dropdowns, while each page works fine on its own. Give list columns page-specific names (`OrderStatusList`, `DeliveryDriverList`). Check: list the columns of all mounted pages and look for repeated names.
- Column metamodel names: the label is `PresentationString`, the style class is `StyleRef` (a String), and the container type is read through `TypePresentation`. Containers use `Parent`/`ChildContainers`, not `ParentContainer`.
- `Index` is the required default page. Do not replace or rename it unless asked. Make a main page by giving it a nav entry, and only auto-navigate from Index (a Period action) when the user wants that.
- Global actions that only run an expression are not listed in the nav bar. Only actions that bring up a ViewModel appear. Put one-off maintenance as a button on a page instead.

- **Give dropdown columns page-specific names when pages are mounted together.** If one host page (for example an admin home that mounts several pages through `MountedViewModel`) holds two pages whose dropdowns share column names (`PeriodList` with `PeriodFilter`), Turnkey's query planner fails when the host is opened through the server route `/Turnkey/WAct?actionref=<action>`. That route is taken by a menu click before the app has loaded, a new tab, or a middle-click. The error is `Cannot return null from an action method with a return type of 'Microsoft.AspNetCore.Mvc.ActionResult'`, and the log `%LOCALAPPDATA%\MDrivenTurnkeyCoreLocal\logs\TurnkeyServerLogRollingERRORS.txt` shows `"vCurrent_VM_Validations" is not a type name` with `ErrorContextInfo:<Host> Nesting:Show<Page>`. Normal in-app clicks work, and a reload "fixes" it, so it looks random. Prefix the names (`StockPeriodList`, `StockPeriodFilter`). To find clashes, compare column names of the mounted pages. To bisect, build temporary host pages that mount subsets, and open each through its `WAct` URL. Verified on ecommerce v15, 2026-12-10: the pair StockAdmin + AdminDashboard failed until Stock's columns were renamed.

## Verify

Read back the container tree (`ChildContainers` and their `Columns`), variables, pick-list links, `ReferedNesting` and tags, and confirm `modelErrorCount` is 0. Then save the model with the [save script](../mdriven-eval/SKILL.md#save-the-model-instead-of-asking-the-user-for-ctrls), refresh Turnkey and check each dropdown, the date fields, totals following the filters, icons, and the Open button. State anything not seen in the running app as unverified.
