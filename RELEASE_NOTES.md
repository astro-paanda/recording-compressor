**Works on more hardware, and installs itself properly**

- Checks what your PC can actually do (a quick test encode for each option, cached afterwards) and only offers what works
- NVIDIA: full features on RTX 20 series / GTX 16 series and newer; GTX 10 series without B-frames; older cards fall back to 8-bit HEVC or H.264. AV1 on RTX 40/50
- AMD (Radeon) and Intel (Arc and Intel graphics) encoders, with AV1 where the card has it
- CPU fallback for PCs without a usable GPU encoder (slower, one video at a time)
- A new **Encoder** picker shows which one is in use and lets you switch if you have more than one
- Fixes "Couldn't install the update" when the app had been opened from inside the zip: it now installs itself to your user Programs folder with a Start menu and desktop shortcut, so updates always have a real file to replace
