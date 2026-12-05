GalaxyIOS 1.45 · Studio 1.36

**Everything moves to OneiOS's newest code.** The GPU pack, the runtime and the image are now built from OneiOS main (5 December) instead of 15 November. After updating, run **Do everything** in Studio once: it builds a new image (the kernel changed), which takes about as long as the first time.

What that brings, from your session log of 5 December:
- **Brightness.** iOS's slider position always reached the phone as 0, so every drag dimmed the screen to the bottom; after a power-key press iOS put back an older level on a 0..12750 scale whose top is the outdoor high-brightness range, far brighter than One UI's (One UI had 458, iOS restored about 3500). Now iOS sends real light levels, GalaxyIOS measures One UI's own top on your phone before each switch and iOS's slider ends there, and iOS is told its own level while the screen is off, so it comes back from a lock where it was.
- **Heat and lag.** Your log had the CPU at 101–105 °C and iOS told "trapping" (its "too hot" level) at 105 °C, so iOS slowed itself down. The S25 Ultra now uses its own thermal trip points (115/120 °C, the lowest of 3 readings).
- **Smoothness.** Frames go to the screen without the CPU copy (AHardwareBuffers), UIKit's animations run at the panel's rate instead of 30–60 Hz, the refresh range is 60–120 Hz, and ASTC images are drawn by the GPU instead of decoded on the CPU. Less GPU memory is kept in reserve.
- **Keyboard.** The keyboard lag came from iOS's haptics server failing at start-up, which made every key press wait for a timeout. Fixed in the new kernel.
- **Bluetooth** now works on the S25 Ultra (its Android only has the newer AIDL Bluetooth interface, which the old runtime could not speak).
- **Adreno 830:** the scrambled icons, glitched text and freezes fix is in the new GPU pack.
- **Camera and flashlight:** OneiOS's newest camera fixes (the preview's start, longer shader compile time, torch).

Your switches in Setup keep working: GalaxyIOS now also writes them in the form the new runtime reads (Maximum performance becomes the new runtime's "boost every core" setting).

None of this has been booted on an S25 Ultra yet, by anyone. Send the session log after the first boot, and say whether the Dynamic Island sits on the camera hole.
