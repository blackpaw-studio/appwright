# Project screen "…" menu: design proposal

Code read at `5ca02ea`. Paths are relative to `host/Sources/UI/`.

## 1. What is in the menu today

12 actions: 10 always listed, plus 2 while the app runs. One extra grey text row appears when export is blocked.
There are no groups among the 10, so on an iPhone it is one unbroken list. **Nothing in it is destructive.**

| # | Label | SF Symbol | Action | Shown / disabled when | `ProjectView.swift` | Also reachable from |
|---|---|---|---|---|---|---|
| 1 | Show App | `iphone.gen3` | Brings the running app forward | Only while this project's app runs | :322 | Tapping the app on Home (`AppsHomeModel.swift:37`) |
| 2 | Run Again | `play.fill` | Builds and runs again | Only while the app runs; disabled if it can't build or the agent is working | :323 | Rebuild on the running app's capsule (`GuestPresentation.swift:280`); Stop, then Run in the toolbar |
| 3 | Add to Home Screen | `plus.app` | Opens a sheet | Always | :326 | Home context menu (`AppsHomeView.swift:152`) |
| 4 | Export IPA… (today "Export to \<Store\>…" if a store is detected) | `square.and.arrow.up` | Opens a sheet | Disabled with no installed build, while the agent works, or while the app runs | :327 | Home context menu (`AppsHomeView.swift:153`) |
| – | "Stop the app to export." / "Wait for the agent to finish to export." | none | None: plain text row | Export blocked by the app or the agent. **No reason is given when there is no build** | :329 | – |
| 5 | Network Access | `globe` | Opens a sheet: approved domains | Always | :330 | – |
| 6 | Notifications | `bell` | Opens a sheet: the app's scheduled notifications | Always | :331 | – |
| 7 | Notes | `note.text` | Opens a sheet: the agent's project notes | Always (read-only while the agent works) | :332 | – |
| 8 | Checkpoints | `clock.arrow.circlepath` | Opens a sheet: save or restore | Always (read-only while the agent works) | :333 | Partial overlap: Undo Agent Changes in the agent sheet's own "…" menu |
| 9 | Share Source… | `square.and.arrow.up.on.square` | Opens the share sheet | Always | :334 | Projects list context menu (`ProjectListView.swift:255`) |
| 10 | Packages | `shippingbox` | Opens a sheet | Only where the agent can add packages | :337 | – |
| 11 | Build Settings | `slider.horizontal.3` | Opens a sheet | Always (read-only while the agent works) | :338 | – |
| 12 | Build Status | `gauge.with.dots.needle.50percent` | Opens a sheet: timings, memory, build log **for every project** | Always | :339 | Settings > Developer (`Settings/DeveloperView.swift:16`), hidden in release builds until unlocked |

### What makes it feel cluttered

1. **Three kinds of thing share one list**: actions (run, export, share), things you look back at (checkpoints, notes), and configuration (packages, network, build settings).
2. **Related items are apart.** Export is 4th and Share Source 9th, with near-identical icons. Packages and Build Settings sit well below Network Access.
3. **The order doesn't follow use.** Export, a milestone action, is above Checkpoints.
4. **The disabled reason is a separate row**, so it reads as a 13th item.
5. **It no longer fits while the app runs.** On an iPhone 17 Pro the last item, Build Status, is cut off and needs a scroll, even in a project without Packages (`current-menu-running.png`).
6. **Build Status isn't about this project.** It is a diagnostic covering all of them.

## 2. Options

The iPhone toolbar already holds Back, the title, "…", Preview (where available), Agent and Run/Stop. None of the options adds a button:
Run and Agent, the primary actions, are already there, and the title would be the one to shrink.

### Option A: group what is there

```
Show App                       (while running)
Run Again                      (while running)
---
Checkpoints
Notes
---
Add to Home Screen
Export IPA…                    subtitle: the reason, when blocked
Share Source…
---
Packages
Network Access
Notifications
Build Settings
```

Build Status leaves the menu and stays in Settings > Developer.

- **For:** smallest change, every destination stays two taps away, nothing to relearn.
- **Against:** still 9 items at rest and 11 while running. The next per-project setting makes it longer again.

### Option B: actions in the menu, configuration in one Project Settings sheet (recommended)

```
Menu                                       Project Settings (sheet)
----                                       ------------------------
Show App               (while running)     Packages              2
Run Again              (while running)     Build Settings        iOS 27.2
---                                        ---
Checkpoints                                Network Access        3
Notes                                      Notifications         None
---
Add to Home Screen
Export IPA…            subtitle: reason
Share Source…
---
Project Settings
```

Build Status leaves the menu and stays in Settings > Developer, as in Option A.

- **For:** 6 items at rest, 8 while running. The menu becomes verbs plus two records you reopen often. Each settings row shows its current value, so a glance often replaces a visit. New per-project settings get a home that isn't the menu.
- **Against:** Packages, Network Access, Notifications and Build Settings take one more tap.

### Option C: split between a title menu and "…"

```
Title menu (tap "Weather Card ⌄")          "…" menu
---------------------------------          --------
Rename…                                    Show App, Run Again   (while running)
---                                        ---
Add to Home Screen                         Checkpoints
Export IPA…                                Notes
Share Source…                              ---
                                           Packages
                                           Network Access
                                           Notifications
                                           Build Settings
```

- **For:** the HIG describes a document menu beside the title for commands on the whole document, such as Rename and Export. It also gives the project screen a Rename, which it lacks today.
- **Against:** the title is the live build status, so a tap there would more naturally mean "show the build". The chevron takes width from a title that already competes with up to four buttons. "…" still has 6 items at rest, and people have to learn which menu holds what. Rename is new scope.

### Considered and dropped

- **A Share submenu** (Export IPA…, Share Source…): the HIG says to use submenus sparingly, and suggests one when a term repeats in more than two items. This would hide two items, and the export reason with them.
- **An icon row across the top** (the HIG's medium layout): meant for three actions people often want. Export and sharing are occasional.
- **A Delete Project item**: it isn't in this menu today and belongs in the Projects list, where it already is.

## 3. Recommendation: Option B

It is the only option that fixes the cause, which is configuration listed among actions. A only tidies the list, and C
spreads it over two places. The cost is one extra tap on four screens that people set up once and rarely reopen.
That is a judgement: the app has no usage data to confirm it.

How it maps to the HIG:

| HIG guidance | In Option B |
|---|---|
| "Be mindful of menu length" | 10 items become 6 |
| "Consider grouping logically related items" | Four groups with separators |
| "Prefer listing important or frequently used menu items first" | Running-app actions, then Checkpoints and Notes |
| "Represent common actions consistently" | Share Source… takes the standard share icon, `square.and.arrow.up`. Export IPA… gets `arrow.up.doc` |
| "Show people when a menu item is unavailable" | Export stays visible and dimmed, with the reason as its subtitle |
| Destructive items last, in red | None in this menu. Clear Notes, Remove All and removing a package stay inside their own screens, behind confirmations |

Sources: Apple HIG, [Menus](https://developer.apple.com/design/human-interface-guidelines/menus),
[Pull-down buttons](https://developer.apple.com/design/human-interface-guidelines/pull-down-buttons),
[Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars).

### If it goes ahead

- Change the two icons in the Home and Projects context menus too, so each action looks the same everywhere.
- Give Export a reason when there is no build yet, for example "Run the app first." Today it is dimmed with no explanation.
- The sheet's close handler should mark the source changed only if something did. The prototype always does, as Build Settings does today.
- It overlaps the parallel Export label change on one line (`ProjectView.swift:327`). Merge that first.
- The empty Network Access screen puts its footer tight above the "No Domains" message at half height. That is today's layout, not something this change causes, but it is worth fixing on the way.

### One thing to decide

Settings > Developer is hidden in release builds until the version row is tapped seven times. Taking Build Status out of
the menu therefore hides it from most users. I recommend that: it shows timings, memory and a log for all projects, and
the title already says whether the build succeeded. If you want it public, put it in the app's Settings, not here.

## 4. Screenshots

Real SwiftUI on an iPhone 17 Pro simulator, iOS 27.2, opened by a UI test. The prototype is on `spike/project-menu`.

| File | Shows |
|---|---|
| `before-after.png` | Current and proposed side by side: at rest, then while the app runs |
| `current-menu.png`, `current-menu-running.png` | The menu today |
| `proposed-menu.png`, `proposed-menu-running.png` | Option B |
| `proposed-project-settings.png` | The Project Settings sheet |
| `proposed-settings-screens.png` | The four screens pushed from it |
| `proposed-dark.png` | Option B in dark mode |

The running-app captures use a demo project that doesn't offer Packages, so today's menu would be one row longer with it.

**Checked against the HIG:** separators between every group, one icon style throughout, title-style capitals, an
ellipsis only where more input follows, the blocked reason attached to its item, no scrolling in either state, Close on
the sheet's root and Back on its pushed screens, and readable in light and dark.

**Not checked:** iPad, large accessibility text sizes, VoiceOver, and a physical device.

![Before and after](before-after.png)

![Project Settings](proposed-project-settings.png)


## Decision (2026-12-16)

Evan chose option B and kept **Build Status** in the menu (last, beside Project Settings) instead of moving it to Settings > Developer as proposed.
