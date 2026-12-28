# Third-party notices

The original mtproxy-alpine repository is MIT-licensed (see [LICENSE](LICENSE)).
The patches and installer in this fork also contain code derived from third-party
projects whose own terms are reproduced below and in `LICENSES/`.

## Telegram Messenger MTProxy

- Project: https://github.com/TelegramMessenger/MTProxy
- Files: `patches/gcc15_connect_cast.patch`; the `jobs/jobs.h`,
  `common/server-functions.c` and `Makefile` hunks in
  `patches/randr_compat.patch`.
- Copyright: Telegram Messenger Inc. and the MTProxy contributors; see the
  copyright headers in the upstream source files.
- License: GNU General Public License, version 2 or (at your option) any later
  version (`GPL-2.0-or-later`), with the OpenSSL linking exception stated in the
  upstream source headers. Some upstream files (for example
  `jobs/jobs.h` / the MTProto-proxy library) are under the GNU Lesser General
  Public License, version 2.1 or later (`LGPL-2.1-or-later`).
- License texts: [LICENSES/GPL-2.0-or-later.txt](LICENSES/GPL-2.0-or-later.txt)
  and [LICENSES/LGPL-2.1-or-later.txt](LICENSES/LGPL-2.1-or-later.txt).

## GNU C Library compatibility code

- Project: https://www.gnu.org/software/libc/
- Files: the `common/randr_compat.c` and `common/randr_compat.h` additions in
  `patches/randr_compat.patch` (the `drand48_r()` / `lrand48_r()` /
  `mrand48_r()` / `srand48_r()` compatibility implementation).
- Copyright: Free Software Foundation, Inc. and the GNU C Library contributors.
- License: GNU Lesser General Public License, version 2.1 or later
  (`LGPL-2.1-or-later`).
- License text: [LICENSES/LGPL-2.1-or-later.txt](LICENSES/LGPL-2.1-or-later.txt).

The installer (install.sh / uninstall.sh) and documentation in this fork are
provided under the repository's MIT license.
