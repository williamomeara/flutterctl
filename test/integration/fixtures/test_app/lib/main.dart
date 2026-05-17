import 'package:flutter/material.dart';

void main() => runApp(const TestApp());

class TestApp extends StatelessWidget {
  const TestApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'flutterctl test',
      home: Scaffold(
        appBar: AppBar(title: const Text('flutterctl test app')),
        body: const Center(child: Text('Hello from flutterctl test')),
      ),
    );
  }
}
