# 0083. Mac Edit toolbar

Date: 2026-12-04
Status: Accepted. Supersedes the Edit toolbar's filter button in 0033 and its star and flag buttons.

## Context
The Mac design review found about six groups in Edit's toolbar: back with the filter, filmstrip, History and Info buttons; the title; the stars; the flags; zoom; Crop, Spot Removal and Masks; and the inspector button. Apple's guidelines suggest at most three groups (#431). The inspector ran up under the toolbar, so macOS drew its part of the bar in the inspector's darker gray, with no dividing line and the inspector's divider cutting through it. The bar looked whole only while a toolbar item happened to cross the inspector's edge, as the stars once did.

## Decision
- **No rating in Edit's toolbar.** The owner tried stars and flags as one group and chose to drop them. In Edit, photos are rated with the Photo menu's Rating and Flag, their keys (0–5, P, U, X) and the right-click menu, which act on every selected photo.
- **No filter in Edit's toolbar.** Filtering is a browsing control. In Edit it is in View › Filter, which changes the same filter as Browse's toolbar button, so the filmstrip still follows it. This also stops the filter button from showing on the right in Browse and the left in Edit.
- **Leading group.** Back, History, Info and the filmstrip button share one capsule. History and Info open in the leading column.
- **One bar.** The inspector starts below the toolbar, so the bar has one gray and one dividing line across the window, with the inspector open or closed, in Edit. Browse's Info panel keeps the split bar, as before: AppKit reads the setting only when the item is added, and Browse's is added at launch, so setting it there would change the bar only after a visit to Edit. SwiftUI's `.inspector` has no setting for this; `InspectorBelowToolbar` in the Mac app sets `allowsFullHeightLayout` to false on the split view item AppKit makes for it, again whenever a split view in the window lays out, since the item is remade when the inspector's content changes. If a later macOS changes those objects, the helper finds nothing and the split bar returns.
- **Trailing groups.** Zoom, then Crop, Spot Removal and Masks, then the inspector button. Zoom is declared in the tools' group, but a menu takes its own glass, so it draws as a separate capsule.

## Consequences
- Rating while editing takes a key or a menu rather than one click on the toolbar.
- The toolbar no longer shows whether a filter is on while editing. The filmstrip's empty state still offers Clear Filter when nothing matches.
