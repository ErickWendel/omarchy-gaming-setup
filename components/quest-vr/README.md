# Meta Quest 3: Steam VR games over Wi-Fi

[WiVRn](https://github.com/WiVRn/WiVRn) streams to the headset, and
[xrizer](https://github.com/Supreeeme/xrizer) turns the games' OpenVR calls into
OpenXR. SteamVR is not needed.

```bash
./components/quest-vr/quest-vr.sh install    # sudo; close both Assetto Corsa games first
```

```bash
./components/quest-vr/quest-vr.sh check      # changes nothing
```

`install`:

1. Adds the AUR packages `wivrn-server`, `lib32-wivrn-server`,
   `wivrn-dashboard`, `xrizer` and `lib32-xrizer`.
2. Opens TCP and UDP 9757 in ufw to the home network (`nas.lan` in
   `config/machine.json`) and to link-local IPv6.
3. Binds "reset view" to G923 button 9 (LSB) in Assetto Corsa (press) and
   Assetto Corsa Competizione (hold for 1 s; a tap still cycles the wipers). A
   reset already bound on the wheel is kept, and a button that does something
   else is not replaced. The original files are in
   `~/.local/state/omarchy-gaming-setup/backups/quest-vr`. The game must have
   saved its controls once with the wheel plugged in.

## On the headset (once)

1. Install WiVRn from the Meta Store and allow it to find devices on the network.
2. Start **WiVRn** on the PC, then open it on the headset, pick the PC and
   enter the PIN the PC shows.
3. While disconnected, set **Streaming → Foveated encoding** to 30% and
   **Bitrate** to 150 Mbit/s. These settings exist only in the headset app. The
   defaults (50% and 50 Mbit/s) stream 1280x1344 per eye, which looks blurry.

## Playing

Connect the headset first, then start the game from Steam. If a game does not
find the headset, set its launch options to
`PRESSURE_VESSEL_IMPORT_OPENXR_1_RUNTIMES=1 %command%`.

The dashboard logs the stream it really sends under `print_encoders` in
`~/.local/state/wivrn/wivrn-dashboard/`.
