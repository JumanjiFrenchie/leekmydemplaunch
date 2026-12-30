# leekmydemplaunch

Experimental, source-only macOS runtime research. Pew pew.

## Scope

This repository is for license-compatible macOS compatibility and graphics/runtime experiments. It does not contain game files, console dumps, keys, signed executables, or bypass tooling.

## Current status

- WinMac v0.1.20 presents a 60 FPS frame loop on Apple Silicon with zero reported Metal errors, but the tested title produced drawn=0 and dispatched=0.
- VIvid encodes shader/pipeline work after Apple Metal Shader Converter installation, but the tested run reports mesh_drawn=0.
- No playable build is claimed.

## Planned work

1. Keep upstream projects and NAS source files untouched.
2. Audit public APIs and GPLv3 obligations.
3. Build a separate experimental integration branch with attribution.
4. Test only against legally obtained files without distributing them.
5. Publish reproducible logs and limitations.

## Licensing

Any integration must remain GPLv3-compatible and preserve upstream notices. No game content is included.


## GoldenGate launcher source

The repository includes a SwiftUI launcher and its Swift package tests.
The launcher manages local profiles and integrates separately installed
compatibility runtimes. It does not bundle runtime binaries or game content.

On macOS with Swift 5.9 or newer:

```sh
swift test
swift run GoldenGateApp
```

The optional frame telemetry view reads WinMac log summaries. Missing metrics
remain unknown. A displayed frame rate does not establish correct rendering
or playable gameplay.

The source snapshot was previously compiled and tested locally. The full
interactive game test remains unverified. This repository does not include
upstream runtime implementations or a completed multi-backend integration.
