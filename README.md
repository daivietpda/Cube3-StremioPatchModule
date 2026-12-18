# Fire TV Cube 3 Stremio DV FEL

**Dolby Vision profile 7 FEL in Stremio's built-in ExoPlayer on Fire TV Cube 3rd Gen (`gazelle`, Android 9 / FireOS 7) and Codec2 Amlogic boxes.** This is a Magisk module with a Zygisk library. It loads only into `com.stremio.one` and makes Stremio's built-in ExoPlayer feed the Dolby Vision enhancement layer through `libdvfelplay.so` and `dvfel.ko`, so UHD Blu-ray FEL remuxes play with the base layer and enhancement layer composed.

No LSPosed is needed, and nothing in Stremio's APK is changed. Turn the module off or remove it and Stremio is stock again.

Adapted from [kushmint](https://www.reddit.com/user/kushmint/)'s [ONN4k-StremioPatchModule](https://github.com/kushmint/ONN4k-StremioPatchModule) (`onn_stremio_fel`), using the Fire TV Cube 3 `dvfel.ko` kernel interface and `libdvfelplay` work from [signde/firetv-passthrough](https://github.com/signde/firetv-passthrough), adding OpenMAX (`OMX.amlogic.*`) support alongside Codec2 (`c2.amlogic.*`), Android 9 `native_setup` 3-arg ABI probing, `video/hevc` P7/P8 fallback upgrade with rollback protection, and `code_cache` library loading fallback for FireOS SELinux policies.

## What you need

| | |
|---|---|
| **Box** | Fire TV Cube 3rd Gen (`gazelle`, Android 9 API 28, FireOS 7) rooted with Magisk, **Zygisk on** (also supports Android 10+ `c2.amlogic.*` devices) |
| **Kernel module** | `dvfel.ko` active on `/dev/dvfel` (Tesseract VP / `firetv_passthrough` or `onn_dvfel`) |
| **App** | Stremio (`com.stremio.one`), using its built-in ExoPlayer |

## Install

1. **Root and Zygisk.** Root the device with Magisk, enable **Zygisk** in Magisk Settings, and reboot.
2. **Kernel module.** Ensure `dvfel.ko` is loaded and `/dev/dvfel` is accessible. Without it, P7 FEL streams fall back to Profile 8.1 conversion (`DVFP_MODE_CONVERT`, base layer only).
3. **This module.** Build or download `cube3-stremio-fel-<version>.zip`, then install via Magisk or `adb`:
   ```sh
   adb connect <box-ip>:5555
   adb push dist/cube3-stremio-fel-<version>.zip /data/local/tmp/
   adb shell su -c "magisk --install-module /data/local/tmp/cube3-stremio-fel-<version>.zip"
   adb reboot
   ```
4. **Stremio.** Play a Dolby Vision title using Stremio's built-in player (not an external player).

### Check it is working

```sh
adb shell su -c "logcat -s StremioFEL dvfelplay"
```

When a P7 FEL title starts, `StremioFEL` logs hook installation (`setup=3-arg` on Android 9), any decoder swap to `OMX.amlogic.dolby-vision.dvhe.decoder` (or `c2.amlogic.dolby-vision.dvhe.decoder` on Codec2), `P7: FEL/convert path, profile -> DvheSt`, and `FEL on: 3840x2160 ...`. MEL and P7 without an available `dvfel.ko` log the 8.1 conversion instead.

### Turn it off / uninstall

- Off: toggle it in Magisk → Modules, or `adb shell su -c "touch /data/adb/modules/cube3_stremio_fel/disable"`, then reboot.
- Uninstall: remove it in Magisk → Modules, or `adb shell su -c "touch /data/adb/modules/cube3_stremio_fel/remove"`, then reboot.

## What it does with each format

| Source | What happens |
|---|---|
| **P7 FEL** | Full FEL. The enhancement layer is split out and decoded by `libdvfelplay.so` on its own decoder, then composed with the base layer and original P7 metadata on the GPU (`dvfel.ko` displays the composed frame). Stremio's decoder receives the base layer labelled 8.1 (`DvheSt`, `0x100`). |
| **P7 MEL** | Converted to 8.1 (`DVFP_MODE_CONVERT`). |
| **P7 FEL, `dvfel.ko` missing** | Falls back to 8.1 conversion (base layer only). |
| **P8.1 (including `video/hevc` fallback)** | Swapped to `dvhe` and `video/dolby-vision` when ExoPlayer selects `dav1`/`dvav` or `OMX.amlogic.hevc.decoder.awesome`/`.awesome2` (`c2.amlogic.hevc.decoder` on C2), so the DV core runs. |
| **HEVC Main Still (`0x04`), P5, HDR10, SDR** | Untouched (`video/hevc` DV upgrades are restricted to `{0x80, 0x100}` to avoid colliding with `HEVCProfileMainStill`). |

## How it works

- **Unified decoder family policy (`jni/codec_policy.hpp`)**: Handles both `OMX.amlogic.*` (`gazelle`) and `c2.amlogic.*` decoder families. Excludes `.secure` decoders and `nameIsType == true` calls. If `swapCodecTo` fails (for instance against Cube 3's single-instance `OMX.amlogic.dolby-vision.dvhe.decoder`), `finalizeSwapResult` cancels MIME/profile rewrites and P7 FEL activation so the original decoder is never half-configured.
- **Zygisk & JNI hooks (`jni/stremio_fel.cpp`)**: Probes `MediaCodec.native_setup` arity (`(Ljava/lang/String;ZZ)V` on API 26–30 vs `(Ljava/lang/String;ZZII)V` on API 31+), pre-verifies all 9 `MethodID`s before hooking, rolls back partial hooks if any `fnPtr` fails to bind, and tracks per-codec state via `std::shared_ptr<CodecSlot>` (`jweak` GC-pruned) and `std::variant` (`StateInactive`, `StateProbingP7`, `StateActiveFel`, `StatePassthrough`).
- **FEL loader & RAII handle (`jni/fel_engine.hpp`)**: Stages `libdvfelplay.so` from the module directory in `preAppSpecialize`, loads via `memfd_create` + `android_dlopen_ext` in `postAppSpecialize` with an automatic `<appDataDir>/code_cache/.dvfelplay.so` fallback (`open` → `write` → `dlopen` → `unlink`) if FireOS SELinux blocks `memfd` execution, and wraps `dvfp*` in a move-only `FelHandle` RAII guard.

## Building from source

Needs Android NDK (auto-detected from `$NDK`, `$ANDROID_NDK_HOME`, `$ANDROID_NDK_ROOT`, `/c/Android-SDK/ndk/*`, `/mnt/c/Android-SDK/ndk/*`, or `$HOME/android-ndk/*`). Works on Linux, macOS, WSL, and Windows (Git Bash).

```sh
./build.sh   # -> dist/cube3-stremio-fel-<version>.zip
```

When a C++17 host compiler (`g++` or `clang++`) is in `PATH`, `build.sh` compiles and runs `tests/codec_policy_test.cpp` before building the NDK binaries (`zygisk/armeabi-v7a.so` and `zygisk/arm64-v8a.so`).

## Credits

- **[kushmint](https://www.reddit.com/user/kushmint/)** for the original Zygisk `MediaCodec` hook modules (`ONN4k-StremioPatchModule` / `ONN4k-SynclerPatchModule`).
- **[signde/firetv-passthrough](https://github.com/signde/firetv-passthrough)** for the Fire TV Cube 3 `dvfel.ko` kernel helper, `/dev/dvfel` interface, and `libdvfelplay` integration.

## License

GPL-2.0-or-later (see [LICENSE](LICENSE)), since it drives `libdvfelplay` (GPL-2.0-or-later).
`jni/zygisk.hpp` is the Magisk Zygisk API header by John Wu, under its own permissive license.
