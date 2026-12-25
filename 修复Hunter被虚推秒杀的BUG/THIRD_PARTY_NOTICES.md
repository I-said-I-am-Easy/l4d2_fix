# Third-Party Notices

This fix package is distributed under the repository's `GPL-3.0-or-later` license. See [LICENSE](LICENSE).

## SourceMod plugin components

SourceMod's license FAQ states that SourceMod plugin/extension derivative
works must be distributed under GPLv3, with a GPLv2 compatibility exception for
certain legacy derivative works:
https://sourcemod.net/license.php

The SourceMod plugins in this package are treated as GPLv3-compatible
derivative works. Dependencies such as SourceMod, MetaMod:Source, Left4DHooks,
DHooks and SDKHooks are not bundled with this package and remain under their
respective licenses.

## Original plugin code

The following plugins are original work by their authors and are covered by the
repository GPL license:

- `l4d2_virtual_shove_guard` — author: `DeepSeek | Easy`
- `l4d2_hunter_lunge_shove_fix` — author: `DeepSeek Harness` (reference implementation, not recommended for production)

`All_round_record` is mentioned only as an optional consumer of the
`l4d2_virtual_shove_guard_OnVirtualShoveAllowed` forward. It is not bundled in
this package and remains under its own license.

## Gamedata

- `l4d2_virtual_shove_guard` has no gamedata and does not use engine signatures.
- `（没必要使用）l4d2_hunter_lunge_shove_fix` includes
  `l4d2_hunter_lunge_shove_fix.txt` for `CTerrorPlayer::OnLungedInto`.
  In this bundle, **only the Linux signature was verified**. Windows signatures
  were not independently verified for this plugin and must not be treated as
  production-ready.

## Distribution checklist

1. Keep the repository's `LICENSE` and this package's notice with the software.
2. Keep original copyright and license notices in third-party files.
3. Provide the corresponding source for distributed `.smx` files.
4. Keep modification notices in modified source files.
5. Do not describe separate third-party components as having a different
   license than the one recorded above.
