import 'dart:math' as math;

class SmartRoomOpeningModel {
  String id;
  String kind; // door_single, door_double, door_sliding, window, bay_window
  String label;
  double offsetFromStartM;
  double widthM;
  double heightM;
  double sillHeightM;
  bool swingInward;
  bool hingeLeft;
  int paneCount; // 1, 2, 3, 4 vantaux / vitres
  String openingType; // battante | coulissante | oscillo | fixe
  String note; // metadata for PDF

  SmartRoomOpeningModel({
    required this.id,
    required this.kind,
    required this.label,
    required this.offsetFromStartM,
    required this.widthM,
    required this.heightM,
    this.sillHeightM = 0.0,
    this.swingInward = true,
    this.hingeLeft = true,
    this.paneCount = 1,
    this.openingType = 'battante',
    this.note = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'label': label,
        'offset_from_start_m': offsetFromStartM,
        'width_m': widthM,
        'height_m': heightM,
        'sill_height_m': sillHeightM,
        'swing_inward': swingInward,
        'hinge_left': hingeLeft,
        'pane_count': paneCount,
        'opening_type': openingType,
        'note': note,
      };

  factory SmartRoomOpeningModel.fromJson(Map<String, dynamic> j) =>
      SmartRoomOpeningModel(
        id: j['id'] as String? ?? 'O1',
        kind: j['kind'] as String? ?? 'door_single',
        label: j['label'] as String? ?? 'Porte',
        offsetFromStartM:
            (j['offset_from_start_m'] as num?)?.toDouble() ?? 0.5,
        widthM: (j['width_m'] as num?)?.toDouble() ?? 0.9,
        heightM: (j['height_m'] as num?)?.toDouble() ?? 2.04,
        sillHeightM: (j['sill_height_m'] as num?)?.toDouble() ?? 0.0,
        swingInward: j['swing_inward'] as bool? ?? true,
        hingeLeft: j['hinge_left'] as bool? ?? true,
        paneCount: (j['pane_count'] as num?)?.toInt() ?? 1,
        openingType: j['opening_type'] as String? ?? 'battante',
        note: j['note'] as String? ?? '',
      );
}

class SmartRoomWallModel {
  String id;
  double x1;
  double y1;
  double x2;
  double y2;
  double thicknessM;
  String wallType; // porteur | cloison
  String material; // Placo | Béton | Brique | Parpaing | Bois | Pierre
  double heightStartM; // left corner height (for sloped ceilings / sous-pentes)
  double heightEndM; // right corner height
  String sideBMaterial;
  String sideBNote;
  String note;
  bool isMeasured;
  bool isLocked;
  List<SmartRoomOpeningModel> openings;

  SmartRoomWallModel({
    required this.id,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    this.thicknessM = 0.15,
    this.wallType = 'porteur',
    this.material = 'Placo',
    this.heightStartM = 2.50,
    this.heightEndM = 2.50,
    this.sideBMaterial = 'Placo',
    this.sideBNote = '',
    this.note = '',
    this.isMeasured = true,
    bool? isLocked,
    List<SmartRoomOpeningModel>? openings,
  })  : isLocked = isLocked ?? isMeasured,
        openings = openings ?? [];

  double get lengthM => math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));

  double get grossElevationAreaM2 => lengthM * (heightStartM + heightEndM) / 2.0;

  double get slopeDeg => lengthM > 1e-4
      ? math.atan2((heightEndM - heightStartM).abs(), lengthM) * 180.0 / math.pi
      : 0.0;

  Map<String, dynamic> toJson() => {
        'id': id,
        'x1': x1,
        'y1': y1,
        'x2': x2,
        'y2': y2,
        'thickness_m': thicknessM,
        'wall_type': wallType,
        'material': material,
        'height_start_m': heightStartM,
        'height_end_m': heightEndM,
        'side_b_material': sideBMaterial,
        'side_b_note': sideBNote,
        'note': note,
        'is_measured': isMeasured,
        'is_locked': isLocked,
        'openings': openings.map((o) => o.toJson()).toList(),
      };

  factory SmartRoomWallModel.fromJson(Map<String, dynamic> j) =>
      SmartRoomWallModel(
        id: j['id'] as String? ?? 'W1',
        x1: (j['x1'] as num?)?.toDouble() ?? 0.0,
        y1: (j['y1'] as num?)?.toDouble() ?? 0.0,
        x2: (j['x2'] as num?)?.toDouble() ?? 0.0,
        y2: (j['y2'] as num?)?.toDouble() ?? 0.0,
        thicknessM: (j['thickness_m'] as num?)?.toDouble() ?? 0.15,
        wallType: j['wall_type'] as String? ?? 'porteur',
        material: j['material'] as String? ?? 'Placo',
        heightStartM: (j['height_start_m'] as num?)?.toDouble() ?? 2.50,
        heightEndM: (j['height_end_m'] as num?)?.toDouble() ?? 2.50,
        sideBMaterial: j['side_b_material'] as String? ?? 'Placo',
        sideBNote: j['side_b_note'] as String? ?? '',
        note: j['note'] as String? ?? '',
        isMeasured: j['is_measured'] as bool? ?? true,
        isLocked: j['is_locked'] as bool?,
        openings: (j['openings'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(SmartRoomOpeningModel.fromJson)
            .toList(),
      );
}

class SmartRoomCeilingZoneModel {
  String id;
  String label;
  String zoneType; // flat | false_ceiling | sloped
  double widthM;
  double depthM;
  double heightLowM;
  double heightHighM;

  SmartRoomCeilingZoneModel({
    required this.id,
    required this.label,
    required this.zoneType,
    required this.widthM,
    required this.depthM,
    required this.heightLowM,
    required this.heightHighM,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'zone_type': zoneType,
        'width_m': widthM,
        'depth_m': depthM,
        'height_low_m': heightLowM,
        'height_high_m': heightHighM,
      };

  factory SmartRoomCeilingZoneModel.fromJson(Map<String, dynamic> j) =>
      SmartRoomCeilingZoneModel(
        id: j['id'] as String? ?? 'Z1',
        label: j['label'] as String? ?? 'Zone',
        zoneType: j['zone_type'] as String? ?? 'sloped',
        widthM: (j['width_m'] as num?)?.toDouble() ?? 2.0,
        depthM: (j['depth_m'] as num?)?.toDouble() ?? 1.5,
        heightLowM: (j['height_low_m'] as num?)?.toDouble() ?? 1.0,
        heightHighM: (j['height_high_m'] as num?)?.toDouble() ?? 2.5,
      );
}

class SmartRoomDiagonalModel {
  String id;
  int fromCorner;
  int toCorner;
  double measuredLengthM;
  double theoreticalLengthM;
  double errorMm;

  SmartRoomDiagonalModel({
    required this.id,
    required this.fromCorner,
    required this.toCorner,
    required this.measuredLengthM,
    this.theoreticalLengthM = 0.0,
    this.errorMm = 0.0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'from_corner': fromCorner,
        'to_corner': toCorner,
        'measured_length_m': measuredLengthM,
        'theoretical_length_m': theoreticalLengthM,
        'error_mm': errorMm,
      };

  factory SmartRoomDiagonalModel.fromJson(Map<String, dynamic> j) =>
      SmartRoomDiagonalModel(
        id: j['id'] as String? ?? 'D1',
        fromCorner: (j['from_corner'] as num?)?.toInt() ?? 0,
        toCorner: (j['to_corner'] as num?)?.toInt() ?? 2,
        measuredLengthM:
            (j['measured_length_m'] as num?)?.toDouble() ?? 0.0,
        theoreticalLengthM:
            (j['theoretical_length_m'] as num?)?.toDouble() ?? 0.0,
        errorMm: (j['error_mm'] as num?)?.toDouble() ?? 0.0,
      );
}

class SmartRoomFreeNoteModel {
  String id;
  double x;
  double y;
  String text;

  SmartRoomFreeNoteModel({
    required this.id,
    required this.x,
    required this.y,
    required this.text,
  });

  Map<String, dynamic> toJson() => {'id': id, 'x': x, 'y': y, 'text': text};

  factory SmartRoomFreeNoteModel.fromJson(Map<String, dynamic> j) =>
      SmartRoomFreeNoteModel(
        id: j['id'] as String? ?? 'N1',
        x: (j['x'] as num?)?.toDouble() ?? 0.0,
        y: (j['y'] as num?)?.toDouble() ?? 0.0,
        text: j['text'] as String? ?? '',
      );
}

class SmartRoomModel {
  String id;
  int surveyId;
  String name;
  String layerType; // smart_room | plan_simple
  double ceilingHeightM;
  List<SmartRoomWallModel> walls;
  List<SmartRoomCeilingZoneModel> ceilingZones;
  List<SmartRoomDiagonalModel> diagonals;
  List<SmartRoomFreeNoteModel> freeNotes;
  double closureErrorMm;
  bool isLocked;

  SmartRoomModel({
    required this.id,
    required this.surveyId,
    required this.name,
    this.layerType = 'smart_room',
    this.ceilingHeightM = 2.50,
    List<SmartRoomWallModel>? walls,
    List<SmartRoomCeilingZoneModel>? ceilingZones,
    List<SmartRoomDiagonalModel>? diagonals,
    List<SmartRoomFreeNoteModel>? freeNotes,
    this.closureErrorMm = 0.0,
    this.isLocked = false,
  })  : walls = walls ?? [],
        ceilingZones = ceilingZones ?? [],
        diagonals = diagonals ?? [],
        freeNotes = freeNotes ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'survey_id': surveyId,
        'name': name,
        'layer_type': layerType,
        'ceiling_height_m': ceilingHeightM,
        'walls': walls.map((w) => w.toJson()).toList(),
        'ceiling_zones': ceilingZones.map((z) => z.toJson()).toList(),
        'diagonals': diagonals.map((d) => d.toJson()).toList(),
        'free_notes': freeNotes.map((n) => n.toJson()).toList(),
        'closure_error_mm': closureErrorMm,
        'is_locked': isLocked,
      };

  factory SmartRoomModel.fromJson(Map<String, dynamic> j) => SmartRoomModel(
        id: j['id'] as String? ?? 'R1',
        surveyId: (j['survey_id'] as num?)?.toInt() ?? 1,
        name: j['name'] as String? ?? 'Pièce 1',
        layerType: j['layer_type'] as String? ?? 'smart_room',
        ceilingHeightM: (j['ceiling_height_m'] as num?)?.toDouble() ?? 2.50,
        walls: (j['walls'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(SmartRoomWallModel.fromJson)
            .toList(),
        ceilingZones: (j['ceiling_zones'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(SmartRoomCeilingZoneModel.fromJson)
            .toList(),
        diagonals: (j['diagonals'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(SmartRoomDiagonalModel.fromJson)
            .toList(),
        freeNotes: (j['free_notes'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(SmartRoomFreeNoteModel.fromJson)
            .toList(),
        closureErrorMm: (j['closure_error_mm'] as num?)?.toDouble() ?? 0.0,
        isLocked: j['is_locked'] as bool? ?? false,
      );
}
