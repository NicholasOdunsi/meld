# Waly’s Bloom face

The [original study](https://github.com/NicholasOdunsi/meld/blob/738563eb/explorations/waly-faces/index.html) contains the SVG path, gradients and keyframes. The native [Bloom view](../../../apps/mac/Sources/Orion/Workspace/Waly/Bloom.swift) takes only an expression. Its preview in [WalyFigure.swift](../../../apps/mac/Sources/Orion/Workspace/Waly/WalyFigure.swift) shows the same face enlarged and attached to a control.

![Light preview of Bloom at two sizes](assets/bloom-light.png)

## Drawing and motion

Use a centered 100 × 100 view box. The six-lobed outline stays fixed in every state. Use the same luminous fill and dark features in both appearances. The radial gradient runs from white through Day Break Blue mixed with white to Electric Blue mixed with cyan and white. Keep the cheeks inside the outline.

At cursor size, use a 40-point square, eye radii of 4.3 and 5.7 design units, and a 3.5-unit mouth stroke. The face follows the pointer during voice input. During edits its center sits four points above the target’s upper-right corner. Keep it inside the workspace. Measure speech before placing it beside, above or below the target. When the tracked copy disappears or scrolls out of view, park Bloom in the top-left corner until it returns.

| Expression | Trigger | Repeating motion |
| --- | --- | --- |
| Idle | Opening the microphone | Glance every 5 s and blink every 3.7 s |
| Listening | Microphone ready | Open eyes and part lips over 1.4 s |
| Thinking | Planning or replanning | Look up and across, purse lips over 2.6 s |
| Working | Applying an edit or running a task | Scan across the target over 1.6 s |
| Pointing | Circling a target | Wink and grin over 1.8 s |
| Done | Successful result | Squint, smile and blush over 2.8 s |
| Asking | Question or approval | Raise a brow and tilt the features over 2.4 s |
| Error | Failed operation or missed speech | Lower eyes and quiver the mouth over 3 s |

With Reduce Motion enabled, hold the peak pose of each expression and update the position directly. Keep the native pointer hot spot unobstructed.

![Dark preview of Bloom at two sizes](assets/bloom-dark.png)
