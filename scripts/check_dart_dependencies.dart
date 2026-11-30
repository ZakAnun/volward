#!/usr/bin/env dart

// Compatibility entry for the shared dependency graph and policy checker.
// Python is also used by shell architecture checks in Rust-only CI, where no
// Dart SDK is installed. Both entry points use identical URI/edge semantics.
import 'dart:io';

void main(List<String> args) {
  final checker = File.fromUri(
    Platform.script.resolve('check_dart_graph.py'),
  );
  final result = Process.runSync('python3', [checker.path, ...args]);
  stdout.write(result.stdout);
  stderr.write(result.stderr);
  exitCode = result.exitCode;
}
