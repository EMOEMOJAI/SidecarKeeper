# SidecarKeeper Menu

An optional, free and open-source macOS menu-bar app for the Homebrew installation of
[SidecarKeeper](../../README.md). It controls the existing watcher and remains a separate
app; it does not modify SidecarKeeper's source, binary, formula or service.

## Features

- Left-click the iPad icon to pause or resume automatic reconnection immediately.
- Right-click to see the iPad connection and reconnection states separately, pause for
  15 minutes, 30 minutes, one hour or two hours, or open advanced settings. When
  reconnection is active, the menu offers **Eject iPad** with an eject icon; while paused,
  it offers **Resume reconnection** with a play icon instead.
- Reflects pause changes made through the command line and scheduled pause expiry.
- Uses the official `sidecar-keeper status`, `pause` and `resume` commands.
- Reads and validates SidecarKeeper's official configuration file, then restarts the
  Homebrew service when settings are saved.

**Disconnect iPad** first pauses SidecarKeeper, then runs `SidecarLauncher disconnect`
for the connected device. If disconnection fails, automatic reconnection stays paused
and the app reports the error. **Resume reconnection** only re-enables the watcher; it
reconnects at the next eligible check instead of forcing an immediate connection.

Disconnect uses SidecarLauncher, which relies on a private macOS API. A macOS update may
change or remove that API.

The current interface text is in French.

## Requirements

- macOS 14.2 or later, matching SidecarKeeper's minimum requirement.
- SidecarKeeper installed and running through Homebrew.
- Swift 6 and the Xcode Command Line Tools to build from source.

## Build and install

From this directory, run the app in development mode:

```sh
./script/build_and_run.sh
```

To install it in `/Applications`, register it to open at login and launch it:

```sh
./script/build_and_run.sh --install
```

To check login registration:

```sh
./script/build_and_run.sh --login-status
```

Disable **SidecarKeeper Menu** in macOS Login Items to stop it opening at login. The
[project license](../../LICENSE) is MIT. The app does not collect or transmit data.
