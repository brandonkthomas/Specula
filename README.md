<div align="center">
  <a href="https://github.com/brandonkthomas/Specula">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="Public/AppIcon/AppIcon-macOS-Dark-256.png">
      <source media="(prefers-color-scheme: light)" srcset="Public/AppIcon/AppIcon-macOS-Default-256.png">
      <img src="Public/AppIcon/AppIcon-macOS-Default-256.png" alt="Specula icon" width="128" height="128">
    </picture>
  </a>

  <h3 align="center">Specula</h3>

  <p align="center">
    macOS activity monitor for the menu bar
    <br />
    <br />
    <a href="https://swift.org"><img alt="Swift" src="https://img.shields.io/badge/Swift-F05138?logo=swift&logoColor=white"></a>
    <a href="https://developer.apple.com/swiftui/"><img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-F05138?logo=swift&logoColor=white"></a>
    <a href="https://www.apple.com/macos/"><img alt="macOS" src="https://img.shields.io/badge/macOS-000000?logo=apple&logoColor=white"></a>
  </p>
</div>

## About the Project

Specula shows what your Mac is doing, and which apps are doing it, from the menu bar.

Requires macOS 26.

Original foundation: [OpenActivity](https://github.com/Ffinnis/OpenActivity) by Roman Potapov (MIT, see [`LICENSE`](LICENSE))

UI inspiration: [Little Snitch 7](https://obdev.at/products/littlesnitch/index.html) by Objective Development

### Feature Highlights

- **Six metrics**: CPU, memory, network, disk, GPU and energy, each with a graph and its top apps.
- **History**: graphs cover the last 1, 5, 15, 30 or 60 minutes. Point at the binoculars on one to see the figures and top apps at a given time, or drag across it to pick a longer stretch, which stays until you press Escape or click the graph.
- **Menu bar**: choose which figures to show, their order, and a style for each: icon, name, value, bar or graph.
- **Search**: open the window and type to find an app.
- **Quit**: quit or force quit an app from its row.
- **Alerts**: lists apps with sustained high CPU, growing memory, or heavy disk writes or network use, and times when the Mac ran low on memory.
- **Tiles**: network speed, memory, temperature and fans, free space, battery and system load.

## Screenshots

<div align="center">
    <img src="Public/Screenshots/Screenshot1.png" alt="Specula CPU tab" width="300">
    <img src="Public/Screenshots/Screenshot2.png" alt="Specula Network tab" width="300">
</div>

## Notes

- Specula is not sandboxed because this would prevent reading other processes. It therefore will not / cannot be distributed through the Mac App Store.
- Processes of root and other users show no disk or energy use, because reading it needs administrator access.
- History stays on your Mac, in `~/Library/Application Support/Specula`, and is limited to the last hour.

## Build

Requires macOS 26 and Xcode 27.

```bash
git clone https://github.com/brandonkthomas/Specula.git
```

Open `Specula.xcodeproj`, choose your own team under Signing & Capabilities for the `Specula` target, and run the `Specula` scheme.

## Internal Structure

The sampling code is a separate Swift package, documented in [`SpeculaCore/README.md`](SpeculaCore/README.md).

| Folder | Contents |
|---|---|
| `Specula/Applet` | The window under the menu bar item: metrics, graph, app list, alerts and tiles |
| `Specula/MenuBar` | The menu bar item and the panel it opens |
| `Specula/Model` | App state, preferences, formatting and login item |
| `Specula/Settings` | The Settings window |
| `SpeculaCore/Sources/SpeculaCore` | Readers, app grouping, history, alerts and process control |
| `SpeculaCore/Sources/specula-probe` | Command line tool that prints what the monitor sees |
| `SpeculaCore/Tests` | Unit tests |
