import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/topo_api.dart' as rust_api;
import '../../src/rust/db/models.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';
import '../settings/settings_service.dart';

enum PhotoTool { select, dimension, rectangle, circle, text }

class PhotoAnnotationItem {
  String id;
  String kind; // dimension | rectangle | circle | text
  double x1; // normalized 0..1
  double y1;
  double x2;
  double y2;
  double? measuredLengthM;
  double? measuredWidthM;
  double? measuredHeightM;
  String text;

  PhotoAnnotationItem({
    required this.id,
    required this.kind,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    this.measuredLengthM,
    this.measuredWidthM,
    this.measuredHeightM,
    this.text = '',
  });

  double? get areaM2 {
    if (kind == 'rectangle' &&
        measuredWidthM != null &&
        measuredHeightM != null) {
      return measuredWidthM! * measuredHeightM!;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'x1': x1,
        'y1': y1,
        'x2': x2,
        'y2': y2,
        'measured_length_m': measuredLengthM,
        'measured_width_m': measuredWidthM,
        'measured_height_m': measuredHeightM,
        'text': text,
      };

  factory PhotoAnnotationItem.fromJson(Map<String, dynamic> j) =>
      PhotoAnnotationItem(
        id: j['id'] as String? ?? 'A1',
        kind: j['kind'] as String? ?? 'dimension',
        x1: (j['x1'] as num?)?.toDouble() ?? 0.2,
        y1: (j['y1'] as num?)?.toDouble() ?? 0.2,
        x2: (j['x2'] as num?)?.toDouble() ?? 0.6,
        y2: (j['y2'] as num?)?.toDouble() ?? 0.2,
        measuredLengthM: (j['measured_length_m'] as num?)?.toDouble(),
        measuredWidthM: (j['measured_width_m'] as num?)?.toDouble(),
        measuredHeightM: (j['measured_height_m'] as num?)?.toDouble(),
        text: j['text'] as String? ?? '',
      );
}

class PhotoMeasureView extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const PhotoMeasureView({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  State<PhotoMeasureView> createState() => _PhotoMeasureViewState();
}

class _PhotoMeasureViewState extends State<PhotoMeasureView> {
  final GlobalKey _exportKey = GlobalKey();
  final TransformationController _transformCtrl = TransformationController();
  ProjectPhotoDto? _selectedPhoto;
  PhotoTool _tool = PhotoTool.dimension;
  List<PhotoAnnotationItem> _items = [];

  Future<void> _deleteSelectedPhoto() async {
    final p = _selectedPhoto;
    if (p == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer la photo ?'),
        content: Text(p.caption.isEmpty ? 'Photo #${p.id}' : p.caption),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.controller.deletePhoto(p);
    final remaining = widget.controller.photos;
    if (remaining.isNotEmpty) {
      await _selectPhoto(remaining.first);
    } else if (mounted) {
      setState(() {
        _selectedPhoto = null;
        _items = [];
        _selectedItemId = null;
      });
    }
  }

  Future<void> _renameSelectedPhoto() async {
    final p = _selectedPhoto;
    if (p == null) return;
    final ctrl = TextEditingController(text: p.caption);
    final next = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renommer la photo'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nom / Légende'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (next == null || next.isEmpty) return;
    await widget.controller.renamePhoto(p, next);
    if (mounted) {
      setState(() {
        _selectedPhoto = widget.controller.photos
            .where((e) => e.id == p.id)
            .firstOrNull;
      });
    }
  }
  String? _selectedItemId;

  Offset? _dragStartNorm;
  Offset? _dragEndNorm;
  StreamSubscription<RawDistoMeasurement>? _measSub;

  @override
  void initState() {
    super.initState();
    if (widget.controller.photos.isNotEmpty) {
      _selectPhoto(widget.controller.photos.first);
    }
    _measSub = widget.hardware.measurementStream.listen(_onDistoMeasurement);
  }

  @override
  void dispose() {
    _measSub?.cancel();
    super.dispose();
  }

  Future<void> _selectPhoto(ProjectPhotoDto photo) async {
    _selectedPhoto = photo;
    _selectedItemId = null;
    try {
      final raw = await rust_api.loadPhotoAnnotations(photoId: photo.id);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List<dynamic>;
        _items = list
            .whereType<Map<String, dynamic>>()
            .map(PhotoAnnotationItem.fromJson)
            .toList();
      } else {
        _items = [];
      }
    } catch (_) {
      _items = [];
    }
    if (mounted) setState(() {});
  }

  Future<void> _saveAnnotations() async {
    final p = _selectedPhoto;
    if (p == null) return;
    await rust_api.savePhotoAnnotations(
      photoId: p.id,
      jsonData: jsonEncode(_items.map((e) => e.toJson()).toList()),
    );
  }

  void _onDistoMeasurement(RawDistoMeasurement m) {
    if (!mounted || m.slopeDistM <= 0 || _selectedItemId == null) return;
    final item = _items.where((e) => e.id == _selectedItemId).firstOrNull;
    if (item == null) return;
    setState(() {
      if (item.kind == 'dimension' || item.kind == 'circle') {
        item.measuredLengthM = m.slopeDistM;
      } else if (item.kind == 'rectangle') {
        if (item.measuredWidthM == null) {
          item.measuredWidthM = m.slopeDistM;
        } else if (item.measuredHeightM == null) {
          item.measuredHeightM = m.slopeDistM;
        } else {
          item.measuredWidthM = m.slopeDistM;
          item.measuredHeightM = null;
        }
      }
    });
    _saveAnnotations();
  }

  Future<void> _captureOrImportPhoto({required bool camera}) async {
    final project = widget.controller.activeProject;
    if (project == null) return;
    String? path;
    if (camera) {
      final xf = await ImagePicker().pickImage(source: ImageSource.camera);
      path = xf?.path;
    } else {
      final res = await FilePicker.pickFiles(type: FileType.image);
      path = res.isNotEmpty ? res.first.path : null;
    }
    if (path == null || path.isEmpty) return;
    await widget.controller.importPhotoFromPath(
      path,
      'Photo cotée ${widget.controller.photos.length + 1}',
    );
    if (widget.controller.photos.isNotEmpty) {
      await _selectPhoto(widget.controller.photos.last);
    }
  }

  Future<void> _exportAnnotatedPng() async {
    final boundary =
        _exportKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final img = await boundary.toImage(pixelRatio: 2.0);
    final bd = await img.toByteData(format: ui.ImageByteFormat.png);
    if (bd == null) return;
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Exporter la photo annotée (.png)',
      fileName: 'photo_cotee.png',
      bytes: bd.buffer.asUint8List(),
    );
    final outPath = uri?.toFilePath();
    if (outPath != null && outPath.isNotEmpty) {
      await File(outPath).writeAsBytes(bd.buffer.asUint8List());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Photo annotée exportée : $outPath')),
        );
      }
    }
  }

  Offset _norm(Offset local, Size size) => Offset(
        (local.dx / size.width).clamp(0.0, 1.0),
        (local.dy / size.height).clamp(0.0, 1.0),
      );

  Future<void> _addTextAt(Offset normPos) async {
    final ctrl = TextEditingController();
    final txt = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ajouter un texte / remarque'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Texte'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuler')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (txt != null && txt.isNotEmpty) {
      final item = PhotoAnnotationItem(
        id: 'A_${DateTime.now().millisecondsSinceEpoch}',
        kind: 'text',
        x1: normPos.dx,
        y1: normPos.dy,
        x2: normPos.dx,
        y2: normPos.dy,
        text: txt,
      );
      setState(() {
        _items.add(item);
        _selectedItemId = item.id;
      });
      await _saveAnnotations();
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.controller.photos;
    final settings = SettingsService.instance;
    final selItem = _items.where((e) => e.id == _selectedItemId).firstOrNull;

    return Column(
      children: [
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (Platform.isAndroid || Platform.isIOS)
                  FilledButton.tonalIcon(
                    onPressed: () => _captureOrImportPhoto(camera: true),
                    icon: const Icon(Icons.camera_alt, size: 16),
                    label: const Text('Caméra'),
                  ),
                FilledButton.tonalIcon(
                  onPressed: () => _captureOrImportPhoto(camera: false),
                  icon: const Icon(Icons.add_photo_alternate, size: 16),
                  label: const Text('Importer photo'),
                ),
                if (photos.isNotEmpty) ...[
                  DropdownButton<int>(
                    value: _selectedPhoto?.id.toInt(),
                    items: photos
                        .map((p) => DropdownMenuItem(
                              value: p.id.toInt(),
                              child: Text(p.caption.isEmpty
                                  ? 'Photo #${p.id}'
                                  : p.caption),
                            ))
                        .toList(),
                    onChanged: (id) {
                      final p = photos.where((e) => e.id.toInt() == id).firstOrNull;
                      if (p != null) _selectPhoto(p);
                    },
                  ),
                  if (_selectedPhoto != null) ...[
                    IconButton(
                      tooltip: 'Renommer la photo',
                      visualDensity: VisualDensity.compact,
                      onPressed: _renameSelectedPhoto,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                    ),
                    IconButton(
                      tooltip: 'Supprimer la photo',
                      visualDensity: VisualDensity.compact,
                      onPressed: _deleteSelectedPhoto,
                      icon: const Icon(Icons.delete_outline,
                          size: 18, color: Colors.redAccent),
                    ),
                  ],
                ],
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<PhotoTool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                          value: PhotoTool.select,
                          icon: Icon(Icons.touch_app, size: 16),
                          tooltip: 'Sélectionner'),
                      ButtonSegment(
                          value: PhotoTool.dimension,
                          icon: Icon(Icons.straighten, size: 16),
                          tooltip: 'Cote'),
                      ButtonSegment(
                          value: PhotoTool.rectangle,
                          icon: Icon(Icons.crop_square, size: 16),
                          tooltip: 'Rectangle'),
                      ButtonSegment(
                          value: PhotoTool.circle,
                          icon: Icon(Icons.circle_outlined, size: 16),
                          tooltip: 'Cercle'),
                      ButtonSegment(
                          value: PhotoTool.text,
                          icon: Icon(Icons.text_fields, size: 16),
                          tooltip: 'Texte'),
                    ],
                    selected: {_tool},
                    onSelectionChanged: (s) => setState(() => _tool = s.first),
                  ),
                ),
                if (selItem != null) ...[
                  FilledButton.icon(
                    onPressed: () async {
                      try {
                        await widget.hardware.triggerSingleMeasurement();
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.radar, size: 16),
                    label: const Text('Mesurer DISTO'),
                  ),
                  IconButton(
                    tooltip: 'Supprimer l\'annotation sélectionnée',
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      setState(() {
                        _items.removeWhere((e) => e.id == selItem.id);
                        _selectedItemId = null;
                      });
                      await _saveAnnotations();
                    },
                    icon: const Icon(Icons.delete,
                        size: 18, color: Colors.redAccent),
                  ),
                ],
                if (_selectedPhoto != null) ...[
                  IconButton(
                    tooltip: 'Réinitialiser le zoom',
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        setState(() => _transformCtrl.value = Matrix4.identity()),
                    icon: const Icon(Icons.center_focus_strong, size: 18),
                  ),
                  OutlinedButton.icon(
                    onPressed: _exportAnnotatedPng,
                    icon: const Icon(Icons.download, size: 16),
                    label: const Text('Exporter PNG'),
                  ),
                ],
              ],
            ),
          ),
        ),
        Expanded(
          child: _selectedPhoto == null
              ? const Center(
                  child: Text(
                      'Importez ou prenez une photo pour commencer la cotation.'),
                )
              : InteractiveViewer(
                  transformationController: _transformCtrl,
                  minScale: 0.5,
                  maxScale: 6.0,
                  panEnabled: _tool == PhotoTool.select,
                  scaleEnabled: true,
                  child: Center(
                    child: RepaintBoundary(
                      key: _exportKey,
                    child: LayoutBuilder(
                      builder: (ctx, box) => GestureDetector(
                        onTapUp: (d) {
                          final n = _norm(d.localPosition, box.biggest);
                          if (_tool == PhotoTool.text) {
                            _addTextAt(n);
                          } else {
                            // Hit test nearest item
                            String? best;
                            double bestD = 0.08;
                            for (final it in _items) {
                              final mx = (it.x1 + it.x2) / 2;
                              final my = (it.y1 + it.y2) / 2;
                              final dist = math.sqrt((n.dx - mx) * (n.dx - mx) +
                                  (n.dy - my) * (n.dy - my));
                              if (dist < bestD) {
                                bestD = dist;
                                best = it.id;
                              }
                            }
                            setState(() => _selectedItemId = best);
                          }
                        },
                        onPanStart: (d) {
                          if (_tool == PhotoTool.select ||
                              _tool == PhotoTool.text) {
                            return;
                          }
                          final n = _norm(d.localPosition, box.biggest);
                          setState(() {
                            _dragStartNorm = n;
                            _dragEndNorm = n;
                          });
                        },
                        onPanUpdate: (d) {
                          if (_dragStartNorm == null) return;
                          setState(() =>
                              _dragEndNorm = _norm(d.localPosition, box.biggest));
                        },
                        onPanEnd: (_) async {
                          if (_dragStartNorm == null || _dragEndNorm == null) {
                            return;
                          }
                          final kind = switch (_tool) {
                            PhotoTool.dimension => 'dimension',
                            PhotoTool.rectangle => 'rectangle',
                            PhotoTool.circle => 'circle',
                            _ => 'dimension',
                          };
                          final item = PhotoAnnotationItem(
                            id: 'A_${DateTime.now().millisecondsSinceEpoch}',
                            kind: kind,
                            x1: _dragStartNorm!.dx,
                            y1: _dragStartNorm!.dy,
                            x2: _dragEndNorm!.dx,
                            y2: _dragEndNorm!.dy,
                          );
                          setState(() {
                            _items.add(item);
                            _selectedItemId = item.id;
                            _dragStartNorm = null;
                            _dragEndNorm = null;
                          });
                          await _saveAnnotations();
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.file(
                              File(_selectedPhoto!.filePath),
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => const Center(
                                  child: Text('Image introuvable')),
                            ),
                            CustomPaint(
                              painter: _PhotoAnnotationPainter(
                                items: _items,
                                selectedId: _selectedItemId,
                                dragStart: _dragStartNorm,
                                dragEnd: _dragEndNorm,
                                dragTool: _tool,
                                settings: settings,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
        ),
      ],
    );
  }
}

class _PhotoAnnotationPainter extends CustomPainter {
  final List<PhotoAnnotationItem> items;
  final String? selectedId;
  final Offset? dragStart;
  final Offset? dragEnd;
  final PhotoTool dragTool;
  final SettingsService settings;

  _PhotoAnnotationPainter({
    required this.items,
    required this.selectedId,
    required this.dragStart,
    required this.dragEnd,
    required this.dragTool,
    required this.settings,
  });

  Offset _pt(double nx, double ny, Size size) =>
      Offset(nx * size.width, ny * size.height);

  @override
  void paint(Canvas canvas, Size size) {
    for (final it in items) {
      final isSel = it.id == selectedId;
      final color = isSel ? Colors.amberAccent : Colors.cyanAccent;
      final p1 = _pt(it.x1, it.y1, size);
      final p2 = _pt(it.x2, it.y2, size);
      final paint = Paint()
        ..color = color
        ..strokeWidth = isSel ? 3.5 : 2.5
        ..style = PaintingStyle.stroke;

      if (it.kind == 'dimension') {
        canvas.drawLine(p1, p2, paint);
        canvas.drawCircle(p1, 4, Paint()..color = color);
        canvas.drawCircle(p2, 4, Paint()..color = color);
        final label = it.measuredLengthM != null
            ? settings.formatLength(it.measuredLengthM!)
            : '? m';
        _drawBadge(canvas, label, Offset((p1.dx + p2.dx) / 2, (p1.dy + p2.dy) / 2), color);
      } else if (it.kind == 'rectangle') {
        final rect = Rect.fromPoints(p1, p2);
        canvas.drawRect(rect, paint);
        final wStr = it.measuredWidthM != null
            ? settings.formatLength(it.measuredWidthM!)
            : '?';
        final hStr = it.measuredHeightM != null
            ? settings.formatLength(it.measuredHeightM!)
            : '?';
        final area = it.areaM2;
        final label = area != null
            ? '$wStr × $hStr\n${settings.formatArea(area)}'
            : '$wStr × $hStr';
        _drawBadge(canvas, label, rect.center, color);
      } else if (it.kind == 'circle') {
        final r = (p2 - p1).distance;
        canvas.drawCircle(p1, r, paint);
        final label = it.measuredLengthM != null
            ? 'Ø ${settings.formatLength(it.measuredLengthM!)}'
            : 'Ø ?';
        _drawBadge(canvas, label, p1, color);
      } else if (it.kind == 'text') {
        _drawBadge(canvas, it.text, p1, color);
      }
    }

    if (dragStart != null && dragEnd != null) {
      final p1 = _pt(dragStart!.dx, dragStart!.dy, size);
      final p2 = _pt(dragEnd!.dx, dragEnd!.dy, size);
      final paint = Paint()
        ..color = Colors.yellowAccent
        ..strokeWidth = 2.0
        ..style = PaintingStyle.stroke;
      if (dragTool == PhotoTool.rectangle) {
        canvas.drawRect(Rect.fromPoints(p1, p2), paint);
      } else if (dragTool == PhotoTool.circle) {
        canvas.drawCircle(p1, (p2 - p1).distance, paint);
      } else {
        canvas.drawLine(p1, p2, paint);
      }
    }
  }

  void _drawBadge(Canvas canvas, String text, Offset center, Color accent) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: accent,
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();
    final rect = Rect.fromCenter(
      center: center,
      width: tp.width + 12,
      height: tp.height + 6,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()..color = Colors.black.withValues(alpha: 0.75),
    );
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _PhotoAnnotationPainter old) => true;
}
