# 0086. Export border

Date: 2026-12-05
Status: Accepted, extended by [0096](0096-print-sizes-and-margins.md) for print sizes and separate margins

## Context
Photos posted to Instagram from Lightroom have a white border made with Lightroom's Border options, always at Thickness 8. Posts exported from Proof should look the same (#498). Two Lightroom exports of the same 3:2 photo, at Thickness 8 and 25 with shape 1:1, and nine posts at Thickness 8 give the rule: each border on the photo's long edge is Thickness × 0.5% of that edge, the photo keeps its export size, and the shape decides how far the other two edges are filled out. At Thickness 8 the 2048-pixel photo has 81 pixels each side, so the width is rounded down. Lightroom's on-screen preview draws a thinner border than its export.

The border could be part of the edit, shown while editing and carried by Copy Settings, or an export option only.

## Decision
The border is an export option, `ExportBorder` in `ExportSettings`, so a remembered setting or a saved destination for Instagram carries it. The edit recipe doesn't change. Proof follows Lightroom's export, not its preview. The export Size applies to the photo, and the canvas grows around it. Lightroom's Original, no border, is a Border switch, so the Ratio menu lists only shapes and doesn't suggest that "Original" keeps the photo's shape with a border, which is Even. The export sheet shows the first photo inside the border while it is on. Even, not measured in Lightroom, puts the same Thickness border on all four sides. On the Mac the color can be any color; on iPad and iPhone it is White or Black.

## Consequences
Saved edits, Copy Settings and the canvas are untouched, and settings saved before the border read as no border. The border isn't seen until the export, and a photo can't keep a border of its own across exports with different settings.
