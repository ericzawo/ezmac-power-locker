# ezmac Power Locker

A tiny macOS menu bar app that locks your Mac's screen if it stays unplugged from power for 1, 5 or 10 minutes.

If someone grabs your laptop while it's running, they get the lock screen instead of your open apps. Everything you had running keeps running behind the lock.

## How it works

- **Closed padlock** in the menu bar: protection is on.
- **Open padlock**: protection is off.
- **Left-click** the padlock to turn protection on or off.
- **Right-click** (or Control-click) to choose 1, 5 or 10 minutes, open About, or quit.
- When the charger is pulled, a countdown appears next to the padlock. Plugging back in cancels it.
- Every launch starts with protection on and 1 minute selected.
- It adds itself to **Login Items** the first time it runs. You can remove it in System Settings → General → Login Items.

It reacts to power-change events instead of checking on a timer, so it uses essentially no CPU while idle.

## Install

Requires macOS 13 or later and Apple's command line tools (`xcode-select --install`).

```bash
git clone https://github.com/ericzawo/ezmac-power-locker.git
cd ezmac-power-locker
./build.sh
open ~/Applications/"ezmac Power Locker.app"
```

`build.sh` compiles the app, draws its icon and installs it to `~/Applications`. Run it again after any change to `PowerLocker.swift`.

## Turning it on and off from Terminal

```bash
touch ~/.unpluglock-paused   # off
rm ~/.unpluglock-paused      # on
```

The menu bar icon updates straight away.

## Privacy

No accounts, no analytics, no tracking and no network connections. The only thing it writes is a small activity log at `~/Library/Application Support/ezmac Power Locker/power-locker.log`, which stays on your Mac.

## Notes

- Locking uses the same system call as Control-Command-Q. It does not sleep or shut down the Mac.
- Closing the lid still sleeps a MacBook as usual. Turn on FileVault so the disk stays encrypted if the Mac is forced off.

## License

[MIT](LICENSE). Free and open source. Made by [Eric Zaworski](https://x.com/ericzawo).
