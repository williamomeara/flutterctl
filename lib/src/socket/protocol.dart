enum CommandType {
  reload,
  restart,
  stop,
  status,
  logs,
  screenshot,
  devtools,
  inspectWidgets,
  inspectMemory,
  inspectCpu,
  inspectPerformance,
  inspectErrors,
  inspectEval,
}

class SocketRequest {
  final String id;
  final CommandType command;
  final Map<String, dynamic> params;

  const SocketRequest({
    required this.id,
    required this.command,
    this.params = const {},
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'command': command.name,
        'params': params,
      };

  factory SocketRequest.fromJson(Map<String, dynamic> json) => SocketRequest(
        id: json['id'] as String,
        command: CommandType.values.byName(json['command'] as String),
        params: (json['params'] as Map?)?.cast<String, dynamic>() ?? {},
      );
}

class SocketResponse {
  final String id;
  final bool success;
  final dynamic data;
  final String? error;
  final int exitCode;

  const SocketResponse({
    required this.id,
    required this.success,
    this.data,
    this.error,
    required this.exitCode,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'success': success,
        if (data != null) 'data': data,
        if (error != null) 'error': error,
        'exitCode': exitCode,
      };

  factory SocketResponse.fromJson(Map<String, dynamic> json) => SocketResponse(
        id: json['id'] as String,
        success: json['success'] as bool,
        data: json['data'],
        error: json['error'] as String?,
        exitCode: json['exitCode'] as int,
      );
}
