# Changelog

## 0.1.0 (2026-05-18)

Initial release.

### Features
- `flutterctl start` — launch Flutter in daemon mode with optional `--device`, `--flavor`, `--dart-define` flags
- `flutterctl stop` — gracefully stop the app and manager
- `flutterctl reload` — hot reload with timing report
- `flutterctl restart` — full hot restart with timing report
- `flutterctl status` — manager state, device, uptime, VM connection status
- `flutterctl devtools` — launch Flutter DevTools and open in browser
- `flutterctl logs` — buffered log output with `--follow` streaming and `--lines` tail
- `flutterctl screenshot` — capture screenshot via Flutter engine extension (no app modification required)
- `flutterctl inspect widgets` — full widget tree as structured JSON
- `flutterctl inspect memory` — heap usage and allocation profile
- `flutterctl inspect cpu` — CPU sample profile
- `flutterctl inspect performance` — frame timing and performance timeline
- `flutterctl inspect errors` — recent errors and exceptions
- `flutterctl inspect eval` — evaluate Dart expressions in the running isolate
- `flutterctl mcp-server` — stdio MCP server for Claude Desktop, Cursor, and other MCP clients

### Architecture
- Background manager process using Flutter daemon protocol (`flutter run --machine`)
- VM service / DDS WebSocket connection for deep inspection
- Unix domain socket IPC between CLI commands and the manager
- Zero app modification required — works on any Flutter project immediately
- macOS and Linux support
