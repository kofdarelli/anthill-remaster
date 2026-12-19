# HD art fixes (review of 2026-12-19)

Every HD picture was measured frame by frame and glyph by glyph (`python tools/hd/review.py`, 1708 units in 98
pictures) and looked at (contact sheets, original | HD, `build/hd_review/sheets/`; zoomed crops of the flagged ones).
What was wrong and what fixed it is below; the rules themselves are in `settings.json` (applied by `upscale.py` on
every run). Before / after crops: `build/hd_review/fixes/<picture>_<x>_<y>.png` (original nearest | before | after),
the 20 worst before: `build/hd_review/fixes/worst20_before_after.png`. The pictures are made from the game's files,
so they stay in `build/` (not in git), like `assets_hd/`; every fix is a rule that remakes them from the original.

Fixes were tried lightest first: settings (models, hold), dither smoothing before the models, a clamp, a colour match,
then a clean resample of the original. No hand-painted pixels were needed; `edit()` in `upscale.py` (resample a rect,
clear dust under an alpha) is there for any later one.

Counts: 1708 units checked, 1043 flagged before (score sum 5275), 333 after (631), most of the rest looked at and
left as below.

| asset | problem | fix | before / after |
|---|---|---|---|
| all pictures with transparency (fonts, sprites, menus, panel) | The line model draws an opaque black line where light art meets its soft, half-transparent dark shadow: every white letter of the 4 white fonts (worst on `-`, `=`, `|`, `:`, `1`), the silver star, legs, shells, the panel's outer edge. 920 units flagged (`dark_out`). | `clamp: 6`: each pixel laid over black and over white must stay within what the original shows within one pixel laid over the same (+6); alpha and colour are solved back from the two, then held to the original again (4 rounds). Black lines become the original's grey shadow; halos go too. | `Fonts_white_small_bold_37_191.png` (`=`), `Fonts_white_small_382_159.png` (`-`), `Fonts_white_small_351_136.png` (`u`), `Fonts_white_menu_medium_285_119.png`, `Sprites_ingame_0[8888]_0_136.png` (leg), `Sprites_ingame_0[4444]_1074_1726.png` |
| every frame | Small frames came out tinted or more saturated (white `-` yellowish, shift up to 12.5; yellow icons +6 to +10 saturation). | `colour: true`: each frame's mean colour (solid pixels, shrunk) moved back to the original's. | `Menus_menus__sym_475[4444]_0_0.png`, `Fonts_white_small_bold_282_191.png` |
| `Backdrops/dirt01-04` | The 4-bit ordered dither (blurred by WebP) stayed as a grainy 2- and 4-pixel checker in flat dark ground (checker 2.0 to 4.1, as strong as the original's). | `dedither: 24`: a bilateral filter (1.5 px, colour reach 24) smooths the dither before the models; the HD is held to the smoothed original. Checker 1.0 to 2.5. | `Backdrops_dirt01_0_0.png` ... `Backdrops_dirt04_0_0.png` |
| `Levels/levels_0[4444]`, 21 textured frames (rocks, moss, dirt, bark, spotted dry leaves) | Dither turned into worm-like squiggles by the line model (checker up to 5.9, above the original's 2.0). | `dedither: 28` for the whole sheet; `models: texture` for those 21 frames. Smooth art (flowers, clover, palm, grass) keeps both models. | `Levels_levels_0[4444]_296_1552.png`, `_1022_468.png`, `_0_1004.png` |
| `Textures/menubg[4444]` (panel middle) | Dither grain. | `dedither: 28`, `models: texture`, `room: 20`. | `Textures_menubg[4444]_0_0.png` |
| `Textures/menubg_*` (8 border pieces) | An inked dark rim along the outer edge and white squiggles where cream specks sit in the red, still there after dither smoothing and the clamp. | `resample: true`: clean bicubic of the original, lightly sharpened without halos, held to it. | `Textures_menubg_t_right[4444]_0_0.png`, `Textures_menubg_b_left[4444]_0_0.png` |
| `Sprites/ingame_0[4444]` dirt mounds and holes (220,1020; 412,10; 710,10; 1368,166) | Dither turned into worm texture. | `dedither: 28`, `models: texture`. | `Sprites_ingame_0[4444]_1368_166.png`, `_710_10.png` |
| flat yellow icons: `menus_$sym_113/115/293/295/472/475`, `loader_$sym_21`, game sheet 0,0 (bar), 1658,1396 (cross), 1420,1636 (tick), 1520,1550, 1584,1474, 1710,1468 (arrows) | The dither came out as a diagonal tick pattern inside the yellow, and the yellow more saturated. | `dedither: 20` (+ the colour match). | `Menus_menus__sym_475[4444]_0_0.png`, `Menus_menus__sym_293[4444]_0_0.png` |
| `Menus/menus_$sym_268[4444]` (silver star, 30 x 30) | The models drew a black bevel line along its top edges; the clamp could not remove it (dark grey is nearby in the original). | `resample: true`. | `Menus_menus__sym_268[4444]_0_0.png` |

## Looked at and left as they are

- **Map fonts (`map_*`), thin glyphs** (`|`, `l`, `-`, `_`, brackets; 2 to 5 px wide): still flagged `dark_out`. Looked
  at zoomed: crisp cream bars with clean edges; the flag comes from a sharp edge falling between two original pixels
  (a plain bicubic enlargement scores the same). Not a fault.
- **Flat round buttons** (`menus_$sym_367`, `_272`) flagged `grid`: their edges sit on the original pixel grid because
  the shapes do; nothing to see.
- **Gradients with dither** (`ingame` 1466,322 and other shiny shells, `checker` 1.5 to 2.5): smooth in the HD
  picture at 1:1; the measure counts the shading. Kept the models' answer, which is crisper.
- **Aphids** (`ingame` 1468,1694 and the other 41 x 32 frames): measured colour change under 1.2 per channel (a touch
  yellower, not paler); the HD body is soft like the original. Kept.
- **White fonts a little brighter**: after the clamp, 83 glyphs of `white_small` / `white_small_bold` (a few of the
  menu fonts) are 4 to 6 levels brighter than the original once shrunk (the grey bevel where the black line was is
  lighter). Legible and clean at 1:1; a candidate for a later tuning of the clamp for those two fonts.
- **Ground a little painterly**: the dither smoothing makes the backdrops and textured level frames softer; at full
  view (`build/hd_review/sides/title_hd_old_vs_new_crop.png`) it reads as calmer ground. The checker is about halved.
- **Panel bottom step every tile**: in the original tile too (not seamless); not changed.
- `ingame` 1650,548: a grey square in the beetle is in the original frame as well.
