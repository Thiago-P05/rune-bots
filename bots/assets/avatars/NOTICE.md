# Open Bot Avatar — attribution

The avatars of this plugin are **Open Bot Avatar v0.5.2** by Dominik Scholz:
https://github.com/DominikScholz/open-bot-avatar

License: MIT. The full license text is in `LICENSE` beside this notice.

What is derived from it:

- `oba_rig_<id>.luau` and `oba_rigs.luau`: the volume of each avatar (slices, eye planes, gaze range), derived from
  the library's own `preparedVolume` (depth 6). The generator used during development is not part of this repository.
- `motion.luau`: a Luau port of the library's pose model (`motion.ts`, `marks.ts`), checked against the library during
  development for idle, thinking, working, waiting, blocked and done states.
- `frame.luau`: a Luau port of the frame assembly (`render.ts` slice projection, eye placement, mark placement from
  `effects.ts`, eye shapes from `eyes.ts`), checked against `renderAvatarSvg` for idle, happy, waiting, working and
  done poses.
- Not ported: the ribbons that circle a working or finished bot, and the library's WebGL materials. The materials in
  `avatar.luau` (flat, solid, glass, fuzzy, metal) are this plugin's own SVG approximations.
