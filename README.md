# USB stick lights

A light show on the activity LEDs of four USB sticks, for Windows.

The LEDs can't be controlled directly, so the app reads from a small temporary file on each stick. Constant reads make the LED flicker, and a single read makes it blip dark.

## Features

- Built-in effects such as Chase, Knight Rider, Wave and Sparkle
- Lights that follow a sound file: by beat, frequency band or loudness
- A pattern editor for your own effects
- Manual control with the mouse or keys 1 to 4
- An on-screen preview that works without the sticks
- A text menu for the terminal

## Requirements

- Windows with Windows PowerShell 5.1
- Four USB sticks that Windows reports as `USB2.0 Flash Disk`, each with a drive letter and an LED that is lit when idle

For a different model, change `$StickModel` in `lib/Sticks.ps1`. To list the names of your sticks:

```powershell
Get-Disk | Where-Object BusType -eq 'USB' | Select-Object FriendlyName
```

## Run

From the project folder:

```powershell
powershell -ExecutionPolicy Bypass -File .\usb-lights.ps1
```

Add `-Terminal` for the text menu, which does need the sticks.

The first time, set the order of the sticks so effects run from left to right. The window does this on the Setup tab, and the text menu asks for it at startup.

## Files on your sticks

The app creates one temporary file of 1 MB on each stick and removes it when it closes. It doesn't touch your other files.

## License

[MIT](LICENSE)
