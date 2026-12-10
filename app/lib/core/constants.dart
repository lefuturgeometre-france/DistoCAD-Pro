class AppConstants {
  static const String appName = 'DistoCAD Pro';
  static const String dbFileName = 'distocad_pro.sqlite';

  static const double defaultStationX = 1000.0;
  static const double defaultStationY = 1000.0;
  static const double defaultStationZ = 100.0;
  static const double defaultInstrumentHeight = 1.50;
  static const double defaultTargetHeight = 1.50;

  static const List<String> measurementModes = ['plan', 'facade', '3d'];

  static const List<(String code, String label)> projectTypes = [
    ('PLAN_2D', 'Plan 2D'),
    ('FACADE', 'Façade'),
    ('RELEVE_3D', 'Relevé 3D'),
    ('COMPLET', 'Projet Complet'),
  ];

  static const List<(String mode, String label)> surveyModes = [
    ('PLAN', 'Plan 2D'),
    ('FACADE', 'Façade'),
    ('3D', 'Relevé 3D'),
  ];

  static const List<String> commonCodes = [
    'MUR',
    'BORD',
    'CLOT',
    'ARBRE',
    'REG',
    'OUV',
  ];

  static const List<(String mod, String desc)> codingModifiers = [
    ('D', 'Début'),
    ('I', 'Inter.'),
    ('F', 'Fin'),
    ('C', 'Clôture'),
    ('A', 'Arc'),
    ('S', 'Symbole'),
  ];

  static const String sysLayerPoints = 'SYS_POINTS';
  static const String sysLayerNumbers = 'SYS_NUMBERS';
  static const String sysLayerAltitudes = 'SYS_ALTITUDES';
  static const String sysLayerStations = 'SYS_STATIONS';
  static const String sysLayerSightlines = 'SYS_SIGHTLINES';
}
