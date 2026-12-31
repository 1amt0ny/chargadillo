# Credits and licenses

Copyright (C) 2026 1amt0ny.

Chargadillo is free software under the GNU General Public License, version 2 only (`GPL-2.0-only`). It comes with
no warranty. The full text is in [LICENSE](LICENSE). If you pass the app on, you must also offer its source under the
same license.

## batt

Setting a limit below 80% on macOS 27 relies on code from [batt](https://github.com/charlie0129/batt) by charlie0129
and contributors, licensed under GPL-2.0.

| File here | Origin in batt | Changes |
|---|---|---|
| `third_party/batt/powerui.h`, `third_party/batt/powerui.m` | `pkg/powerui/`, same file names | None |
| `apply_target` and `registered_limit` in `helper/main.m` | `pkg/powerui/powerui.go` and `pkg/powerui/registration.go` | Rewritten from Go in Objective-C and shortened, December 2026 |

The batt commit these came from is in `third_party/batt/COMMIT`.

batt's source credits [Ampere](https://github.com/az-code-lab/ampere) (MIT license, AZ Code Lab) for documenting how
macOS stores the limit. No files from Ampere are included here.

## Artwork

The app icon in `icon/` and the drawings in `app/Armadillo.swift`, `app/LimitSlider.swift` and `app/PowerFlow.swift` were
made for this project and are under the same license as the code. The small bolt, pause and thermometer marks in the menu
bar are Apple's SF Symbols, which macOS supplies while the app runs.

## Names

Chargadillo is not affiliated with Apple, batt, Ampere or AlDente.
