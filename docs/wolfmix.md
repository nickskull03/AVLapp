# Wolfmix (hidden for now)

The Wolfmix W1 driver is built but hidden from the Add device menu until it
has been tried on a real Wolfmix.

## What you need to test it

A Bluetooth MIDI dongle **made for computers**, such as the CME WIDI Bud Pro.
It plugs into the Wolfmix's USB-A port and looks like a USB MIDI controller to
it. A "USB host" adapter (such as WIDI Uhost) won't work: the Wolfmix's port is
already the host.

## Turning it back on

1. `ShowKit/Sources/ShowKit/Model/DeviceKind.swift`: make `isOffered` return
   `true` for `.wolfmix` (or just `true`).
2. Xcode › ShowDeck target › Info: add **Privacy - Bluetooth Always Usage
   Description** with the text
   "Show Deck uses Bluetooth to connect to Bluetooth MIDI adapters, such as one plugged into a Wolfmix."
   (Without it, the app crashes when the pairing screen opens.)
3. Optional: add the Wolfmix line back to `docs/app-store/listing.md`.

## The MIDI map the app sends

| Control | MIDI |
|---|---|
| Faders 1–16 | CC 1–16 |
| Master | CC 20 |
| Speed | CC 21 |
| Flash 1–16 (held) | notes 36–51 |
| Presets 1–16 | notes 60–75 |
| Blackout | note 80 |
| Tap | note 81 |

All on the device's MIDI channel. Link each to a Wolfmix function with the
Wolfmix's MIDI mapping. The code is in `Drivers/WolfmixDriver.swift`,
`Transport/MIDITransport.swift` and `ShowDeck/Views/MIDIDeviceViews.swift`.
