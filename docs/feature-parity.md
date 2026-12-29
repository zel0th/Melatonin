# Scope checklist · Amphetamine 6 / Jettison

This document tracks implementation, not verification. The screenshots supplied for design feedback are private and are not included. Native macOS 27 CI and disposable-media verification remain release gates.

| Area | Present implementation | Still to build or verify |
|---|---|---|
| Settings | Native resizable window with full-screen behavior, sidebar/search and grouped form | Native window/UI tests, back/forward navigation and search over all settings |
| Status menu | Compact vertical native menu, active timer and per-session options, last session when inactive, minute/hour presets, custom duration/end date, settings/about/help, optional collapsed disk actions | Native accessibility, keyboard, menu navigation and popover sizing tests, click behavior and additional session modes |
| General | Launch at login, start at launch / wake, opt-in strict local URL commands and separate start permission | Left/right click preferences, close status menu on action, reset options, accessibility |
| Sessions | Duration/defaults, time until a date or selected running app exits (exact launch instance), start or end, display and battery, thermal safeguards, Low Power Mode, user switch | Download completion, native integration of app lifetime, timer vs wall-clock handling during sleep, after-session actions, supported screen saver/lock behavior |
| Triggers | Ordered rule list, manual priority, timed pause, flat All/Any condition groups (legacy rules migrate), nine condition types including bounded expiring signal | Nested groups, import/export, per-trigger behavior, folder activity, input scripts, device/network/media/meeting criteria, remembered pause |
| Drive activity | One explicitly selected file read-only | Multiple chosen volumes/folders, per-drive session/always policy, opt-in safe heartbeat file; NAS and permission behavior |
| System | Display off, macOS settings | Supported lock/idle behavior, cursor utility with explicit opt-in, no security bypass |
| Hotkeys | Native global key registration | Fixed-duration presets, menu opening and conflict handling tests |
| Appearance | System appearance, selected SF Symbols, dim inactive and duration styles | Filled/outline variants, time font and emoji preferences |
| Notifications | Session start/end opt-in | Automatic vs manual sources, reminders and per-event settings, local sound options |
| Extensions | Independent MelatoninDisks module, disabled by default, configurable via Extensions; no arbitrary executable plug-in loading | User-chosen scripts, Shortcuts/AppIntents, supported closed-display options |
| Statistics | Actual history, clipped period metrics, source breakdown, calendar heatmap and session length histogram | Full UI/restart and long-range tests, trigger names and precise awake accounting |
| Jettison-like | Default per-volume Disk Arbitration, unique attached media identity, non-forced changes, unknown outcomes locked, phase-aware remount tickets | Real disposable two-volume/busy-drive tests, true whole-device eject only after every sibling is unmounted, supported SMB/network remount without credentials |

PowerProtect in the reference product is an optional privileged helper. Melatonin does not bypass macOS lid, lock, login, thermal, or security policies. Do not equate logical volume unmount to physical disk ejection. Reference: [Amphetamine 6 public feature list](https://github.com/x74353/Amphetamine/blob/main/README.md), [Jettison](https://www.stclairsoft.com/Jettison/).
