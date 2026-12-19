# Third-party notices

## Notchly

https://github.com/Notchly/Notchly (based on commit 256266b)

Cutout's island shape, hover animation values, music, battery, volume, brightness, Focus, network and agent alert code is copied or adapted from Notchly. Files that came from it say so in their header. The island state controller and layout code reuse its animation timings and sizes.

```
MIT License

Copyright (c) 2026 Notchly contributors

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

## mediaremote-adapter

https://github.com/ejbills/mediaremote-adapter, pulled in as a Swift package. Xcode downloads it on the first build. See that repository for its license.

## Open-Meteo

Weather and city search come from https://open-meteo.com. Their data requires attribution, which the Weather tab shows.

## libwebp

https://chromium.googlesource.com/webm/libwebp

Cutout writes WebP files with a small library (WebP/cutout_webp.c) built against the static libwebp when the app is built. libwebp is BSD-3-Clause, Copyright (c) 2010, Google Inc. All rights reserved.
