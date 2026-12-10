import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';

class TachymeterKeypad extends StatefulWidget {
  final String currentCode;
  final void Function(String code) onApplyCode;

  const TachymeterKeypad({
    super.key,
    required this.currentCode,
    required this.onApplyCode,
  });

  @override
  State<TachymeterKeypad> createState() => _TachymeterKeypadState();
}

class _TachymeterKeypadState extends State<TachymeterKeypad> {
  String _digitBuffer = '';
  String _objectCode = '21'; // 2 digits (e.g. 21 = Mur)
  String _actionDigit = '0'; // 1 digit (0..4)
  String _geomDigit = '2'; // 1 digit (1..4)
  final _paramCtrl = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _syncFromExternal(widget.currentCode);
  }

  @override
  void didUpdateWidget(covariant TachymeterKeypad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentCode != widget.currentCode &&
        widget.currentCode.isNotEmpty) {
      _syncFromExternal(widget.currentCode);
    }
  }

  void _syncFromExternal(String raw) {
    final parts = raw.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return;
    final head = parts.first;
    if (head.length == 4 && RegExp(r'^\d{4}$').hasMatch(head)) {
      _objectCode = head.substring(0, 2);
      _actionDigit = head.substring(2, 3);
      _geomDigit = head.substring(3, 4);
      _paramCtrl.text = parts.length > 1 ? parts[1] : '';
    }
  }

  @override
  void dispose() {
    _paramCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String _composeCode() {
    final code4 = '$_objectCode$_actionDigit$_geomDigit';
    final p = _paramCtrl.text.trim();
    return p.isEmpty ? code4 : '$code4 $p';
  }

  String _describeCode() {
    String objLabel = 'Objet $_objectCode';
    for (final cat in AppConstants.tachymeterMenu) {
      for (final item in cat.items) {
        if (item.shortcut == _objectCode) {
          objLabel = item.label;
        }
      }
    }
    final actLabel = AppConstants.numericActions
        .where((e) => e.$1 == _actionDigit)
        .map((e) => e.$2)
        .firstOrNull ?? '';
    final geomLabel = AppConstants.numericGeometries
        .where((e) => e.$1 == _geomDigit)
        .map((e) => e.$2)
        .firstOrNull ?? '';
    return '$objLabel • $actLabel • $geomLabel';
  }

  void _onDigit(String d) {
    setState(() {
      _digitBuffer += d;
      if (_digitBuffer.length == 2) {
        _objectCode = _digitBuffer;
      } else if (_digitBuffer.length == 3) {
        if (['0', '1', '2', '3', '4'].contains(d)) {
          _actionDigit = d;
        }
      } else if (_digitBuffer.length >= 4) {
        if (['1', '2', '3', '4'].contains(d)) {
          _geomDigit = d;
        }
        _digitBuffer = '';
      }
    });
  }

  void _onBackspace() {
    setState(() {
      if (_digitBuffer.isNotEmpty) {
        _digitBuffer = _digitBuffer.substring(0, _digitBuffer.length - 1);
      }
    });
  }

  void _onValidate() {
    widget.onApplyCode(_composeCode());
  }

  TachymeterCategory? get _activeCategory {
    if (_digitBuffer.length == 1) {
      return AppConstants.tachymeterMenu
          .where((c) => c.shortcut == _digitBuffer)
          .firstOrNull;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final activeCat = _activeCategory;
    final composed = _composeCode();

    return KeyboardListener(
      focusNode: _focusNode,
      onKeyEvent: (event) {
        if (event is! KeyDownEvent) return;
        final label = event.logicalKey.keyLabel;
        if (label.length == 1 && RegExp(r'^[0-9]$').hasMatch(label)) {
          _onDigit(label);
        } else if (event.logicalKey == LogicalKeyboardKey.backspace) {
          _onBackspace();
        } else if (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter) {
          _onValidate();
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Theme.of(context)
                  .colorScheme
                  .primaryContainer
                  .withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Code : $composed',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    if (_digitBuffer.isNotEmpty)
                      Chip(
                        label: Text('Saisie : $_digitBuffer'),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                Text(
                  _describeCode(),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          if (activeCat == null)
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: AppConstants.tachymeterMenu.map((cat) {
                return ActionChip(
                  label: Text(
                    '${cat.shortcut}. ${cat.title}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _digitBuffer = cat.shortcut),
                );
              }).toList(),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '${activeCat.shortcut}. ${activeCat.title}',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => setState(() => _digitBuffer = ''),
                      child: const Text('Retour menus'),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: activeCat.items.map((item) {
                    final selected = _objectCode == item.shortcut;
                    return ChoiceChip(
                      label: Text(
                        '${item.shortcut} ${item.label}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      selected: selected,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) {
                        setState(() {
                          _objectCode = item.shortcut;
                          _digitBuffer = '';
                        });
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          const SizedBox(height: 6),
          // 3rd digit: Action (0..4)
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: AppConstants.numericActions.map((entry) {
              final (digit, label) = entry;
              return ChoiceChip(
                label: Text('$digit: $label',
                    style: const TextStyle(fontSize: 11)),
                selected: _actionDigit == digit,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _actionDigit = digit),
              );
            }).toList(),
          ),
          const SizedBox(height: 4),
          // 4th digit: Geometry (1..4)
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: AppConstants.numericGeometries.map((entry) {
              final (digit, label) = entry;
              return ChoiceChip(
                label: Text('$digit: $label',
                    style: const TextStyle(fontSize: 11)),
                selected: _geomDigit == digit,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _geomDigit = digit),
              );
            }).toList(),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _paramCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Paramètre (diamètre / largeur m)',
            ),
          ),
          const SizedBox(height: 8),
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            childAspectRatio: 2.0,
            children: [
              for (final k in ['1', '2', '3', '⌫'])
                k == '⌫'
                    ? OutlinedButton(
                        onPressed: _onBackspace,
                        child: const Icon(Icons.backspace_outlined, size: 16),
                      )
                    : OutlinedButton(
                        onPressed: () => _onDigit(k),
                        child: Text(k),
                      ),
              for (final k in ['4', '5', '6', '0'])
                OutlinedButton(
                  onPressed: () => _onDigit(k),
                  child: Text(k),
                ),
              for (final k in ['7', '8', '9', 'OK'])
                k == 'OK'
                    ? FilledButton(
                        onPressed: _onValidate,
                        child: const Text('Valider'),
                      )
                    : OutlinedButton(
                        onPressed: () => _onDigit(k),
                        child: Text(k),
                      ),
            ],
          ),
        ],
      ),
    );
  }
}
