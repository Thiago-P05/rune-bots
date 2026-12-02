# Contributing

Bots is licensed under the MIT License in `LICENSE`. By submitting a contribution you agree that it may be distributed
under that license, and that you have the rights needed to submit it.

## Changes

- Keep the diff small.
- Luau files use `--!strict`.
- Add every user-facing string to both `bots/locales/en.json` and `bots/locales/es.json`.
- There is no automated UI test. Load the plugin and look at the app.
- Do not commit credentials, session ids, real memory files, or personal absolute paths.
- Do not edit `bots/assets/avatars/LICENSE` or the vendored MIT text in `bots/THIRD_PARTY_NOTICES.md`.
- If you resync `bots/base_prompts.luau`, update the commit hash in that file and in `bots/THIRD_PARTY_NOTICES.md` in
  the same change. Record whether the prompt strings stayed unmodified.

## Reports

Use the issue templates for bugs and features. Report vulnerabilities through GitHub Security Advisories, as described
in `SECURITY.md`.
