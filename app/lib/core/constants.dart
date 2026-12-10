class AppConstants {
  static const String appName = 'DistoCAD Pro';
  static const String dbFileName = 'distocad_pro.sqlite';

  static const double defaultStationX = 1000.0;
  static const double defaultStationY = 1000.0;
  static const double defaultStationZ = 100.0;
  static const double defaultInstrumentHeight = 1.50;
  static const double defaultTargetHeight = 1.50;

  static const List<String> measurementModes = ['plan', 'facade', '3d'];
  static const List<String> commonCodes = [
    'MUR',
    'ANG',
    'FEN',
    'POR',
    'SOL',
    'PLAF',
    'POTEAU',
    'AXE',
  ];
}
