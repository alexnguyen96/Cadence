# Notices

Cadence is licensed under the GNU Affero General Public License, version 3 only
(see `LICENSE`). It contains work by others, under these terms.

## Absorb: the page curl

`shaders/page_curl.frag` and `lib/reader/curl.dart` come from
[Absorb](https://github.com/pounat/absorb), copyright its authors, and are
licensed under the GNU General Public License, version 3 or later (see
`LICENSES/GPL-3.0.txt`). They were changed for Cadence in December 2026: pages are
painted by Cadence's own reader, the back of a page can carry the next one, and
pages turn around the middle of a spread. The two licences allow each other in
section 13 of both.

## q2-pocket: podcasts

`lib/podcasts/ads` and the start of `lib/podcasts/pocketcasts.dart` follow
[q2-pocket](https://github.com/group-a-study/q2-pocket), rewritten in Dart:

> MIT License
>
> Copyright (c) 2026 the q2-podcasts authors
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all
> copies or substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
> IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
> FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
> AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
> LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
> SOFTWARE.

## SponsorBlock: marked sponsors

Cadence asks [SponsorBlock](https://sponsor.ajay.app) which parts of an episode are
sponsors. Its data is licensed under
[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/). None of it is
in this repository.

## Pocket Casts: how its server talks

`lib/podcasts/pocketcasts.dart`, `account.dart` and `playlists.dart` were written
in Dart after reading [Pocket Casts for iOS](https://github.com/Automattic/pocket-casts-ios),
copyright Automattic, Inc., which is licensed under the
[Mozilla Public License 2.0](https://www.mozilla.org/MPL/2.0/). They contain none
of its files, but the names and numbers of the messages come from there.

## Fonts

Atkinson Hyperlegible Next, Bitter, EB Garamond, Libre Baskerville, Literata, Lora
and OpenDyslexic, by the authors named in `assets/reading/LICENSE.txt`, are in
`assets/reading` under the SIL Open Font License 1.1.

Source Serif 4 by Adobe and Inter by the Inter Project Authors are in
`assets/fonts`, under the SIL Open Font License 1.1 (see
`assets/fonts/LICENSE.txt`).

## Names

Books, Audiobookshelf, BookOrbit and Pocket Casts belong to their owners. None
of them made, checked or supports Cadence.
