# Kinetra Labs update channel

Minecraft 1.21.1 / NeoForge. Pinned client downloads are managed with Packwiz and AutoModpack.
The channel includes Create: Solarpunk 2.2.1 with Grow Lamps, Solar Plant Beds and greenhouses.
Create 6.0.10 and GeckoLib 4.9.3 are already included in the existing pack.

## Start updates

The updated [Modrinth Starter](https://github.com/Meowtroid/kinetra-pack/releases/download/starter-2026-12-03-pinned/Kinetra-Modrinth-Starter-Pinned.mrpack)
includes a Kinetra-specific AutoModpack build and the verified public server certificate pin.
Join kinetralabs.mine.gg once to establish the private download association. Subsequent launches
apply available server pack updates before loading the game. A game already running may require
a restart after changed mods. Download music and unmodded-client chat nags are disabled.
The files in [unresolved.txt](unresolved.txt) are still required where applicable in this starter.

For Prism, import the [complete Prism ZIP](https://github.com/Meowtroid/kinetra-pack/releases/download/kinetra-prism-2026-12-05/Kinetra-Prism-Startupdate.zip)
through Add Instance > Import. Select Java 21. The ZIP contains the full client mod set,
including Kinetra's patched and private client mods, plus the AutoModpack server pin.
The earlier Packwiz-only Prism starter omitted required client mods and is superseded.

## Kinetra-specific updater changes

Custom or patched mod JARs update without the public-source confirmation only for
kinetralabs.mine.gg:10022 when the stored certificate fingerprint matches the verified pin.
TLS validation, downloaded-file hashes and error handling are retained. Other servers,
unknown certificates and changed certificates keep AutoModpack's normal behavior.

AutoModpack is LGPL-3.0-or-later. Upstream is https://github.com/Skidamek/AutoModpack.
The bootstrap JAR includes the change notice and patch sources. Additional build and
verification source is in [updater-source](updater-source). No private client download tokens,
user saves or server credentials are distributed.
