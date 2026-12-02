# Third-party notices

Bots is MIT licensed (see `LICENSE`). It bundles or derives from the following work.

## OpenCode base prompts — MIT

`base_prompts.luau` vendors the prompt bases from
[anomalyco/opencode](https://github.com/anomalyco/opencode),
`packages/opencode/src/session/prompt/*.txt`, at commit
`9976269ab1accfc9f9dc98a4a688c516934de422`. OpenCode picks them by model, and this plugin only uses them when a
bot declares a base (`build` or `plan`).

```
MIT License

Copyright (c) 2025 opencode

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

The prompt strings in `base_prompts.luau` are a snapshot of those files at that commit, wrapped in a Luau table.
Bots does not re-fetch them. Keep this MIT text with every copy. Confirm the copyright line against that commit's
LICENSE before each release.

"OpenCode" and "OpenCode Rune" are names of their respective projects. This notice is attribution. It is not an
endorsement, and it does not grant any trademark right.

## Open Bot Avatar — MIT

The avatars, their rigs and the Luau motion/frame ports derive from
**Open Bot Avatar v0.5.2** by Dominik Scholz,
https://github.com/DominikScholz/open-bot-avatar (MIT). The full license text is in
`assets/avatars/LICENSE` and the exact derivation is listed in `assets/avatars/NOTICE.md`.

`assets/avatars/LICENSE` is a verbatim copy of the upstream MIT license (Copyright (c) 2026 Dominik Scholz) and must
not be edited. The rigs, `motion.luau` and `frame.luau` are modified ports from TypeScript to Luau. Ribbons and WebGL
materials were not ported. The SVG materials in `avatar.luau` are original to Bots and are covered only by the root
LICENSE.

## OpenCode Rune

The plugin runs on the OpenCode Rune host; no host code is bundled here. Its Luau API is used through the
`opencode.d.luau` types of the host contract.
