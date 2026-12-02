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

## Open Bot Avatar — MIT

The avatars, their rigs and the Luau motion/frame ports derive from
**Open Bot Avatar v0.5.2** by Dominik Scholz,
https://github.com/DominikScholz/open-bot-avatar (MIT). The full license text is in
`assets/avatars/LICENSE` and the exact derivation is listed in `assets/avatars/NOTICE.md`.

## OpenCode Rune

The plugin runs on the OpenCode Rune host; no host code is bundled here. Its Luau API is used through the
`opencode.d.luau` types of the host contract.
