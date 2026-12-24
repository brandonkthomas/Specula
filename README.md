# Specula

A macOS activity monitor.

- `SpeculaCore/`: a Swift package with everything but the UI. It reads CPU, memory, disk, network,
  GPU, battery, sensor and per-process figures, groups processes by app, keeps an hour of history and
  decides when something deserves an alert.
- `Specula/` and `Specula.xcodeproj`: the app, for macOS 26 and later. It lives in the menu bar; what the
  item and the window under it show is set in Settings.

The app must run without App Sandbox, which blocks reading other processes and running `ps` and `nettop`.

## SpeculaCore

```swift
let history = HistoryStore(url: HistoryStore.defaultURL)
let alerts = AlertEngine { alert in /* show it */ }
let sessions = SessionLog()
sessions.begin()
sessions.recordTerminationSignals()

let monitor = Monitor(recent: history.load(), consumers: [history.record, alerts.evaluate, { _ in sessions.heartbeat() }])
monitor.observe { snapshot in /* update the UI */ }
monitor.start()

// In applicationWillTerminate:
monitor.stop()
history.flush()
sessions.end("quit")
```

Figures of a reader that fails or hangs are zero, so check `snapshot.status(of:)` before showing them.
Each reader runs on its own queue and is waited for at most two seconds, so one that hangs doesn't hold
up the rest. `ProcessControl` acts at once: ask the user first.

From `SpeculaCore/`:

- `swift test` runs the tests. Some start real processes and take a few seconds.
- `swift run -c release specula-probe` prints what the monitor sees and what a sample costs.

### Limits

- Processes of root and other users have CPU and resident memory only, by way of `ps`. Disk, energy
  and physical footprint need a privileged helper.
- `kernel_task` has no figures. `SystemSnapshot.unattributedCPUPercent` is the CPU no process accounts for.
- CPU time of finished child processes goes to their parent. Their disk and energy use is lost, as is
  the CPU time of short-lived processes that launchd started.

## Credits

Built on the sampling code of [OpenActivity](https://github.com/Ffinnis/OpenActivity) by Roman Potapov
(MIT, see `LICENSE`).
