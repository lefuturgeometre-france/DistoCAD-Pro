import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import 'settings_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _settings = SettingsService.instance;
  late final TextEditingController _hiCtrl;
  late final TextEditingController _htCtrl;
  late final TextEditingController _prefixCtrl;
  late final TextEditingController _stepCtrl;
  late final TextEditingController _helmertTolCtrl;
  late final TextEditingController _stakeoutTolCtrl;
  late final TextEditingController _bubbleTolCtrl;
  late final TextEditingController _wallThickCtrl;
  late final TextEditingController _exportDirCtrl;

  @override
  void initState() {
    super.initState();
    _hiCtrl = TextEditingController(
        text: _settings.defaultInstrumentHeight.toStringAsFixed(2));
    _htCtrl = TextEditingController(
        text: _settings.defaultTargetHeight.toStringAsFixed(2));
    _prefixCtrl = TextEditingController(text: _settings.pointPrefix);
    _stepCtrl = TextEditingController(text: _settings.pointStep.toString());
    _helmertTolCtrl =
        TextEditingController(text: _settings.helmertToleranceMm.toStringAsFixed(1));
    _stakeoutTolCtrl =
        TextEditingController(text: _settings.stakeoutToleranceMm.toStringAsFixed(1));
    _bubbleTolCtrl =
        TextEditingController(text: _settings.bubbleToleranceDeg.toStringAsFixed(1));
    _wallThickCtrl = TextEditingController(
        text: _settings.defaultWallThicknessCm.toStringAsFixed(1));
    _exportDirCtrl = TextEditingController(text: _settings.defaultExportDir);
  }

  @override
  void dispose() {
    _hiCtrl.dispose();
    _htCtrl.dispose();
    _prefixCtrl.dispose();
    _stepCtrl.dispose();
    _helmertTolCtrl.dispose();
    _stakeoutTolCtrl.dispose();
    _bubbleTolCtrl.dispose();
    _wallThickCtrl.dispose();
    _exportDirCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveNumericFields() async {
    _settings.defaultInstrumentHeight =
        double.tryParse(_hiCtrl.text.replaceAll(',', '.')) ??
            _settings.defaultInstrumentHeight;
    _settings.defaultTargetHeight =
        double.tryParse(_htCtrl.text.replaceAll(',', '.')) ??
            _settings.defaultTargetHeight;
    final p = _prefixCtrl.text.trim();
    if (p.isNotEmpty) _settings.pointPrefix = p;
    _settings.pointStep =
        (int.tryParse(_stepCtrl.text.trim()) ?? _settings.pointStep)
            .clamp(1, 100);
    _settings.helmertToleranceMm =
        double.tryParse(_helmertTolCtrl.text.replaceAll(',', '.')) ??
            _settings.helmertToleranceMm;
    _settings.stakeoutToleranceMm =
        double.tryParse(_stakeoutTolCtrl.text.replaceAll(',', '.')) ??
            _settings.stakeoutToleranceMm;
    _settings.bubbleToleranceDeg =
        double.tryParse(_bubbleTolCtrl.text.replaceAll(',', '.')) ??
            _settings.bubbleToleranceDeg;
    _settings.defaultWallThicknessCm =
        (double.tryParse(_wallThickCtrl.text.replaceAll(',', '.')) ??
                _settings.defaultWallThicknessCm)
            .clamp(1.0, 200.0);
    _settings.defaultExportDir = _exportDirCtrl.text.trim();
    await _settings.save();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paramètres enregistrés.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('Paramètres DistoCAD Pro'),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton.icon(
                  onPressed: _saveNumericFields,
                  icon: const Icon(Icons.save, size: 18),
                  label: const Text('Enregistrer'),
                ),
              ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _sectionHeader(context, Icons.palette_outlined, '1. Apparence'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Thème de l\'interface',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      SegmentedButton<AppThemeStyle>(
                        segments: const [
                          ButtonSegment(
                            value: AppThemeStyle.dark,
                            icon: Icon(Icons.dark_mode, size: 16),
                            label: Text('Sombre'),
                          ),
                          ButtonSegment(
                            value: AppThemeStyle.light,
                            icon: Icon(Icons.light_mode, size: 16),
                            label: Text('Clair'),
                          ),
                          ButtonSegment(
                            value: AppThemeStyle.sunlight,
                            icon: Icon(Icons.wb_sunny, size: 16),
                            label: Text('Plein Soleil'),
                          ),
                        ],
                        selected: {_settings.themeStyle},
                        onSelectionChanged: (s) =>
                            _settings.setThemeStyle(s.first),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Taille du texte sur le plan : ${_settings.planTextSize.toStringAsFixed(0)} pt',
                            ),
                          ),
                          SizedBox(
                            width: 180,
                            child: Slider(
                              value: _settings.planTextSize,
                              min: 8,
                              max: 18,
                              divisions: 10,
                              onChanged: (v) {
                                _settings.planTextSize = v;
                                _settings.save();
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _sectionHeader(
                  context, Icons.bluetooth, '2. Appareils & Connexion Auto'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Connexion automatique au démarrage'),
                        subtitle: const Text(
                            'Reconnecte automatiquement le DISTO par défaut dès qu\'il est à portée.'),
                        value: _settings.autoConnectOnStartup,
                        onChanged: (v) {
                          _settings.autoConnectOnStartup = v;
                          _settings.save();
                        },
                      ),
                      const Divider(),
                      Text(
                        'Appareils enregistrés (${_settings.savedDevices.length})',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      if (_settings.savedDevices.isEmpty)
                        const Text(
                          'Aucun DISTO enregistré pour le moment. Connectez un appareil depuis le menu Connexion pour l\'enregistrer.',
                          style: TextStyle(fontSize: 12),
                        )
                      else
                        ..._settings.savedDevices.map(
                          (d) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              d.isDefault
                                  ? Icons.star
                                  : Icons.bluetooth_connected,
                              color: d.isDefault ? Colors.amber : null,
                            ),
                            title: Text(d.name),
                            subtitle: Text(d.mac,
                                style: const TextStyle(
                                    fontFamily: 'monospace', fontSize: 12)),
                            trailing: Wrap(
                              spacing: 4,
                              children: [
                                if (!d.isDefault)
                                  TextButton(
                                    onPressed: () =>
                                        _settings.setDefaultDevice(d.mac),
                                    child: const Text('Par défaut'),
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      size: 20),
                                  onPressed: () =>
                                      _settings.removeDevice(d.mac),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _sectionHeader(
                  context, Icons.straighten, '3. Unités & Précision'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Longueurs',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      SegmentedButton<LengthUnit>(
                        segments: const [
                          ButtonSegment(value: LengthUnit.m, label: Text('m')),
                          ButtonSegment(
                              value: LengthUnit.cm, label: Text('cm')),
                          ButtonSegment(
                              value: LengthUnit.mm, label: Text('mm')),
                          ButtonSegment(
                              value: LengthUnit.ftIn, label: Text('ft/in')),
                        ],
                        selected: {_settings.lengthUnit},
                        onSelectionChanged: (s) {
                          _settings.lengthUnit = s.first;
                          _settings.save();
                        },
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text('Décimales : ',
                              style: TextStyle(fontWeight: FontWeight.w600)),
                          ChoiceChip(
                            label: const Text('2 décimales'),
                            selected: _settings.decimals == 2,
                            onSelected: (_) {
                              _settings.decimals = 2;
                              _settings.save();
                            },
                          ),
                          ChoiceChip(
                            label: const Text('3 décimales'),
                            selected: _settings.decimals == 3,
                            onSelected: (_) {
                              _settings.decimals = 3;
                              _settings.save();
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 16,
                        runSpacing: 12,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Surfaces',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w600)),
                              const SizedBox(height: 6),
                              SegmentedButton<AreaUnit>(
                                segments: const [
                                  ButtonSegment(
                                      value: AreaUnit.m2, label: Text('m²')),
                                  ButtonSegment(
                                      value: AreaUnit.sqFt,
                                      label: Text('sq ft')),
                                ],
                                selected: {_settings.areaUnit},
                                onSelectionChanged: (s) {
                                  _settings.areaUnit = s.first;
                                  _settings.save();
                                },
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Angles',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w600)),
                              const SizedBox(height: 6),
                              SegmentedButton<AngleUnit>(
                                segments: const [
                                  ButtonSegment(
                                      value: AngleUnit.degrees,
                                      label: Text('Degrés (°)')),
                                  ButtonSegment(
                                      value: AngleUnit.gon,
                                      label: Text('Grades (gon)')),
                                ],
                                selected: {_settings.angleUnit},
                                onSelectionChanged: (s) {
                                  _settings.angleUnit = s.first;
                                  _settings.save();
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Afficher les pentes en %'),
                        value: _settings.slopeInPercent,
                        onChanged: (v) {
                          _settings.slopeInPercent = v;
                          _settings.save();
                        },
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _sectionHeader(context, Icons.engineering_outlined,
                  '4. Paramètres Chantier'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _hiCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Hauteur appareil hi (m)',
                                border: OutlineInputBorder(),
                              ),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _htCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Hauteur cible ht (m)',
                                border: OutlineInputBorder(),
                              ),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _prefixCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Préfixe points',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _stepCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Pas incrément',
                                border: OutlineInputBorder(),
                              ),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _wallThickCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Épaisseur de mur par défaut (cm)',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _helmertTolCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Tolérance Helmert (mm)',
                                border: OutlineInputBorder(),
                              ),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _stakeoutTolCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Tolérance Implantation (mm)',
                                border: OutlineInputBorder(),
                              ),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              controller: _bubbleTolCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Tolérance Bulle P2P (°)',
                                border: OutlineInputBorder(),
                              ),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Retour sonore (bip à la mesure)'),
                        value: _settings.soundFeedbackEnabled,
                        onChanged: (v) {
                          _settings.soundFeedbackEnabled = v;
                          _settings.save();
                        },
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Vibration haptique (mobile)'),
                        value: _settings.hapticFeedbackEnabled,
                        onChanged: (v) {
                          _settings.hapticFeedbackEnabled = v;
                          _settings.save();
                        },
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                            'Écran toujours allumé (Wakelock chantier)'),
                        value: _settings.keepScreenOn,
                        onChanged: (v) async {
                          _settings.keepScreenOn = v;
                          await _settings.applyWakelock();
                          await _settings.save();
                        },
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _exportDirCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Dossier d\'export par défaut',
                                hintText: 'Documents/DistoCAD (par défaut)',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filledTonal(
                            tooltip: 'Choisir un dossier',
                            onPressed: () async {
                              final dirUri =
                                  await FilePicker.pickDirectory();
                              final dir = dirUri?.toFilePath();
                              if (dir != null && dir.isNotEmpty) {
                                _exportDirCtrl.text = dir;
                                await _saveNumericFields();
                              }
                            },
                            icon: const Icon(Icons.folder_open),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Sauvegarde automatique : toutes les ${_settings.autoBackupIntervalMin} min',
                            ),
                          ),
                          DropdownButton<int>(
                            value: _settings.autoBackupIntervalMin,
                            items: const [1, 2, 5, 10, 15, 30]
                                .map((m) => DropdownMenuItem(
                                    value: m, child: Text('$m min')))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                _settings.autoBackupIntervalMin = v;
                                _settings.save();
                              }
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }

  Widget _sectionHeader(BuildContext context, IconData icon, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text(
            title,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}
