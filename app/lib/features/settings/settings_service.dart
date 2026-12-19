import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app_theme.dart';
import '../../core/constants.dart';

enum LengthUnit { m, cm, mm, ftIn }

enum AreaUnit { m2, sqFt }

enum AngleUnit { degrees, gon }

class SavedDistoDevice {
  final String name;
  final String mac;
  final bool isDefault;

  const SavedDistoDevice({
    required this.name,
    required this.mac,
    this.isDefault = false,
  });

  SavedDistoDevice copyWith({String? name, String? mac, bool? isDefault}) {
    return SavedDistoDevice(
      name: name ?? this.name,
      mac: mac ?? this.mac,
      isDefault: isDefault ?? this.isDefault,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'mac': mac,
        'isDefault': isDefault,
      };

  factory SavedDistoDevice.fromJson(Map<String, dynamic> j) => SavedDistoDevice(
        name: j['name'] as String? ?? 'Leica DISTO',
        mac: j['mac'] as String? ?? '',
        isDefault: j['isDefault'] as bool? ?? false,
      );
}

class SettingsService extends ChangeNotifier {
  SettingsService._();
  static final SettingsService instance = SettingsService._();

  static const _hardwareCmd = MethodChannel('distocad/hardware_cmd');

  // 1. Apparence
  AppThemeStyle themeStyle = AppThemeStyle.dark;
  double planTextSize = 11.0;

  // 2. Appareils & Connexion Auto
  List<SavedDistoDevice> savedDevices = [];
  bool autoConnectOnStartup = true;

  // 3. Unités & Précision
  LengthUnit lengthUnit = LengthUnit.m;
  int decimals = 3;
  AreaUnit areaUnit = AreaUnit.m2;
  AngleUnit angleUnit = AngleUnit.degrees;
  bool slopeInPercent = true;

  // 4. Paramètres Chantier
  double defaultInstrumentHeight = AppConstants.defaultInstrumentHeight;
  double defaultTargetHeight = AppConstants.defaultTargetHeight;
  double defaultWallThicknessCm = 15.0;
  String pointPrefix = 'P';
  int pointStep = 1;
  double helmertToleranceMm = 5.0;
  double stakeoutToleranceMm = 5.0;
  double bubbleToleranceDeg = 1.5;
  bool soundFeedbackEnabled = true;
  bool hapticFeedbackEnabled = true;
  bool keepScreenOn = true;
  String defaultExportDir = '';
  int autoBackupIntervalMin = 5;

  bool _loaded = false;
  bool get isLoaded => _loaded;

  Future<File> _settingsFile() async {
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}${Platform.pathSeparator}distocad_settings.json');
  }

  Future<void> load() async {
    try {
      final f = await _settingsFile();
      if (await f.exists()) {
        final raw = await f.readAsString();
        final map = jsonDecode(raw) as Map<String, dynamic>;
        themeStyle = _parseTheme(map['themeStyle'] as String?);
        planTextSize = (map['planTextSize'] as num?)?.toDouble() ?? 11.0;
        final devs = map['savedDevices'] as List<dynamic>? ?? const [];
        savedDevices = devs
            .whereType<Map<String, dynamic>>()
            .map(SavedDistoDevice.fromJson)
            .where((d) => d.mac.isNotEmpty)
            .toList();
        autoConnectOnStartup = map['autoConnectOnStartup'] as bool? ?? true;
        lengthUnit = _parseLengthUnit(map['lengthUnit'] as String?);
        decimals = ((map['decimals'] as num?)?.toInt() ?? 3).clamp(2, 3);
        areaUnit = _parseAreaUnit(map['areaUnit'] as String?);
        angleUnit = _parseAngleUnit(map['angleUnit'] as String?);
        slopeInPercent = map['slopeInPercent'] as bool? ?? true;
        defaultInstrumentHeight =
            (map['defaultInstrumentHeight'] as num?)?.toDouble() ??
                AppConstants.defaultInstrumentHeight;
        defaultTargetHeight =
            (map['defaultTargetHeight'] as num?)?.toDouble() ??
                AppConstants.defaultTargetHeight;
        defaultWallThicknessCm =
            ((map['defaultWallThicknessCm'] as num?)?.toDouble() ?? 15.0)
                .clamp(1.0, 200.0);
        pointPrefix = map['pointPrefix'] as String? ?? 'P';
        pointStep = ((map['pointStep'] as num?)?.toInt() ?? 1).clamp(1, 100);
        helmertToleranceMm =
            (map['helmertToleranceMm'] as num?)?.toDouble() ?? 5.0;
        stakeoutToleranceMm =
            (map['stakeoutToleranceMm'] as num?)?.toDouble() ?? 5.0;
        bubbleToleranceDeg =
            (map['bubbleToleranceDeg'] as num?)?.toDouble() ?? 1.5;
        soundFeedbackEnabled = map['soundFeedbackEnabled'] as bool? ?? true;
        hapticFeedbackEnabled = map['hapticFeedbackEnabled'] as bool? ?? true;
        keepScreenOn = map['keepScreenOn'] as bool? ?? true;
        defaultExportDir = map['defaultExportDir'] as String? ?? '';
        autoBackupIntervalMin =
            ((map['autoBackupIntervalMin'] as num?)?.toInt() ?? 5)
                .clamp(1, 60);
      }
    } catch (_) {
      // Fallback safely to defaults if settings file is missing or unreadable.
    }
    _loaded = true;
    await applyWakelock();
    notifyListeners();
  }

  Future<void> save() async {
    try {
      final f = await _settingsFile();
      final map = {
        'themeStyle': themeStyle.name,
        'planTextSize': planTextSize,
        'savedDevices': savedDevices.map((d) => d.toJson()).toList(),
        'autoConnectOnStartup': autoConnectOnStartup,
        'lengthUnit': lengthUnit.name,
        'decimals': decimals,
        'areaUnit': areaUnit.name,
        'angleUnit': angleUnit.name,
        'slopeInPercent': slopeInPercent,
        'defaultInstrumentHeight': defaultInstrumentHeight,
        'defaultTargetHeight': defaultTargetHeight,
        'defaultWallThicknessCm': defaultWallThicknessCm,
        'pointPrefix': pointPrefix,
        'pointStep': pointStep,
        'helmertToleranceMm': helmertToleranceMm,
        'stakeoutToleranceMm': stakeoutToleranceMm,
        'bubbleToleranceDeg': bubbleToleranceDeg,
        'soundFeedbackEnabled': soundFeedbackEnabled,
        'hapticFeedbackEnabled': hapticFeedbackEnabled,
        'keepScreenOn': keepScreenOn,
        'defaultExportDir': defaultExportDir,
        'autoBackupIntervalMin': autoBackupIntervalMin,
      };
      await f.writeAsString(const JsonEncoder.withIndent('  ').convert(map));
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setThemeStyle(AppThemeStyle style) async {
    themeStyle = style;
    await save();
  }

  Future<void> saveDistoDevice(String name, String mac,
      {bool makeDefault = true}) async {
    if (mac.isEmpty) return;
    final cleanName = name.isEmpty ? 'Leica DISTO' : name;
    final updated = <SavedDistoDevice>[];
    bool found = false;
    for (final d in savedDevices) {
      if (d.mac.toUpperCase() == mac.toUpperCase()) {
        found = true;
        updated.add(d.copyWith(
          name: cleanName,
          isDefault: makeDefault ? true : d.isDefault,
        ));
      } else {
        updated.add(makeDefault ? d.copyWith(isDefault: false) : d);
      }
    }
    if (!found) {
      updated.add(SavedDistoDevice(
        name: cleanName,
        mac: mac,
        isDefault: makeDefault || updated.isEmpty,
      ));
    }
    savedDevices = updated;
    await save();
  }

  Future<void> setDefaultDevice(String mac) async {
    savedDevices = [
      for (final d in savedDevices)
        d.copyWith(isDefault: d.mac.toUpperCase() == mac.toUpperCase()),
    ];
    await save();
  }

  Future<void> removeDevice(String mac) async {
    savedDevices = savedDevices
        .where((d) => d.mac.toUpperCase() != mac.toUpperCase())
        .toList();
    if (savedDevices.isNotEmpty && !savedDevices.any((d) => d.isDefault)) {
      savedDevices[0] = savedDevices[0].copyWith(isDefault: true);
    }
    await save();
  }

  SavedDistoDevice? get defaultDevice {
    for (final d in savedDevices) {
      if (d.isDefault) return d;
    }
    return savedDevices.isNotEmpty ? savedDevices.first : null;
  }

  Future<void> applyWakelock() async {
    try {
      await _hardwareCmd.invokeMethod('setWakelock', {'enabled': keepScreenOn});
    } catch (_) {}
  }

  Future<void> playMeasurementFeedback() async {
    if (hapticFeedbackEnabled) {
      try {
        await HapticFeedback.mediumImpact();
      } catch (_) {}
    }
    if (soundFeedbackEnabled) {
      try {
        await SystemSound.play(SystemSoundType.click);
      } catch (_) {}
      try {
        await _hardwareCmd.invokeMethod('playBeep');
      } catch (_) {}
    }
  }

  // --- Formatting helpers ---
  String formatLength(double meters) {
    switch (lengthUnit) {
      case LengthUnit.m:
        return '${meters.toStringAsFixed(decimals)} m';
      case LengthUnit.cm:
        final cmDecimals = (decimals - 2).clamp(0, 2);
        return '${(meters * 100.0).toStringAsFixed(cmDecimals)} cm';
      case LengthUnit.mm:
        return '${(meters * 1000.0).toStringAsFixed(0)} mm';
      case LengthUnit.ftIn:
        final totalInches = meters / 0.0254;
        final feet = totalInches ~/ 12;
        final inches = totalInches - feet * 12;
        return "$feet' ${inches.toStringAsFixed(1)}\"";
    }
  }

  String formatArea(double areaM2) {
    switch (areaUnit) {
      case AreaUnit.m2:
        return '${areaM2.toStringAsFixed(2)} m²';
      case AreaUnit.sqFt:
        return '${(areaM2 * 10.7639104).toStringAsFixed(2)} sq ft';
    }
  }

  String formatAngle(double deg) {
    switch (angleUnit) {
      case AngleUnit.degrees:
        return '${deg.toStringAsFixed(decimals)}°';
      case AngleUnit.gon:
        return '${(deg * 10.0 / 9.0).toStringAsFixed(decimals)} gon';
    }
  }

  static AppThemeStyle _parseTheme(String? v) => switch (v) {
        'light' => AppThemeStyle.light,
        'sunlight' => AppThemeStyle.sunlight,
        _ => AppThemeStyle.dark,
      };

  static LengthUnit _parseLengthUnit(String? v) => switch (v) {
        'cm' => LengthUnit.cm,
        'mm' => LengthUnit.mm,
        'ftIn' => LengthUnit.ftIn,
        _ => LengthUnit.m,
      };

  static AreaUnit _parseAreaUnit(String? v) =>
      v == 'sqFt' ? AreaUnit.sqFt : AreaUnit.m2;

  static AngleUnit _parseAngleUnit(String? v) =>
      v == 'gon' ? AngleUnit.gon : AngleUnit.degrees;
}
