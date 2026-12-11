---
name: mdriven-actions-navigation
description: Wire MDriven buttons, ClassActions and GlobalActions for save, cancel and navigation in Turnkey via MCP, and fix "you have unsaved changes" popups, empty records being saved, and actions that navigate to the wrong page. Use for entry/review/confirm flows, Cancel buttons, auto-numbering, and one-time data fixes from the UI.
---

# MDriven Actions, Saving and Navigation

Read the sibling [evaluator skill](../mdriven-eval/SKILL.md) for transport and [state machine skill](../mdriven-state-machine/SKILL.md) for lifecycle triggers. Findings below come from Turnkey prototype testing. Where the cause is inferred rather than documented, it is marked as observed.

## Button column options

A button is a `Column` with `IsAction := true`. It can run:

- **An expression:** action language in `Expression`, with `selfVM` available. Control its enabled state with `ExpressionForReadOnly` (see "Disabled buttons" below: on a button it works as an enable condition).
- **A linked action:** `ActionToExecute := <ClassAction or GlobalAction>`.

## Disabled buttons

On an action column, `ExpressionForReadOnly` is a **disable** condition: the button is disabled when it is true, the same sense as a data column.

- **Verified (Turnkey 7.2, ecommerce model) on page-level buttons:** `CurrentUser->notEmpty` gave an enabled button when logged out and a disabled one when logged in; `...->notEmpty` on a non-empty cart gave a disabled Place order.
- **A row condition in a nested button's `ExpressionForReadOnly` is not per row.** Its state is bound to one page-level flag (`VM_Status.<Nesting>_<Column>_Enabled`), so a condition such as `not self.InStock` does not disable individual rows and can look inverted (it disabled every row, and `self.InStock` enabled every row). In that property `self` is not the row.
- **Per-row button state works with a sibling `<Column>_ReadOnly` column.** Add a Boolean column to the same nesting, named exactly like the button plus `_ReadOnly`, whose `Expression` is the disable condition with `self` = the row. Leave the button's own `ExpressionForReadOnly` empty. **Verified (Turnkey 7.2, ecommerce Users & roles page, 2026-11-26)** by reading the DOM: on the selected user's role rows, `AddRole_ReadOnly = (vCurrent_UserRows->isEmpty) or (vCurrent_UserRows.UserRoles->exists(t|t.oclType.asString = self.TypeName))` gave Add disabled only on the role the user already had. The other models (Leave, the ecommerce vale edit) use the same pattern.
- **Still guard inside the action** as well, since the state is only display: `(<condition>).whentrue((<statements>))`.
- In row expressions `->includes(self)` was rejected ("does not evaluate to bool"); `->exists(r|r=self)` works.
- A periodic action (`ActionPeriodicityMillisec`) must have a disable condition or the model reports an error; it fires only while the condition is false.

Check the real state instead of guessing. The model evaluator cannot see runtime state, but headless Edge can render the running page:

```powershell
& "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" --headless=new --disable-gpu --user-data-dir="<temp dir>" --virtual-time-budget=20000 --dump-dom "http://localhost:<port>/App#/<ViewModel>/`$null`$"
```

Search the output for `<button ... title="<label>"` and look for `disabled="disabled"`. Turnkey only picks up model changes after the model is saved; the [save script](../mdriven-eval/SKILL.md#save-the-model-instead-of-asking-the-user-for-ctrls) saves and updates the running prototype, so re-check after that. Also read the prototype data file (`<Model>.PrototypeData.xml`) to confirm the data the condition depends on.

### Browser check script

For more than the DOM, use [`scripts/turnkey-check.ps1`](scripts/turnkey-check.ps1). It drives headless Edge over the DevTools protocol and, for each page, prints:
- console warnings and errors, and JavaScript exceptions
- failed requests and 4xx/5xx responses
- error text shown on the page

It also saves a screenshot per page (skip with `-NoShot`). It can log in first, click a button by its label, run JavaScript steps and print a probe value, and keep one logged-in browser open across runs.

```powershell
.\turnkey-check.ps1 -BaseUrl http://localhost:<port> -Pages AdminHome,ProductAdmin -User <email> -Pass <password>
.\turnkey-check.ps1 -Pages ProductAdmin -Click 'Add product' -Probe "document.querySelectorAll('[role=dialog]').length"
.\turnkey-check.ps1 -Pages Catalogue -Width 390 -Height 844      # phone width
```

**Keep checks fast and cheap (verified, ecommerce v15, 2026-12-09):**
1. **Check the logic through MCP first.** State machines, guards and visible expressions can be read with OCL in seconds. Use the browser only to confirm what the user sees.
2. **Use a session for more than one check.** `-Start` opens Edge and logs in once, and later runs reuse it until `-Stop`. Each check then took 4–11 s, against 30–40 s for a fresh browser and login. `-Here` runs steps on the page already open without navigating, for example a click and then a re-read.
3. **Read text, not screenshots.** Use `-NoShot` with the `tk` helpers from [`scripts/turnkey-helpers.js`](scripts/turnkey-helpers.js), which load into every page. Take a screenshot only when the layout itself is the question.
   After a model save, a session page still has the old CSS and model, because moving between pages does not reload. Run `-Here -StepWait 10 -Steps "location.reload()"` first, or `-Stop` and `-Start` again.
4. **Waits stop early.** `-Wait` and `-StepWait` are upper limits: the wait ends once the page has not changed for 1.5 s. Use `-FixedWait` to always wait the full time.

```powershell
.\turnkey-check.ps1 -Start -User <email> -Pass <password>          # once
.\turnkey-check.ps1 -Pages OrderAdmin -NoShot -Steps "tk.card('ORD-016')"
.\turnkey-check.ps1 -Here -NoShot -Steps "tk.click('Mark paid','ORD-016')","tk.card('ORD-016')"
.\turnkey-check.ps1 -Stop
```

| Helper | Returns |
| --- | --- |
| `tk.card(text[, chars])` | Text of the card or row around `text` (the nearest ancestor that also holds a button), plus its visible buttons |
| `tk.buttons([near])` | Visible button labels on the page or in one card. Icon names are left out, and disabled buttons are marked `(disabled)` |
| `tk.click(label[, near])` | Clicks a visible button by label (exact match first, then contains). If none matches, lists the buttons it found |
| `tk.fill(field, value)` | Sets an input found by label, placeholder or name, and fires input/change |
| `tk.dialog()` | Text and buttons of the open modal |
| `tk.has(text)`, `tk.text([chars, selector])`, `tk.state()` | Occurrence count, page text, and hash + title + any error text |

Buttons hidden with `ng-show` stay in the DOM. The helpers skip them (`offsetParent === null`), so the listed buttons are the ones the user sees. Turnkey icons render as `<span class="mi">name</span>` before `.tk-button__text`. A plain `innerText` match on a button sees "paymentsMark paid", which is why `-Click` now uses `tk.click`.

- **`-Pages`** takes a ViewModel name (opened as `App#/<Name>/$null$`), a path such as `Turnkey/WAct?actionref=<GlobalAction>`, or a full URL.
- **Port:** find the prototype's port with `Get-NetTCPConnection -State Listen`. The Turnkey process may be named `StreaminAppCoreWebApp`. The Designer's MCP port is a different one.
- **Login:** use test accounts for a local prototype only. Pass them as parameters, and never write them into the script, a skill or a commit.
- **Execution policy:** run it under the machine's policy. If unsigned scripts are blocked, ask the user rather than bypassing the policy.
- **Reading the output:**
  - `Server said LOSTCONTEXT. Reloading client.` on the first page after login or after a prototype restart is normal: the client reloads and the page then works.
  - An error that shows during that reload is not a model error until it repeats on a second load. Seen on ecommerce v13, 2026-12-04: `"vCurrent_VM_Validations" is not a type name` once, on the first open after a restart.
  - `<md-backdrop> may not work properly...` is printed whenever a modal opens.

**Observed:** when `ActionToExecute` is set, the column `Expression` did not run. Do not split one job between the two. Use either a self-contained expression or an action.

Useful `selfVM` operations include `Save`, `Navigate`, `ExecuteAction`, `CanExecuteAction`, `Refresh` and `DirtyList`. There is no `selfVM.Cancel`. The framework Cancel is a GlobalAction with `ExecuteFrameworkRuntimeAction := #Cancel`.

### Add and edit modals: use Turnkey's own footer Cancel and OK (verified, ecommerce v15, 2026-12-09)

- Turnkey puts OK and Cancel side by side in the modal footer (`.tk-modal__actions`). OK is always there. **Cancel appears only when the modal has an unsaved object change.** It asks "Are you sure you want to cancel changes?", closes the modal and undoes the change (verified: a typed edit was reverted).
- So an **Add** modal should open on a real new object: `ViewModelRootObjectExpression := 'Driver.Create'` (or `let d=Driver.Create in (d.IsActive:=true; d)`), `ViewModelExecuteExpressionAfterModalOk := 'selfVM.Save'`, and an OK-enable rule such as `not vCurrent_<ModalVM>.Name.isNullOrEmpty`. The footer then shows Cancel and OK from the moment it opens, and Cancel discards the new object. Reuse the same ViewModel for Edit (root `self` on a ClassAction); there Cancel appears after the first change.
- **Do not build an add modal on variables only** (root `SysSingleton`, object created in the after-OK expression). Variable changes are not unsaved changes, so the footer shows OK alone, and a hand-made Cancel button can only sit inside the form, not beside OK. This was tried and rejected by the user.
- When the form needs variables anyway (a dropdown of names, a quantity whose sign depends on the reason), still open on a new object and fill it at OK: the after-OK expression reads the modal root as `vModalResult_vCurrent_<ModalVM>` and the variables as `vModalResult_<variable>`.
- The unsaved new object shows as a blank row in lists behind the modal. Filter it out of the list expression (`->select(x|not x.Name.isNullOrEmpty)`).
- Check where Turnkey's own modals put their buttons, and copy a modal that already works in the model, before inventing a button.
- The browser `confirm` blocks the check script. Before clicking Cancel in a step, set `window.confirm = () => true` and click through `setTimeout`. Turnkey asks "Are you sure you want to cancel changes?" when Cancel is pressed in a modal after typing; without the override the next step hangs until the timeout.
- `tk.fill('Name', ...)` and `tk.click('Cancel')` search the whole page, so with a modal open they can hit the page's search box or the left-panel Cancel. Target the modal: `document.querySelector('md-dialog input')`, or the buttons inside `md-dialog`. A value typed into a page's search variable stays for the session, so clear it after the test.
- In a grid, a row button whose read-only rule uses `vCurrent_<Nesting>` stays disabled until the row is selected. Click a cell first when testing.

## Actions

- An `AbstractAction` either brings up a ViewModel (`BringUpViewModel`, `ViewModelRootObjectExpression`) or runs `ExecuteExpression`, not both.
- `ViewModelRootObjectExpression` is action language: `self.Confirm; self` works. **Observed:** with `SaveBeforeNavigate`, the save happened before the root expression, so its changes were left unsaved, causing popups later. Make changes before saving, in a button expression.
- A `ClassAction` (owner: `ClassToPerformActionOn`) has no `selfVM`.
- A root expression on an action whose target ViewModel has `RequiresRootObject = false` gives a Designer warning ("does not require a root object"). Do not use the root expression for side effects there.
- A new `ClassAction` appears in the action menu of every ViewModel of that class. Opt it out where it does not belong (`OptOutActionInSpan`), or the user sees duplicate Review/Confirm entries. Generated trigger actions (`<Class>_Trigger_<Method>`) behave the same.
- Only GlobalActions that bring up a ViewModel appear in the nav bar. Give them a `MenuGroup` to group them.

## Reliable patterns

| Goal | Button expression |
| --- | --- |
| Change, save, go on | `self.Confirm; selfVM.Save; selfVM.Navigate(self, Class.ViewModels.Details)` |
| Discard a new draft and leave | `self.IsNew.whentrue(self.delete); selfVM.Save; selfVM.Navigate(Class.nullValue, Class.ViewModels.List)` |
| Navigate to an unrooted page | `selfVM.Navigate(Class.nullValue, Class.ViewModels.Page)` |

- **Navigating to a just-created object:** **observed:** `selfVM.Save; selfVM.Navigate(self, ...)` on a brand-new object stayed on the current page, possibly because of the pre-save object id. For the first save of a new object, use a linked ClassAction with root `self` and `SaveBeforeNavigate := true`. Navigating to an already-saved object from an expression works.
- **The extra `selfVM.Save` in Discard:** deleting a new object leaves nothing to save, but the Save makes the server report a clean state before navigating. Without it the client still showed the unsaved-changes popup from earlier typing.

## Unsaved-changes popup

The popup's Cancel means "stay on this page". It does not discard. The popup appears when anything in the session is unsaved:

- **A new object counts as unsaved.** A GlobalAction with root `X.create` makes the page dirty immediately. Clean up abandoned empty ones before creating the next one:
  `X.allLoadedObjects->select(d|d.IsNew and <all user fields empty>)->forEach(d|d.delete); X.create`
- **`OnCreate` side effects dirty other objects.** Assigning a reference number in `OnCreate` also changes the Settings counter. Assign numbers at confirm time instead, guarded so they are assigned once: `self.Ref.isNullOrEmpty.whentrue(...)`.
- **Changes after a save** (see the root-expression note above) leave the session dirty for the next page.
- **`AutoSave` on a create action** saves empty records. Keep it false for entry pages.
- The sidebar Save/Cancel enabled state can lag one round trip. It may be off on first load even though a new object exists.

## Auto-numbering references

Store references (`String`), never derive them: a derived ref changes when the counter or prefix in Settings changes, and is slow to search. Assign once from a Settings counter:

```ocl
self.Ref.isNullOrEmpty.whentrue(let s = Settings.SO in (self.Ref := s.Prefix+'-'+s.Next.toString.pad(s.Size,'0'); s.Next := s.Next + 1))
```

An attribute has no read-only setting; `AttributeMode` is only stored, transient or derived. Make refs read-only on every page column (`ExpressionForReadOnly := 'true'`), including AutoForms, which may be overwritten when AutoForms are regenerated.

## Printing a document from a button (OpenDocument report)

Verified on ecommerce v15, 2026-12-11 (invoices), Turnkey Core local prototype. Wiki: [OpenDocument](https://wiki.mdriven.net/Documentation%3AOpenDocument), [report generator](https://wiki.mdriven.net/Training%3AMicrosoft_Office_and_OpenDocument_as_a_report_generator).

1. **Data ViewModel:** rooted on the object to print, `UsePlacingHints := false`. Columns `TemplateUrl` and `ReportFileName`, plus one column per value. A list is a nesting plus a column with `ReferedNesting`. Format in OCL: `'$' + x.toString('0.00')`, `d.formatDateTime('MMM d, yyyy')`.
2. **Template address:** `SysSingleton.oclSingleton.GetSystemUrl() + 'Content/<file>.odt'`, with the file in `<Model>_AssetsTK/Content/`. `GetSystemUrl` is an IsQuery method on SysSingleton tagged `Eco.ExternalLateBound`, and its result ends with '/'. Avoid hard-coded `localhost:<port>` URLs.
3. **Find the tag names:** start with a template holding only `%meta%`. The first print lists every tag, for example `%InvoiceNo%, ..., %%+Lines%, %Product%, %Qty%`.
4. **Repeating table row:** put `%%+<ListColumn>%` at the start of the first cell of the row to repeat, followed by that row's tags (`%%+Lines%%Product%`). The marker is removed, and the row repeats once per item.
5. **Button:** `self.opendocumentreportshow('<ReportVM>')`. To create the record first: `self.Invoices->isEmpty.whentrue(self.CreateInvoice); selfVM.Save; self.Invoices->first.opendocumentreportshow('InvoiceReport')`.
6. **What the browser gets:** Turnkey calls `window.open('/api/GetPendingReport?vmid=..&id=..')`, which returns the file as an attachment named by `ReportFileName`. To check it headless, override `window.open` in a step to `fetch` that URL and return the bytes as base64. Then unzip `content.xml`, or convert with `soffice --headless --convert-to pdf`, and read the filled values.
7. **Saving alone does not pick up template changes.** The local Turnkey serves a copy of the assets (`%LOCALAPPDATA%\MDrivenTurnkeyCoreLocal\Content`), refreshed only when the model changes. After editing only the template, it kept serving the old file. Make a model change and save, or copy the file there for a local test.
8. **Building an .odt without Office:** a zip with `mimetype` first and uncompressed (`application/vnd.oasis.opendocument.text`), then `content.xml`, `styles.xml` and `META-INF/manifest.xml`.
   - Give every text style an explicit `style:font-name`. With only the default paragraph style, the text rendered in a serif font.
   - Use `style:rel-width="100%"` with `table:align="margins"` so tables line up with right-aligned paragraphs.

## One-time data fixes

Prefer an in-app fix over editing prototype XML while the app runs, because the app overwrites hand edits on its next save. Add an action button on a page with the fix expression plus `selfVM.Save`, and a read-only expression that disables it when nothing is left to fix. Remove the button afterwards. If editing the XML, back it up, check for references to removed objects, and restart the prototype before saving in the app.

## Verify

After each change, read back the column expression, `ActionToExecute`, read-only expression and action save flags, and confirm `modelErrorCount` is 0. In the app, test these paths: open and leave without typing; type and Cancel; Review then Back; Confirm, then open a new entry (the popup must not appear); and check the saved data file for records without refs or empty records.
