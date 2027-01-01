# Onyx

A voxel sandbox for iPhone, written from scratch in Swift with Metal. Inspired by Horizon (the Minecraft rewrite in Rust).

- Infinite terrain with plains, forest, desert, snowy and mountain biomes, caves, ores, trees and water
- Bedrock-style touch controls: joystick on the left, drag to look, tap to place, hold to break, double-tap Jump to fly
- Worlds save to the phone (Files → Onyx → World)

## Your Minecraft files

Like Horizon, Onyx needs **your own** Minecraft Java Edition files. On first launch you either **sign in with Microsoft** (Onyx checks the account owns Java Edition, then downloads that version's client jar from Mojang) or pick your client jar
(`.minecraft/versions/<version>/<version>.jar`, copied to Files or iCloud Drive), or any Java resource pack `.zip`.
Onyx copies the block textures and title screen pieces it uses (logo, font, buttons, panorama, splashes) onto your phone, and shows the logo with **SWIFT EDITION** under it. Mojang's files are never included in this repo or the app.

## Building

Every push to `main` builds an unsigned IPA on GitHub Actions (see the Releases page) and runs a Simulator check
whose screenshots land on the `r-sim` branch. `tools/make_textures.py` draws the app icon and the small original test pack the Simulator check imports.

### Microsoft sign-in setup

Sign-in needs an Azure app ID approved for the Minecraft API: register a free app at portal.azure.com
(personal Microsoft accounts, "Allow public client flows" on), apply at https://aka.ms/mce-reviewappid,
then put its Application (client) ID in `ONYX_MS_CLIENT_ID` in `project.yml`.
