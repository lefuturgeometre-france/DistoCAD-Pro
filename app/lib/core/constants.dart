class TachymeterCodeItem {
  final String shortcut;
  final String code;
  final String label;
  final bool needsParam;
  final String? paramHint;

  const TachymeterCodeItem({
    required this.shortcut,
    required this.code,
    required this.label,
    this.needsParam = false,
    this.paramHint,
  });
}

class TachymeterCategory {
  final String shortcut;
  final String title;
  final List<TachymeterCodeItem> items;

  const TachymeterCategory({
    required this.shortcut,
    required this.title,
    required this.items,
  });
}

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

  /// 3rd digit: Action / Statut
  static const List<(String digit, String label)> numericActions = [
    ('0', 'Début'),
    ('1', 'Inter.'),
    ('2', 'Fin'),
    ('3', 'Clôture'),
    ('4', 'Symbole'),
  ];

  /// 4th digit: Géométrie
  static const List<(String digit, String label)> numericGeometries = [
    ('1', 'Arc / Courbe'),
    ('2', 'Ligne droite'),
    ('3', 'Objet 2 pts'),
    ('4', 'Objet 3 pts'),
  ];

  static const List<TachymeterCategory> tachymeterMenu = [
    TachymeterCategory(
      shortcut: '0',
      title: 'Dessin libre',
      items: [
        TachymeterCodeItem(shortcut: '01', code: 'LIBRE_LIGNE', label: 'Ligne libre'),
        TachymeterCodeItem(shortcut: '02', code: 'LIBRE_ARC', label: 'Arc libre'),
      ],
    ),
    TachymeterCategory(
      shortcut: '1',
      title: 'Voirie & Sols',
      items: [
        TachymeterCodeItem(shortcut: '11', code: 'BORD_G', label: 'Bordure Gauche'),
        TachymeterCodeItem(shortcut: '12', code: 'BORD_D', label: 'Bordure Droite'),
        TachymeterCodeItem(shortcut: '13', code: 'CANIV', label: 'Caniveau'),
        TachymeterCodeItem(shortcut: '14', code: 'FE', label: 'Fil d\'eau'),
        TachymeterCodeItem(shortcut: '15', code: 'BITUME', label: 'Bitume / Enrobé'),
        TachymeterCodeItem(shortcut: '16', code: 'TROT', label: 'Trottoir'),
        TachymeterCodeItem(shortcut: '17', code: 'AXE', label: 'Axe chaussée'),
      ],
    ),
    TachymeterCategory(
      shortcut: '2',
      title: 'Bâti & Clôtures',
      items: [
        TachymeterCodeItem(shortcut: '21', code: 'MUR', label: 'Mur'),
        TachymeterCodeItem(shortcut: '22', code: 'FAC', label: 'Façade'),
        TachymeterCodeItem(shortcut: '23', code: 'OUV', label: 'Ouverture / Porte'),
        TachymeterCodeItem(shortcut: '24', code: 'CLOT', label: 'Clôture'),
        TachymeterCodeItem(shortcut: '25', code: 'POT', label: 'Pilier / Poteau'),
        TachymeterCodeItem(shortcut: '26', code: 'ESC', label: 'Escalier'),
      ],
    ),
    TachymeterCategory(
      shortcut: '3',
      title: 'Végétation',
      items: [
        TachymeterCodeItem(shortcut: '31', code: 'HERBE', label: 'Herbe / Pelouse'),
        TachymeterCodeItem(shortcut: '32', code: 'JARD', label: 'Jardin / Massif'),
        TachymeterCodeItem(shortcut: '33', code: 'HAIE', label: 'Haie'),
        TachymeterCodeItem(
          shortcut: '34',
          code: 'ARBRE',
          label: 'Arbre',
          needsParam: true,
          paramHint: 'Diamètre (m)',
        ),
        TachymeterCodeItem(shortcut: '35', code: 'TAL_H', label: 'Talus haut'),
        TachymeterCodeItem(shortcut: '36', code: 'TAL_B', label: 'Talus bas'),
      ],
    ),
    TachymeterCategory(
      shortcut: '4',
      title: 'Réseaux & Mobilier',
      items: [
        TachymeterCodeItem(
          shortcut: '41',
          code: 'PLAQ2',
          label: 'Plaque 2 pts',
          needsParam: true,
          paramHint: 'Largeur (m)',
        ),
        TachymeterCodeItem(shortcut: '42', code: 'PLAQ3', label: 'Plaque 3 pts'),
        TachymeterCodeItem(shortcut: '43', code: 'REG2', label: 'Regard circ.'),
        TachymeterCodeItem(
          shortcut: '44',
          code: 'COFF',
          label: 'Coffret 2/3 pts',
          needsParam: true,
          paramHint: 'Largeur (m)',
        ),
        TachymeterCodeItem(shortcut: '45', code: 'CAND', label: 'Candélabre'),
        TachymeterCodeItem(shortcut: '46', code: 'BAC', label: 'Bouche à clé'),
      ],
    ),
  ];

  static const String sysLayerPoints = 'SYS_POINTS';
  static const String sysLayerNumbers = 'SYS_NUMBERS';
  static const String sysLayerAltitudes = 'SYS_ALTITUDES';
  static const String sysLayerStations = 'SYS_STATIONS';
  static const String sysLayerSightlines = 'SYS_SIGHTLINES';
  static const String sysLayerReferences = 'SYS_REFERENCES';
  static const String sysLayerManual = 'MANUEL';
}
