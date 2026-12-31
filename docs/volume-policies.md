# Per-volume disconnection policy (0.1.7)
- With the optional drive module enabled, an independent native menu-bar icon appears only when mounted external or network volumes are available. It can be disabled in settings. Each actionable volume has a direct manual disconnect command; the operation unmounts only the selected volume, never forcibly or an entire physical device.
- Policy is individually Manual, system sleep, display sleep or both. Defaults for new volumes are manual. Explicit legacy selected/auto policy is migrated; no new automatic policy is inferred. Local verified auto-unmounted volumes may remount on wake if enabled; manual pending mounts have an explicit remount action. SMB shares reconnect through Finder and are never automatically reconnected.
- Local Disk Arbitration gate retains volume UUID and current IOMedia registry identity at listing and revalidates before operations. A Bootable ExFAT data partition may be managed only if separate from verified internal APFS startup physical stores and verified external whole parent; APFS/system/unknown roles remain protected.
- SMB only on macOS with public fd-based funmount: cached getfsstat metadata, exact user-owned direct mount root, stable SHA256 policy key (no raw address or password persisted), transient fsid and exact record including mount path. Password-bearing or ambiguous mount sources excluded. Before dispatch open root O_NOFOLLOW/O_DIRECTORY, fstatfs identity recheck and current mount snapshot, non-force funmount(fd,0). Never shell, sudo, force or fall back to pathname-only unmount. An unknown outcome blocks automatic retries until manually acknowledged. Network worker separate from local operation worker; no idle polling. Sleep deadline and wake/configuration epoch prevent a queued dispatch after wake; kernel requests already submitted cannot be cancelled.
- Synthetic fixtures are not real unmount evidence. The owner-side sanitized read-only probe detected one user-owned SMB mount and one eligible ExFAT flash after proving distinct internal startup stores. Actual media disconnection/authorization/busy refusal must be verified only on a disposable test mount or with explicit user approval; no actual owner disk was unmounted in development. 

### Compact status menu (0.1.8)

The native disk menu displays one short, actionable issue row instead of long
warning strings. Selecting it presents a separate native information alert
with the full failure/unknown notices (Disk Utility for local volumes, Finder
for network volumes). Closing that alert does not reconcile, retry, refresh,
or otherwise change a disk operation. Acknowledgment remains in the existing
settings controls. Long volume menu labels are narrowed before native layout;
if an actionable label was shortened, explicitly confirm the complete name
before dispatch. This is a presentation-only change; no automatic policy,
worker, unmount, remount, journal, or safety gate is modified.

The disposable hosted screenshot harness measures native menu font widths,
checks the derived AppKit menu and captures the production SwiftUI status
view and native alert in both languages with synthetic local and SMB volumes,
including simultaneous uncertain outcomes; no real disk is touched.
