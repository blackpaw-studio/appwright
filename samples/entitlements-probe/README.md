# Entitlements probes (#7)

Two projects that show which entitlements an exported app keeps once SideStore, AltStore or Feather has signed it. They share
`Shared/` and differ only in `App.entitlements`:

- **Probe A**: an App Group and Game Center.
- **Probe B**: the same plus HealthKit, which a signer is expected to drop.

They are separate because a key the signer can't grant may block the whole install.

`scripts/make-entitlements-probes.sh` writes `Probe A-source.zip` and `Probe B-source.zip` to
`work/dist/entitlements-probe/`, in Appwright's Share Source format. Import one, run it once, export it, sign and install it, and
read the screen. "Launches counted" must rise each time the installed app is reopened: the count lives in the first App Group
container that opens. Both probes ask for the same group, so with one signer they may share a count.

Only an exported app installed on a device proves anything. A run inside Appwright has Appwright's entitlements, and the simulator
opens any group's container whether or not the app is entitled to it.
