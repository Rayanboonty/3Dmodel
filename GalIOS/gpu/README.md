# GalIOS GPU pack

OneiOS's iOS-side pieces that need Apple's iOS SDK (Xcode): the Metal plug-in (GPU acceleration: without it iOS
composites on the CPU, with no wallpaper, blur or Liquid Glass), the guest helpers and the capture plug-in. They are
built by `.github/workflows/galios-gpu.yml` on GitHub's macOS runners with OneiOS's own scripts and published as a
release (`galios-gpu-*`, asset `galios-gpu-pack.tar.gz`). GalIOS Studio downloads the newest one, unpacks it into the
WSL build's `OneiOS/out/userland`, and rebuilds the image; OneiOS's image hook places and trusts the bundle.

`ONEIOS_REF` (optional) pins the OneiOS commit the pack is built from; empty: OneiOS's main.

## GalaxyIOS's Mesa fixes (`gpu/mesa/`)

Patches here are added to the plug-in's Turnip patch list (Droid-VM-UniXNU `scripts/data/adreno-compiler-inputs.json`)
by `galios-gpu.yml`, which first checks on a clone of the pinned Mesa that the whole list still applies.

- `galios-a8xx-bindless-invalidate.patch`: OneiOS's `userland/metal/turnip-a8xx-bindless-invalidate.patch` (their
  issue #109, Galaxy S25 Ultra / Adreno 830), rebased on the Mesa pin of OneiOS 9f4459b (cecc0e9 + Droid-VM-UniXNU's
  30 patches; its `r3d_common` hunk rewritten for that tree). On A8XX `SP_UPDATE_CNTL` no longer invalidates bindless
  descriptors; without the new `SP_{CS,GFX}_BINDLESS_INVALIDATE` writes in descriptor-set binds, command-buffer init
  and 3D clears/blits, stale texture and UBO descriptors showed as scrambled icons, glitched text and flashing
  widgets. `CHIP >= A8XX` only: Adreno 750 and older are untouched.
