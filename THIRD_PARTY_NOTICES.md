# Third-Party Notices

This repository is a collection of SourcePawn fix plugins for Left 4 Dead 2,
distributed under `GPL-3.0-or-later`. See [LICENSE](LICENSE).

## SourceMod plugin components

SourceMod's license FAQ states that SourceMod plugin/extension derivative
works must be distributed under GPLv3, with a GPLv2 compatibility exception for
certain legacy derivative works:
https://sourcemod.net/license.php

The SourceMod plugins in this repository are treated as GPLv3-compatible
derivative works. Dependencies such as SourceMod, MetaMod:Source, Left4DHooks,
DHooks and SDKHooks are not bundled with this repository and remain under their
respective licenses.

## Fix packages

Each fix package carries its own `THIRD_PARTY_NOTICES.md` describing its
original code, dependencies and gamedata status. Currently:

- [Hunter-Virtual-Shove-Fix](<Hunter-Virtual-Shove-Fix/THIRD_PARTY_NOTICES.md>)

Future fixes must keep their own license and third-party notices inside their
package directory and be listed here.

## Gamedata

Gamedata files, when present, are specific to their fix package and are
documented in that package's README and `THIRD_PARTY_NOTICES.md`. Engine
signatures may require separate verification on each platform and game build.

## Distribution checklist

1. Keep the repository's `LICENSE` and this notice with the software.
2. Keep each fix package's own license and third-party notices with that package.
3. Keep original copyright and license notices in third-party files.
4. Provide the corresponding source for distributed `.smx` files.
5. Keep modification notices in modified source files.
6. Do not describe separate third-party components as having a different
   license than the one recorded above.
