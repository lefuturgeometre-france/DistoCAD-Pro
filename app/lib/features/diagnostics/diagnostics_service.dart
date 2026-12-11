import 'dart:io';

import 'package:flutter/foundation.dart';

class DiagnosticEntry {
  final DateTime timestamp;
  final String category;
  final String message;

  const DiagnosticEntry({
    required this.timestamp,
    required this.category,
    required this.message,
  });

  String formatLine() {
    final ts = timestamp.toIso8601String();
    return '[$ts] [$category] $message';
  }
}

class DiagnosticsService extends ChangeNotifier {
  DiagnosticsService._();
  static final DiagnosticsService instance = DiagnosticsService._();

  final List<DiagnosticEntry> _entries = [];
  List<DiagnosticEntry> get entries => List.unmodifiable(_entries);

  void log(String category, String message) {
    _entries.add(DiagnosticEntry(
      timestamp: DateTime.now(),
      category: category,
      message: message,
    ));
    if (_entries.length > 500) {
      _entries.removeAt(0);
    }
    notifyListeners();
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }

  Future<void> exportToFile(String path) async {
    final content = _entries.map((e) => e.formatLine()).join('\n');
    await File(path).writeAsString(content);
  }
}
