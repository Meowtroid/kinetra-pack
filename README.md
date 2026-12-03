# Kinetra Labs update channel

Minecraft 1.21.1 with NeoForge. This repository distributes pinned download
metadata for an existing Kinetra Labs client. It contains no mod JARs, user
configuration, saves, or server credentials. The files listed in
[unresolved.txt](unresolved.txt) are still required where applicable. Keep
those files from your existing installation. This channel is not a standalone
fresh installation until their exact distributable sources are available.

## Automatic update when launching

In Prism Launcher, put the official
[packwiz bootstrap JAR](https://github.com/packwiz/packwiz-installer-bootstrap/releases/tag/v0.0.3)
in your instance's game folder (the folder containing `mods`), then set this
as the instance pre-launch command:

```text
"$INST_JAVA" -jar packwiz-installer-bootstrap.jar https://raw.githubusercontent.com/Meowtroid/kinetra-pack/main/pack.toml
```

Packwiz downloads the committed versions, verifies their hashes, and updates
the managed files before the game starts. It keeps unmanaged local mods.
Other launchers need an equivalent pre-launch hook or a user-run installer.
Downloading or importing an archive alone does not install such a hook.

The [Modrinth Starter with verified server pin](https://github.com/Meowtroid/kinetra-pack/releases/tag/starter-2026-12-03-pinned)
includes AutoModpack and the public certificate fingerprint for
`kinetralabs.mine.gg`. Use that hostname to get the optional download prompt
without manually entering the fingerprint. This starter still requires
the local mods listed above.
