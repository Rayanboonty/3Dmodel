# GalaxyIOS on the Galaxy S25 Ultra: what makes it lag, and the plan

Date: 2026-12-05. Phone: SM-S938B (pa3q, SM8750, Adreno 830, 1440x3120 at 120 Hz). Guest: iOS 27 (24A446, iPhone18,2).

**Sources.** I read OneiOS main at `0fd47d4` (2026-12-05) myself: `docs/s24-fps-heat-camera.md`, `docs/switches.md`,
`docs/s25.md`, `docs/hardware.md` and `docs/booter.md`. Those docs also report what other ports measured:
- `qiumochen/UniXNU-zizhan`, `oosexgang/hakios-metal`, `rafsanbasunia/ios-garnet`;
- the S25 Ultra forks `YumikoHayamato/OneiOS` and `denis0001-dev/OneiOS-S25-Ultra`;
- `Clysmic590/OneIOS-s25plus`, `NoNameBuilder/OneiOS`.

**Labels.** Each finding is marked:
- **[measured]**: someone measured it on a phone, and I name the phone.
- **[built]**: the code exists upstream and passes host tests, but nobody has booted it on a phone.
- **[guess]**: my own reasoning; not tested.

## The one big finding

GalaxyIOS builds its runtime from **OneiOS `9f4459b` (2026-11-15)**. In the three weeks since then, upstream has
written fixes for almost every problem on your list. Several of them are aimed at the **S25 Ultra** specifically.

Upstream also turned all of these fixes **on by default**:
- `display-present=ahb`
- `astc=1`
- `oneios-dl-full=1`
- `sheng-vsync-min=60`
- `oneios-keep-room=8`
- the S25 Ultra host defaults

**So step 1 is to move GalaxyIOS to OneiOS main and rebuild.** That is a better first step than writing a new
engine from scratch: their work already covers ours. After that, I can build our own layer on top, for the parts
nobody has fixed yet.

## Why Liquid Glass makes everything lag

Liquid Glass works. It is slow because of three costs that add up.

**1. Every frame is copied by the CPU** [measured: S24 Ultra; on the S25, 85% of the display helper's time].
- At 1440x3120 @3x, each frame is about 18 MB.
- The helper copies it with the CPU and flushes the cache: 5.5–6.8 ms of every frame.
- At 120 Hz a frame only has 8.3 ms in total.
- Liquid Glass redraws large blurred areas all the time, so the copy runs constantly.
- **The fix upstream:** `display-present=ahb`. Frames go into write-only AHardwareBuffers posted with
  ASurfaceTransaction, so there is no cache maintenance.
  - On the S25 Ultra, its first version caused tearing (issue #109).
  - That was fixed on 2026-11-30 [built].
- **Later:** a true zero-copy panel pool, with a GPU blit into the scanout buffers. Not written yet upstream.

**2. Core Animation picks 30–60 Hz for itself** [measured: zizhan, moving fps 57 → 95].
- UIKit's own animations ask for 20..120 Hz. Core Animation then chooses 30/40/60 Hz for light animations.
- The guest also reports a 24..120 Hz range, which invites the same choice.
- **The fix upstream:**
  - `oneios-dl-full=1` runs UIKit's animation links at the panel's rate.
  - `sheng-vsync-min=60` narrows the reported range to 60..120.
  - Both are on by default [built].

**3. Images are decoded on the CPU** [measured: zizhan, 46.9 → 88.6 fps].
- When iOS thinks the GPU has no ASTC support, ImageIO decodes every image on the CPU.
- **The fix upstream:** `astc=1` (default) [built].

**Behind all three: memory pressure heats the CPU** [measured: S24 Ultra log].
- GPU buffers fill the guest's RAM (2–3 GiB of them).
- The pageout and the compressor then run nonstop, and the CPU sits at 680–724% with the SoC at 94–96 °C.
- When the CPU is hot, it throttles, and every frame gets slower.
- **The fixes upstream** [built]:
  - `oneios-keep-room=8` (default)
  - `oneios-pool-cut`
  - kernel patches 0098, 0100 and 0101 (disabled jobs, kill logging, cheaper faults)

**If it still lags after all that, two knobs remain:**
1. **A lower render resolution** [guess, cheap to try]. Setting `width=1080 height=2340` in the image set's
   `xnuhost.conf` has the GPU render 44% fewer pixels for every blur. SurfaceFlinger then scales the frame up to
   the panel.
2. **Reduce Transparency** (only as a last resort). This turns Liquid Glass's blur off, which is the opposite of
   what you want.

## Your list, item by item

| Item | Upstream main state | What GalaxyIOS does |
|---|---|---|
| **Smoothness / 120 Hz / no stutter** | `display-present=ahb` (with the S25 tearing fix), `dl-full`, `vsync-min 60`, ASTC [built]. S25 Ultra sessions measured **30–40 fps**, and 20 fps while an app opens, on the older runtime (YumikoHayamato) [measured] | Move to main (step 1) |
| **GPU acceleration** | The Adreno 830 needed two fixes: the timestamp fence path (`0007`) and a Turnip A8XX bindless invalidation. Without them you get scrambled icons, glitched text and freezes [built, issue #109] | Step 1 brings both |
| **CPU / heat** | The SoC thermal rule on the phone's own trip points. On the S25 Ultra, iOS showed "too hot" on single sensor spikes [measured]. Memory pressure fixes [built] | Step 1, then guest RAM tuning |
| **Keyboard lag** | The lag came from iOS's haptic server failing at start-up. Every key press then waited for an XPC timeout on the app's main thread [measured: Preferences at 102–110% CPU, hangs of up to 61 s]. Fixed by kernel patch hosted 0078. Keyboard that stops after 3–4 keys: touch queue of 256 KiB | We have the queue fix (`0003`, galios.12). **0078 needs the newer kernel**: step 1 |
| **Brightness** | Our patch `0006` (dimmest level, side-key fallback). Upstream adds `brightness-hold-off` (from the S25+ fork) and logs failed panel writes. The panel's maximum is 12750; **One UI's manual top is not measured on the S25 Ultra** | Measure the top with `brightctl inspect` and cap at One UI's value (step 3) |
| **S Pen** | The host table sets `pen=auto` for the S25 Ultra. The pen is `sec_e-pen`, event12 [built] | Step 1; hover and pressure need a test |
| **Bluetooth** | **Not working on the S25 Ultra.** The phone only has the AIDL `IBluetoothHci`, and xnuhost only speaks HIDL. The A56 fork has an AIDL client | Port that AIDL client (step 4, our own code) |
| **Wi-Fi** | Works. Upstream adds starting the chip when One UI's Wi-Fi was off, and supplicant v3 [built on S25] | Step 1 |
| **Camera** | Preview is black: the stream is never started, because shader compiles miss a 20 s deadline. Upstream fixed: `oneios-compile-s=120`, `oneios-camera-notify=1`, crash fixes [built] | Step 1, then read the logs |
| **Flashlight** | Torch path written on 2026-12-03 (batch 12) [built]. Control Center's Flashlight still needs MobileGestalt's `camera-flash` from the device tree | Step 1, plus the device tree flag (step 4) |
| **NFC** | Nobody has it, in any port. Apple Pay is impossible, because it needs the Secure Element and Apple's servers | Out of reach; no work planned |
| **Dynamic Island** | iPhone18,2 already has the Island. Where it sits comes from the guest's display geometry. With a custom resolution, it moves with the scaled frame | Check its position against the punch-hole after step 1; a fix offset if needed (step 3) |

## The plan, in order

**1. Move to OneiOS main `0fd47d4`.** Cost: medium (CI build). Value: **highest**.
- Change `ONEIOS_REF` in `tools/build-ios-image-wsl.sh` and in the runtime workflow.
- Drop our runtime patches that main already has. `0001` (the fence table) is the opposite of main's `0013`, so it
  must go.
- Rebuild the runtime and the kernel.

**2. Phone test.** Cost: low. Value: high. Boot with `phone pull-log` and read these lines:
- `frame: 10 s`
- `display-present=ahb ... 0 past 1000 ms`
- `thermal: the SoC rule`
- `oneios-mem: free`

**3. Our S25 Ultra profile.** Cost: low. Value: medium.
- An optional render resolution (1080x2340) in the app and in Studio.
- A brightness cap at One UI's measured top.
- A check of the Dynamic Island's position.

**4. Our own code where nobody has fixed it.** Cost: high. Value: medium.
- A Bluetooth AIDL HCI client.
- The Flashlight device-tree flag.
- A zero-copy GPU blit for the display.

**5. Bundled boot engine** (paused work). Cost: medium. Value: medium.
- So GalaxyIOS does not need the OneOS app.

## What I cannot promise

- **Nobody has booted these fixes on an S25 Ultra yet**, upstream included. The best measured S25 Ultra result is
  **30–40 fps on the old runtime**. 120 Hz "like a real iPhone" is the goal, not a measured fact.
- **NFC and Apple Pay will not work**, in this port or any other.
- Every change stays behind a switch, so a bad one can be turned off without rebuilding.
