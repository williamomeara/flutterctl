import 'package:args/command_runner.dart';
import 'package:flutterctl/src/mcp/server.dart';

class McpServerCommand extends Command<void> {
  @override
  String get name => 'mcp-server';

  @override
  String get description => 'Start a stdio MCP server for Claude Desktop, Cursor, and other MCP clients.';

  @override
  Future<void> run() async {
    await McpServer().run();
  }
}
