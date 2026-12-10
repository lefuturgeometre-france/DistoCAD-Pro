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
  String _selectedBaseCode = 'MUR';
  String _selectedModifier = '';
  String _lineSuffix = '';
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
    _selectedBaseCode = parts.first.toUpperCase();
    _selectedModifier = parts.length > 1 ? parts[1].toUpperCase() : '';
    _paramCtrl.text = parts.length > 2 ? parts[2] : '';
  }

  @override
  void dispose() {
    _paramCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String _composeCode() {
    final buf = StringBuffer(_selectedBaseCode);
    if (_lineSuffix.isNotEmpty &&
        !RegExp(r'\d$').hasMatch(_selectedBaseCode)) {
      buf.write(_lineSuffix);
    }
    if (_selectedModifier.isNotEmpty) {
      buf.write(' $_selectedModifier');
    }
    if (_paramCtrl.text.trim().isNotEmpty) {
      buf.write(' ${_paramCtrl.text.trim()}');
    }
    return buf.toString();
  }

  void _onDigit(String d) {
    setState(() {
      _digitBuffer += d;
      if (_digitBuffer.length == 2) {
        for (final cat in AppConstants.tachymeterMenu) {
          for (final item in cat.items) {
            if (item.shortcut == _digitBuffer) {
              _selectedBaseCode = item.code;
              _digitBuffer = '';
              return;
            }
          }
        }
        // If 2 digits didn't match, keep only last digit
        _digitBuffer = d;
      }
    });
  }

  void _onBackspace() {
    setState(() {
      if (_digitBuffer.isNotEmpty) {
        _digitBuffer = _digitBuffer.substring(0, _digitBuffer.length - 1);
      } else if (_selectedModifier.isNotEmpty) {
        _selectedModifier = '';
      }
    });
  }

  void _onValidate() {
    widget.onApplyCode(_composeCode());
  }

  TachymeterCategory? get _activeCategory {
    if (_digitBuffer.isEmpty) return null;
    final first = _digitBuffer[0];
    return AppConstants.tachymeterMenu
        .where((c) => c.shortcut == first)
        .firstOrNull;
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
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Code : $composed',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ),
                if (_digitBuffer.isNotEmpty)
                  Chip(
                    label: Text('Menu $_digitBuffer...'),
                    visualDensity: VisualDensity.compact,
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
                    final selected = _selectedBaseCode == item.code;
                    return ChoiceChip(
                      label: Text(
                        '${item.shortcut} ${item.label}',
                        style: const TextStyle(fontSize: 11),
                      ),
                      selected: selected,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) {
                        setState(() {
                          _selectedBaseCode = item.code;
                          _digitBuffer = '';
                        });
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          const SizedBox(height: 6),
          // Modifiers (5 - Géométrie & Modificateurs rapides)
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              ...AppConstants.codingModifiers.map((entry) {
                final (mod, desc) = entry;
                final sel = _selectedModifier == mod;
                return ChoiceChip(
                  label: Text('$mod ($desc)',
                      style: const TextStyle(fontSize: 11)),
                  selected: sel,
                  visualDensity: VisualDensity.compact,
                  onSelected: (v) {
                    setState(() => _selectedModifier = v ? mod : '');
                  },
                );
              }),
              ChoiceChip(
                label: const Text('L1', style: TextStyle(fontSize: 11)),
                selected: _lineSuffix == '1',
                visualDensity: VisualDensity.compact,
                onSelected: (v) =>
                    setState(() => _lineSuffix = v ? '1' : ''),
              ),
              ChoiceChip(
                label: const Text('L2', style: TextStyle(fontSize: 11)),
                selected: _lineSuffix == '2',
                visualDensity: VisualDensity.compact,
                onSelected: (v) =>
                    setState(() => _lineSuffix = v ? '2' : ''),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _paramCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Paramètre (diamètre / largeur m)',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Numeric Keypad 0-9 + Backspace + Validate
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
