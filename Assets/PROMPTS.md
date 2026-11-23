# Photo plates for Vinyl

Vinyl ships with procedural placeholder art. To make it look like a photograph, generate
your own plates with any image model (Midjourney, Firefly, DALL·E, Imagen, Flux…), drop
them in, and line up the live layers in **Edit scene geometry…**.

## Where the files go

Menu bar → **Edit scene geometry…** → **Open Scene Folder** opens:

```
~/Library/Application Support/Vinyl/Scenes/<scene>/
    background.png         required: the whole room, 16:9 (ideally 5120×2880)
    foreground.png         optional: transparent, same size; tonearm / stand lip / anything over the record or sleeve
    lighting_overlay.png   optional: transparent, same size; multiplied over everything (window shadows, warm light)
    turntable_only.png     optional: transparent, same size; turntable + stand cut out, for Hide background
    scene.json             written by the calibration window
```

Scene folders: `listening-room`, `after-hours`, `turntable`. After adding or replacing files press
**Reload Files** in the calibration window. As soon as `background.png` exists the procedural
room and turntable are no longer drawn, so the photo must contain the turntable itself.

## How the layers stack

```
background.png → sleeve (album art) → turntable_only.png (hide mode only) → record (spins, label = album art)
→ stack sleeves (After Hours) → foreground.png → lighting_overlay.png → vignette + grain
```

The live record is drawn **over** the photo's platter, so the photo's own record disappears
under it. Anything that must sit on top of the record (the tonearm and headshell) has to be
in `foreground.png`.

## Tips for all prompts

- Ask for **no text, no logos, no brand names**, and an **empty** sleeve area/plain blank record label,
  so nothing fights with the live album art.
- Keep the important things inside the middle ~85% of the width: narrower screens crop the
  sides (the shaded area in the calibration window shows how much).
- Most generators output ~2K. Upscale to 5120×2880 (e.g. Pixelmator Pro “Super Resolution”,
  Topaz, or the generator's own upscaler). 3840×2160 is fine if that's what you have.
- Generate several and pick the one whose record is closest to a clean ellipse and whose
  sleeve stand faces the camera; the live layers can only follow simple geometry.

---

## Listening Room (daytime, 3/4 front view)

> photorealistic interior photograph, daytime, eye-level 3/4 front view of a walnut wooden desk
> against a warm off-white plaster wall, soft sunlight from a window off-screen left casting
> diagonal window-frame shadows across the wall and desk, a cream off-white vintage turntable
> with a darker wood base centered slightly right, black vinyl record on the platter with a
> plain blank label, silver tonearm resting on the record with a small orange cartridge,
> on the left an upright square blank cardboard album sleeve in a slim wooden record stand
> angled slightly toward camera, a framed vintage Japanese woodblock map print in a thin wood
> frame on the wall top right, calm minimal styling, natural light, 35mm lens, f/4, shallow
> depth of field, 16:9, no text, no logos, no people

Negative / avoid: text, lettering, logos, brand names, album art, people, clutter, fisheye.

## After Hours (night, same composition, warm amber)

> photorealistic interior photograph at night, eye-level 3/4 front view of a wooden desk against
> a warm plaster wall, cream vintage turntable centered with a black vinyl record with a plain
> blank label and a silver tonearm with an orange cartridge, empty wooden record stand on the
> left holding an upright blank glossy album sleeve, ribbed glass mushroom dome table lamp
> glowing on the right with soft bloom and warm light spill on the wall and desk, framed dark
> floral still-life painting on the wall top center-right with warm backlight glow around the
> frame, a small messy stack of three blank album sleeves lying flat and slightly fanned on the
> desk front right, warm amber ambience, dark corners, vignette, 35mm, shallow depth of field,
> 16:9, no text, no logos

Negative / avoid: text, logos, cool/blue light, people, overhead lighting, clutter.

## Turntable (top-down, overhead)

> photorealistic overhead flat-lay photograph shot directly from above, honey-colored warm wood
> table, strong diagonal bands of sunlight and shadow from window blinds across the entire frame,
> a turntable centered-right with a light brushed linen-texture plinth with rounded corners and a
> soft drop shadow, large black vinyl record as a perfect circle with a plain blank label,
> silver S-shaped tonearm on the right with a counterweight pivot top-right and the headshell
> resting on the record, brass and wood speed knob bottom-right, a small blank engraved metal
> badge bottom-left of the plinth, a blank square album sleeve partly tucked under the turntable
> on the left side at an angle, 16:9, no text, no logos

Negative / avoid: perspective/tilted camera, text, logos, people, extra objects on the table.

---

## Making the extra layers (optional, but they're what sells it)

Use any editor with subject selection: Pixelmator Pro, Photoshop, Affinity Photo, or macOS
Preview (**Tools → Instant Alpha**) / Photos (**right-click → Copy Subject**). Always export at
the **same size as background.png**, as PNG with transparency, with everything else empty.

**foreground.png**: copy `background.png`, erase everything except the tonearm + headshell
(and, in the room scenes, the front lip of the record stand that overlaps the sleeve's bottom
edge). Without it, the spinning record covers the tonearm.

**turntable_only.png**: for Hide background: keep only the turntable (plinth, platter, arm)
and the record stand, plus a soft shadow underneath (a black, blurred, ~40% opacity ellipse
on its own layer works). Everything else transparent.

**lighting_overlay.png**: lets the room's light fall on the album art. Easiest version: a new
transparent layer, paint the window/blind shadow shapes in a warm grey (≈ #8a7a6a) with a big
soft brush, and keep it mostly white or transparent elsewhere. It's **multiplied** over the
scene by default; set `"lightingBlend": "softLight"`, `"screen"` or `"normal"` in scene.json to
change that. You can also prompt an image model for the empty light pattern alone:

> photograph of soft diagonal window blind shadows falling on a plain white wall, high contrast,
> no objects, 16:9

## Lining it up

1. Menu bar → **Edit scene geometry…**, pick the scene.
2. Drag the **cyan** corners onto the sleeve's four corners in the photo.
3. Drag the **green** center onto the record's spindle, then the side dot to the record's
   edge (width) and the bottom dot to the near edge (height; this sets the perspective). The
   **mint** dot sets the label size.
4. After Hours: drag the **orange** quads onto the sleeves of the stack (drag inside a quad to move it).
5. Move the **yellow** focal point onto the turntable so it stays on screen on narrow or
   ultra-wide displays.
6. **Save** (⌘S). The desktop updates immediately. **Reset** goes back to the built-in geometry.
