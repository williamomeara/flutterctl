import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';
import 'package:dds_service_extensions/dds_service_extensions.dart';

class VmClient {
  final VmService _service;
  final String _isolateId;
  final String _rootLibId;

  VmClient._(this._service, this._isolateId, this._rootLibId);

  static Future<VmClient> connect(String wsUri) async {
    final service = await vmServiceConnectUri(wsUri);
    // Enable structured errors and subscribe to log streams
    await service.streamListen(EventStreams.kLogging);
    await service.streamListen(EventStreams.kStderr);
    await service.streamListen(EventStreams.kExtension);
    await service.streamListen(EventStreams.kDebug);

    // Get main isolate ID
    final vm = await service.getVM();
    final isolateRef = vm.isolates?.first;
    if (isolateRef == null) throw StateError('No isolates found in VM');
    final isolateId = isolateRef.id!;

    // Fetch the full Isolate to get rootLib for evaluate calls
    final isolate = await service.getIsolate(isolateId);
    final rootLibId = isolate.rootLib?.id ?? isolateId;

    // Enable structured errors — best-effort. The Flutter binding registers
    // `ext.flutter.inspector.*` extensions after the isolate is runnable but
    // before user code; if we connect early we may race the registration.
    // Failing here used to abort the entire VM connection, leaving memory /
    // CPU / perf inspection broken.
    try {
      await service.callServiceExtension(
        'ext.flutter.inspector.structuredErrors',
        isolateId: isolateId,
        args: {'enabled': 'true'},
      );
    } catch (_) {
      // Inspector extension not yet registered — ignore, telemetry still works.
    }

    // Set generous log history size (takes isolateId and size)
    await service.setLogHistorySize(isolateId, 100000);

    return VmClient._(service, isolateId, rootLibId);
  }

  Stream<Event> get logStream => _service.onLoggingEvent;
  Stream<Event> get stderrStream => _service.onStderrEvent;
  Stream<Event> get extensionStream => _service.onExtensionEvent;
  Stream<Event> get debugStream => _service.onDebugEvent;

  Future<Map<String, dynamic>> getWidgetTree() async {
    final result = await _service.callServiceExtension(
      'ext.flutter.inspector.getRootWidgetSummaryTree',
      isolateId: _isolateId,
      args: {'groupName': 'flutterctl'},
    );
    return result.json ?? {};
  }

  Future<Map<String, dynamic>> getMemory() async {
    final usage = await _service.getMemoryUsage(_isolateId);
    final profile = await _service.getAllocationProfile(_isolateId);
    return {
      'externalUsage': usage.externalUsage,
      'heapCapacity': usage.heapCapacity,
      'heapUsage': usage.heapUsage,
      'memberCount': profile.members?.length ?? 0,
    };
  }

  Future<Map<String, dynamic>> getCpuSamples() async {
    final nowMicros = DateTime.now().microsecondsSinceEpoch;
    final samples = await _service.getCpuSamples(
      _isolateId,
      0,
      nowMicros,
    );
    return {
      'sampleCount': samples.sampleCount ?? 0,
      'samplePeriod': samples.samplePeriod ?? 0,
      'stackDepth': samples.maxStackDepth ?? 0,
    };
  }

  Future<Map<String, dynamic>> getPerformance() async {
    final flags = await _service.getVMTimelineFlags();
    final timeline = await _service.getVMTimeline();
    final frames = timeline.traceEvents
            ?.where((e) => e.json?['name'] == 'Frame')
            .map((e) => e.json)
            .toList() ??
        [];
    return {
      'recordedStreams': flags.recordedStreams,
      'frameCount': frames.length,
      'frames': frames.take(20).toList(),
    };
  }

  Future<Uint8List> screenshot() async {
    final result = await _service.callServiceExtension(
      '_flutter.screenshot',
      isolateId: _isolateId,
    );
    final base64Data = result.json?['screenshot'] as String?;
    if (base64Data == null) throw StateError('Screenshot returned no data');
    return base64Decode(base64Data);
  }

  Future<dynamic> evaluate(String expression) async {
    final result = await _service.evaluate(
      _isolateId,
      _rootLibId,
      expression,
    );
    if (result is ErrorRef) throw StateError('Eval error: ${result.message}');
    if (result is InstanceRef) return result.valueAsString ?? result.kind;
    return result.toString();
  }

  Future<void> dispose() async {
    await _service.dispose();
  }
}
