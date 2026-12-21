# 0096. Print sizes and separate margins

Date: 2026-12-21
Status: Accepted (#595)

## Context
The export border (decision 0086) was made for Instagram posts: the same Thickness on the tight edges, the photo at its export size and the canvas grown around it. Prints ask for more. A 4×6 or 5×7 print has a fixed size, so a canvas that grows with the photo can't be sent to a lab as it is, and a print often has a wider margin on one side than the others.

## Decision
Two additions, both in `ExportSettings` and so in the remembered settings and saved destinations, never in the edit:

- Print. Size is Original, Long Edge or Print, and Print has a Paper menu, 4 × 6 in or 5 × 7 in, as the border has a Ratio menu, with room for more sizes. A paper is the whole print, not a shape of the border, so it belongs with the export's size, and it works with or without a border. The canvas is the paper at the export resolution, turned to the photo's orientation, and the photo is scaled to fit inside it, centered. A photo within 1% of the paper's shape fills it instead, trimmed evenly at two sides: cameras' 3:2 frames are a few pixels off 3:2, such as a Leica M11's 9504 × 6320, which otherwise left lines of white about 2 pixels wide on 4×6 paper. Any other photo isn't cropped. With the border on, the border's margins are the paper's margins, Thickness is 0.5% of the paper's long edge a step, and the Ratio menu is hidden, since the paper has its own shape. With it off, the photo fits the whole paper and any space left is white. This is the one place the canvas doesn't grow around the photo. The sheet shows the resolution, a preview of the paper to scale, and the paper, the photo and each margin in inches or centimeters.
- Separate margins. Equal margins stay the default, with Thickness on every side. With Separate Margins on, Top, Bottom, Left and Right each have their own value: a length in the export's unit for a print size or Print, kept in inches, and Thickness steps for a size in pixels, so posts keep Lightroom's rule. A side can be 0. With a shape, the fill that reaches it is added on top of the margins, split between the two sides that need it.

Both are on the Mac, iPad and iPhone alike. #595 kept them to the Mac, but a print from the phone needs the same choices.

Three things #595 described were left out. A paper in the Ratio menu, as first built, hid the Size control whenever one was chosen, which showed that a paper sets the export's size, not the border's shape; each paper as its own Size segment was tried next and read as inconsistent with the Ratio menu. An "Actual Size" view, drawing the paper at its physical size on the display, isn't needed with the measured preview. A caption under the photo, with the date, the place or text of one's own, was built and then removed as more than prints need; it needed a network lookup for the place and care that the place didn't leak through it with Remove Location on.

## Consequences
Settings saved before this read with equal margins and the size they had, and export as they did. A photo whose shape is more than 1% from the paper's leaves white, or the border's color, at two sides; one within 1% loses up to 1% of a side.
