# flutterctl — Design Spec

**Date:** 2026-05-18  
**Status:** Approved  
**Language:** Dart  
**Distribution:** pub.dev, Homebrew, GitHub Releases (binary)

---

## Problem

When developing Flutter apps with AI coding assistants (Claude Code, Cursor, Copilot), the AI cannot interact with the running Flutter process. `flutter run` opens an interactive terminal that responds to keypresses (`r` = hot reload, `R` = restart, `q` = quit, etc.) — but AI agents run commands non-interactively via Bash and have no way to send those keystrokes or read structured output.

Additionally, everything Flutter DevTools shows (widget tree, memory, CPU profiling, frame timing, errors) is locked behind a browser UI. There is no way for an AI agent to programmatically access that data.

---

## Solution

`flutterctl` — a standalone CLI tool + MCP server that gives AI agents (and human developers) full programmatic control over a running Flutter development session. Zero app modification required. Works on any Flutter project immediately.

---

## Competitive Landscape

| | flutterctl | marionette_mcp | mcp_flutter | Official Dart MCP |
|---|---|---|---|---|
| Zero app modification | ✅ | ❌ | ❌ | ✅ |
| Launches Flutter itself | ✅ | ❌ | ❌ | ❌ |
| CLI interface (CI, scripts) | ✅ | ❌ | ❌ | ❌ |
| MCP interface | ✅ | ✅ | ✅ | ✅ |
| Hot reload | ✅ | ✅ | ✅ | ✅ |
| Hot restart | ✅ | ❌ | ✅ | unclear |
| Continuous log streaming | ✅ | ❌ | ❌ | ❌ |
| Memory profiling | ✅ | ❌ | ❌ | ❌ |
| CPU profiling | ✅ | ❌ | ❌ | ❌ |
| Frame timing / jank detection | ✅ | ❌ | ❌ | ❌ |
| Widget tree inspection | ✅ | ✅ | ✅ | ✅ |
| Screenshot (no app mod) | ✅ | ❌ | ❌ | ❌ |
| DevTools launch | ✅ | ❌ | ❌ | ❌ |
| UI interaction (tap/type/scroll) | ❌ v2 | ✅ | ✅ | ❌ |
| Dart expression eval | ✅ | ❌ | ✅ | ❌ |

**Key differentiator:** marionette_mcp and mcp_flutter require modifying the Flutter app (adding a package, calling `MarionetteBinding.ensureInitialized()` or running codegen). Their advantage is UI interaction (tap, type, scroll) via custom in-app extensions — well-suited for AI-driven UI testing. `flutterctl` is the developer workflow tool: process management, deep inspection, profiling. The two are complementary and can run alongside each other.

UI interaction (via platform tools: ADB on Android, xcrun on iOS Simulator) is a planned v2 addition.

---

## Architecture Overview

Two runtime components:

### 1. Manager Process
Started by `flutterctl start`. Runs in the background for the lifetime of the Flutter session.

Responsibilities:
- Spawns `flutter run --machine` as a child process, holds its stdin/stdout pipes
- On `app.debugPort` daemon event, connects to the DDS WebSocket via `vm_service` package
- Enables structured errors and subscribes to `Logging`, `Stderr`, `Extension`, `Debug` VM service streams
- Buffers up to 10,000 log lines (via `dds_service_extensions`)
- Listens on a Unix domain socket at `~/.flutterctl/daemon.sock`
- Survives Flutter app crashes — stays alive, buffers crash output, marks state as `crashed`
- Writes structured logs to `~/.flutterctl/logs/`

### 2. Client Commands
Stateless one-shot CLI invocations. Each connects to the Unix socket, sends a request, reads the response, and exits. The MCP server is also a client — a persistent process that connects to the socket and translates MCP tool calls into socket requests.

---

## Connection Model

```
flutterctl start
       │
       ▼
  Manager Process (background)
       │
       ├─── spawns ──► flutter run --machine
       │                      │
       │               stdin/stdout JSON-RPC (Flutter daemon protocol)
       │               app.debugPort event → wsUri (DDS endpoint)
       │                      │
       ├─── connects ──► DDS WebSocket (vm_service package)
       │               widget tree, memory, CPU, logs, errors, screenshots
       │
       └─── listens ──► Unix socket (~/.flutterctl/daemon.sock)
                              │
              ┌───────────────┼───────────────┐
              ▼               ▼               ▼
       flutterctl        flutterctl      flutterctl
         reload          inspect          logs
       (CLI client)    (CLI client)    (CLI client)

       — or —

       flutterctl mcp-server  (persistent MCP stdio server)
              │
    Claude Desktop / Cursor / any MCP client
```

**Two channels, one manager:**
- **Daemon channel** (Flutter JSON-RPC over stdin/stdout) → lifecycle: reload, restart, stop, devtools
- **VM Service channel** (DDS WebSocket via `vm_service`) → everything else: inspect, logs, screenshot, memory, CPU, frame timing

---

## Dependency Stack

| Layer | Package | Version | Notes |
|---|---|---|---|
| Flutter lifecycle | Flutter daemon protocol | — | `flutter run --machine` stdin/stdout |
| VM data access | `vm_service` | 15.2.x | Official Dart team, first-party |
| Log history | `dds_service_extensions` | 2.1.x | `getStreamHistory`, `setLogHistorySize` |
| App discovery | `dtd` | 4.0.x | Optional; fallback to parsing daemon events (known `--machine` bug) |
| CLI framework | `args` | latest | Standard Dart CLI arg parsing |
| MCP server | `dart_mcp` (Dart team SDK) | latest | stdio transport — confirm package name during implementation spike |

---

## Command Surface

### Lifecycle

| Command | Description |
|---|---|
| `flutterctl start [flutter run flags]` | Launch Flutter in daemon mode, start manager. Accepts `--device`, `--flavor`, `--dart-define`, all standard `flutter run` flags. |
| `flutterctl stop` | Gracefully stop the Flutter app and shut down the manager. |
| `flutterctl reload` | Hot reload. Reports reload time on success, compile error detail on failure. |
| `flutterctl restart` | Full hot restart. Resets app state. Reports restart time. |
| `flutterctl status` | Manager running? Device? App ID? DDS connected? Uptime? |
| `flutterctl devtools` | Launch Flutter DevTools in the browser, print URL. |

### Inspection

| Command | VM Service call |
|---|---|
| `flutterctl inspect widgets` | `ext.flutter.inspector.getRootWidgetSummaryTree` |
| `flutterctl inspect memory` | `getAllocationProfile()` + `getMemoryUsage()` |
| `flutterctl inspect cpu` | `getCpuSamples()` / `getPerfettoCpuSamples()` |
| `flutterctl inspect performance` | `getPerfettoVMTimeline()` + frame events |
| `flutterctl inspect errors` | `ext.flutter.inspector.structuredErrors` stream |
| `flutterctl inspect eval "<expression>"` | `evaluate()` — run Dart in the live isolate |

### Logs & Screenshot

| Command | Description |
|---|---|
| `flutterctl logs` | Print buffered logs. `--follow` for live stream, `--lines N` for tail count. |
| `flutterctl screenshot [--out path]` | Capture via `_flutter.screenshot` engine extension. Saves to `./flutter_screenshot.png` by default. |

### MCP Server

| Command | Description |
|---|---|
| `flutterctl mcp-server` | Start a stdio MCP server. Connects to the Unix socket and exposes all above as MCP tools. If the manager is not running, `flutter_start` will spawn it as a subprocess before connecting. |

**MCP tool names:** `flutter_start`, `flutter_stop`, `flutter_reload`, `flutter_restart`, `flutter_status`, `flutter_logs`, `flutter_screenshot`, `flutter_devtools`, `flutter_inspect_widgets`, `flutter_inspect_memory`, `flutter_inspect_cpu`, `flutter_inspect_performance`, `flutter_inspect_errors`, `flutter_inspect_eval`.

---

## Output Format

- Default: human-readable terminal output
- `--json` flag on any command: structured JSON response
- Exit codes are machine-readable:
  - `0` — success
  - `1` — Flutter error (JSON detail on stderr)
  - `2` — manager not running
  - `3` — timeout

---

## Error Handling

| Scenario | Exit code | Message |
|---|---|---|
| Manager not running | `2` | `flutterctl is not running. Start it with: flutterctl start` |
| Flutter compile error | `1` | Full error JSON: file, line, message |
| Flutter app crashed | `1` | Last N log lines + crash reason |
| Command timeout (30s default) | `3` | `Timeout waiting for response` |
| VM service disconnected | `1` | `Lost connection to Flutter app. Check: flutterctl status` |

The manager never dies when the Flutter app dies. It stays alive, marks state as `crashed`, buffers crash output. `flutterctl status` reports the crash; `flutterctl logs` returns the final output.

---

## Testing Strategy

| Layer | Approach |
|---|---|
| Unit | Dart tests — daemon JSON-RPC parser, socket protocol, command serialisation, response models |
| Integration | Spin up a real minimal Flutter fixture app, run full `flutterctl start` → inspect → reload → stop cycle against it |
| MCP conformance | Assert each MCP tool returns a valid MCP response schema |
| CI | GitHub Actions — matrix: macOS + Ubuntu × Flutter stable + beta |

Integration tests are the highest-priority layer. They catch daemon protocol changes and DDS version mismatches — exactly the class of failure that broke the official Dart MCP server.

---

## Distribution

| Channel | Command |
|---|---|
| pub.dev | `dart pub global activate flutterctl` |
| Homebrew | `brew install flutterctl` |
| GitHub Releases | Direct binary download (via `dart compile exe`) |

CI publishes to all three on tag push.

---

## Out of Scope for v1

- UI interaction (tap, type, scroll) — planned v2, likely via ADB on Android + xcrun on iOS Simulator, with optional light instrumentation for semantic interaction
- Flutter Web support (requires `dwds` integration)
- Multi-device / multi-app management (run multiple simulators simultaneously)
- Windows support (Unix socket path handling needs work; v1 targets macOS + Linux)
