# HLH Banners (v1.6.1)

Custom Shaders Patch (CSP) Lua app for Assetto Corsa that renders animated race-control capsules (flags, cautions, penalties, give-back notices, and VSC delta) in movable, frameless on-screen windows.

## Features

- **Animated capsules:** Smooth opening and closing animations with icon badge bounce and text panel reveal.
- **Movable windows:** Separate independently movable windows for flags, urgent alerts, race info, and VSC delta. A closed group window automatically falls back to showing in the main banners window.
- **Frameless design:** Seamless native integration utilizing official CSP window flags (`NO_BACKGROUND`, `NO_TITLE_BAR`, `AUTO_RESIZE`).
- **Crisp typography:** Pre-rendered letter atlas for immediate, tear-free text animations.
- **Audio alerts:** Radio chime notification on new banners; volume set in the settings window (0 % to 100 %, in steps of 10).
- **Penalty siren (new in 1.6):** a counted track-limits cut, a time penalty, a drive-through or the black / black-and-white flag plays a siren instead of the radio chime, with its own volume (it still sounds with the radio chime off).
- **Restart banners (new in 1.6):** *Choose your lane* (your restart place, inside or outside) and *Single file* for NASCAR-style restarts.
- **Formation lap icons (new in 1.6.1):** a *Rolling start* banner (the pace car leading the field) and redrawn *One to go* / *Two to go* (the flagman's lap board), *Restart* (green over the start line) and *Pass the pace car*.
- **New penalty alarm (1.6.1):** a short, low alarm replaces the synthesised siren («short alarm» by yd, OpenGameArt, CC0).
- **Winner fanfare (1.6.1):** the winner banner plays a short trumpet fanfare («classic fanfare lick» by fvcalderan, OpenGameArt, CC0) at the radio volume.
- **Fix (1.6.1):** an install that left the old demo on (early versions had a button for it) no longer loops banners, the blue flag included, on servers that send nothing: the app shows banners only while a server sends them.
- **Delta window:** F1-style VSC delta telemetry bar with sector strikes, timing delta, and live status hints.
- **Multilingual:** Spanish and English. The banners follow your account's language; the *Language* button in the settings window forces one (Automatic / Español / English), and the settings window itself is shown in that language (both, on Automatic).
- **Few settings:** size, sound, penalty siren, language and *Move windows*. Nothing else to configure.

## Installation (Content Manager)

1. Download `HLH-Banners-v1.6.1.zip` from the Releases page.
2. Drag and drop the `.zip` file directly into **Content Manager**.
3. Click the hamburger menu (three horizontal lines) in the top-right corner of Content Manager and click **Install**.
4. In Content Manager, navigate to `Settings -> Assetto Corsa -> Apps` and ensure **HLH Banners** is enabled.
5. In game, open the right-side apps bar and activate **HLH Banners**.

## Settings

Open the **HLH Banners settings** window (apps bar):

- **Size:** 75 % to 300 % of every banner.
- **Sound:** radio call volume, from 0 % (off) to 100 % in steps of 10. *Test* plays it once.
- **Penalty siren:** the siren's own volume, 0 % (off) to 100 %. *Test* plays it once.
- **Language:** Automatic, Español or English (the banners and this window).
- **Move windows:** shows one test banner in every window (silently) so you can find and drag each one where you want it. Turn it off when you are done (it is never saved: it is off every time you start the game).

There is no demo mode and no diagnostics panel for drivers.

## Requirements

- Assetto Corsa
- Custom Shaders Patch (CSP) v0.2.0 or newer (v0.3.0+ recommended)
