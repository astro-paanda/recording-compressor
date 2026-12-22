# Shrnk's look

Shrnk belongs to the same family as Ricochet. Every value below is Ricochet 34's, read from its shipped stylesheet, unless it's under **Added for Shrnk**.
They're all in one place in the code: the `$styleXaml` block in `src/Shrnk.ps1`. The windows only use names from it, and `tools/check_xaml.py` fails the build if a window or the script writes its own color, text size, corner or font.

## Colors
| Name | Value | Used for |
|---|---|---|
| Bg | `#0F0F11` | window |
| Card | `#17171A` | groups, tiles, wells, plain buttons |
| Card2 | `#202024` | hover, picked tile, picked row |
| Card3 | `#2A2A2F` | raised: picked choice, bar's button, tracks |
| Line / Line2 / Line3 | white 6 / 9 / 14% | hairline / hover and wells / message edge |
| Text / Muted / Faint / Off | `#ECECF0` `#A1A1AA` `#8B8B94` `#55555C` | text, second line, labels, disabled |
| Accent, hover | `#4C8DFF`, `#2F74EE` | the one main action, picked, focus |
| AccentText | `#8FB6FF` | blue words on a dark tint |
| Ok / Bad / Warn | `#45D483` `#FF5C5C` `#F0B43C` | done / failed / needs attention |

## Type
Inter for everything, JetBrains Mono for numbers in a box. Title 14 semibold · headings and names 13 · controls 12 to 12.5 medium · notes 12 · small print 11.5.

## Shape
Corners: 12 surfaces, 8 controls, 6 inside a control, 4 marks. Borders are 1 px.
Space: 16 at the sides, 24 between sections, 12 inside one, 8 between tiles and from a label to its control.
Heights: header 56, bottom bar 52 (its buttons 36), tile 72, row 48, choice 30 in a 34 well, button 32, small button 28.

## States, the same on every control
Hover: one step lighter. Pressed: another step, and 98% size on buttons and tiles. Keyboard focus: 2 px accent ring. Disabled: `Off` text; the main button turns Card3 with Muted text.

## Icons
Ricochet's line icons: a 24 grid shown at 16 with a 1.5 px round line, drawn as shapes so they stay sharp at any scale.

## Added for Shrnk (Ricochet has nothing for these)
- Page column: at most 960 wide and centered. Settings go two across from 600 up, one across below.
- Card4 `#34343A`, hover on something that's already Card3; pressed accent `#2766D6`.
- Tooltip: Card3, Line3 edge, corner 8, text 12, wraps at 340.
- Message window: window color, title 14, text 12.5 Muted, buttons at the bottom right.
- Status pill: 11.5 semibold, corner 6, its color at 14%.
- Quality slider: 4 px track, 14 px handle.
- Minimum window 520 x 480, opens at 760 x 720 or smaller if the screen is.

## App icon
Ricochet's 100 grid: bar 32 x 4.5, strokes 11.5 with round ends, 3.75 between bar and stroke. The arrows end where Ricochet's do: 24.5 from the sides and 22.5 from the top and bottom, measured to the center of the round end.
