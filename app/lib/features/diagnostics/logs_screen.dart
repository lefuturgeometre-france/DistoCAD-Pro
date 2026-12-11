import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/constants.dart';
import '../../src/rust/api/topo_api.dart' as rust_api;
import 'diagnostics_service.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key});

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  String _dwgStatus = 'Chargement...';
  String? _backupMsg;

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    try {
      final dwg = await rust_api.getDwgConverterStatus();
      if (mounted) {
        setState(() => _dwgStatus = dwg);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _dwgStatus = 'Erreur statut DWG : $e');
      }
    }
  }

  Future<void> _runBackup() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final dbPath = '${dir.path}/${AppConstants.dbFileName}';
      final out = await rust_api.backupDatabaseNow(dbPath: dbPath);
      DiagnosticsService.instance.log('SQLITE', 'Backup WAL créé : $out');
      if (mounted) {
        setState(() => _backupMsg = 'Sauvegarde créée : $out');
      }
    } catch (e) {
      DiagnosticsService.instance.log('SQLITE', 'Erreur backup : $e');
      if (mounted) {
        setState(() => _backupMsg = 'Erreur sauvegarde : $e');
      }
    }
  }

  Future<void> _exportLogs() async {
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Exporter les logs de diagnostic',
      fileName: 'distocad_logs.txt',
      bytes: Uint8List(0),
    );
    final path = uri?.toFilePath();
    if (path == null || path.isEmpty) return;
    await DiagnosticsService.instance.exportToFile(path);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Logs exportés : $path')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final svc = DiagnosticsService.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Logs & Diagnostic'),
        actions: [
          IconButton(
            tooltip: 'Exporter les logs',
            onPressed: _exportLogs,
            icon: const Icon(Icons.download),
          ),
          IconButton(
            tooltip: 'Effacer',
            onPressed: svc.clear,
            icon: const Icon(Icons.delete_sweep),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'État Système',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Text('Convertisseur DWG : $_dwgStatus'),
                    const Text('SQLite : Mode WAL activé (5 sauvegardes glissantes)'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: _runBackup,
                          icon: const Icon(Icons.backup, size: 16),
                          label: const Text('Sauvegarder la base maintenant'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _exportLogs,
                          icon: const Icon(Icons.file_download, size: 16),
                          label: const Text('Exporter les logs (.txt)'),
                        ),
                      ],
                    ),
                    if (_backupMsg != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _backupMsg!,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Journal en direct (trames DISTO X4, Bluetooth, exports)',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Card(
                child: ListenableBuilder(
                  listenable: svc,
                  builder: (context, _) {
                    final list = svc.entries.reversed.toList();
                    if (list.isEmpty) {
                      return const Center(
                        child: Text('Aucun événement enregistré pour le moment.'),
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.all(8),
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, i) {
                        final e = list[i];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text(
                            e.formatLine(),
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
