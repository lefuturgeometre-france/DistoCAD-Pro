import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/topo_api.dart' as rust_api;

class MenuLeafConfig {
  final String objectCode;
  final bool needsParam;
  final String paramHint;

  const MenuLeafConfig({
    required this.objectCode,
    required this.needsParam,
    required this.paramHint,
  });

  factory MenuLeafConfig.fromJson(Map<String, dynamic> j) => MenuLeafConfig(
        objectCode: j['object_code'] as String? ?? '',
        needsParam: j['needs_param'] as bool? ?? false,
        paramHint: j['param_hint'] as String? ?? '',
      );
}

class MenuNode {
  final String key;
  final String label;
  final String codeDigit;
  final List<MenuNode> children;
  final MenuLeafConfig? leafConfig;

  const MenuNode({
    required this.key,
    required this.label,
    required this.codeDigit,
    required this.children,
    this.leafConfig,
  });

  factory MenuNode.fromJson(Map<String, dynamic> j) => MenuNode(
        key: j['key'] as String? ?? '',
        label: j['label'] as String? ?? '',
        codeDigit: j['code_digit'] as String? ?? '',
        children: (j['children'] as List<dynamic>? ?? [])
            .map((e) => MenuNode.fromJson(e as Map<String, dynamic>))
            .toList(),
        leafConfig: j['leaf_config'] == null
            ? null
            : MenuLeafConfig.fromJson(j['leaf_config'] as Map<String, dynamic>),
      );
}

class TachymeterKeypad extends StatefulWidget {
  final String currentCode;
  final void Function(String code) onApplyCode;

  /// Last code applied in the session (shown on the "Rappel dernier code"
  /// button).
  final String? lastUsedCode;
  final bool compact;

  const TachymeterKeypad({
    super.key,
    required this.currentCode,
    required this.onApplyCode,
    this.lastUsedCode,
    this.compact = false,
  });

  @override
  State<TachymeterKeypad> createState() => _TachymeterKeypadState();
}

class _TachymeterKeypadState extends State<TachymeterKeypad> {
  List<MenuNode> _rootNodes = const [];
  final List<MenuNode> _path = [];
  final List<String> _recentCodes = [];
  String _fastBuffer = '';
  String _composedCode = '2102';
  String _breadcrumbText = 'Bâti & Clôtures > Mur > Ouverture > Ligne droite';
  bool _needsParam = false;
  String _paramHint = 'Paramètre (m)';
  final _paramCtrl = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _loadMenuTree();
    _syncFromExternal(widget.currentCode);
  }

  Future<void> _loadMenuTree() async {
    try {
      final jsonStr = await rust_api.getTachymeterMenuJson();
      final decoded = (jsonDecode(jsonStr) as List<dynamic>)
          .map((e) => MenuNode.fromJson(e as Map<String, dynamic>))
          .toList();
      if (mounted && decoded.isNotEmpty) {
        setState(() {
          _rootNodes = decoded;
        });
      }
    } catch (_) {
      // Keep fallback if Rust DB not initialized yet
    }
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
    if (RegExp(r'^\d{4}$').hasMatch(head)) {
      _composedCode = head;
      _paramCtrl.text = parts.length > 1 ? parts[1] : '';
      final resolved = _resolveDigits(head);
      if (resolved != null) {
        _breadcrumbText = resolved.$2;
      }
    }
  }

  @override
  void dispose() {
    _paramCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  List<MenuNode> get _currentItems {
    if (_path.isEmpty) return _rootNodes;
    return _path.last.children;
  }

  bool get _isActionLevel => _path.length == 2;

  (String code, String breadcrumb, bool needsParam, String paramHint)?
      _resolveDigits(String digits4) {
    if (digits4.length != 4 || _rootNodes.isEmpty) return null;
    final d1 = digits4[0];
    final d2 = digits4[1];
    final d3 = digits4[2];
    final d4 = digits4[3];
    final catDigit = d1 == '0' ? '5' : d1;

    final cat = _rootNodes.where((n) => n.codeDigit == catDigit).firstOrNull;
    if (cat == null) return null;
    final obj = cat.children
        .where((n) =>
            n.codeDigit == d2 || n.leafConfig?.objectCode == digits4.substring(0, 2))
        .firstOrNull;
    if (obj == null) return null;
    final act = obj.children.where((n) => n.codeDigit == d3).firstOrNull;
    if (act == null) return null;
    final geom = act.children.where((n) => n.codeDigit == d4).firstOrNull;
    if (geom == null) return null;

    final objCode = obj.leafConfig?.objectCode ?? digits4.substring(0, 2);
    final fullCode = '$objCode$d3$d4';
    final pathText = '${cat.label} > ${obj.label} > ${act.label} > ${geom.label}';
    return (
      fullCode,
      pathText,
      obj.leafConfig?.needsParam ?? false,
      obj.leafConfig?.paramHint ?? 'Paramètre (m)',
    );
  }

  void _recordRecentAndApply(String code4) {
    final p = _paramCtrl.text.trim();
    final full = p.isEmpty ? code4 : '$code4 $p';
    setState(() {
      _composedCode = code4;
      _recentCodes.remove(full);
      _recentCodes.insert(0, full);
      if (_recentCodes.length > 4) {
        _recentCodes.removeLast();
      }
      _path.clear();
      _fastBuffer = '';
    });
    widget.onApplyCode(full);
  }

  void _selectNode(MenuNode node) {
    if (node.children.isNotEmpty) {
      setState(() {
        _path.add(node);
        _fastBuffer = '';
        if (node.leafConfig != null) {
          _needsParam = node.leafConfig!.needsParam;
          _paramHint = node.leafConfig!.paramHint.isEmpty
              ? 'Paramètre (m)'
              : node.leafConfig!.paramHint;
        }
        _breadcrumbText = _path.map((e) => e.label).join(' > ');
      });
      return;
    }

    // Leaf node (Level 4)
    final cat = _path.isNotEmpty ? _path[0] : null;
    final obj = _path.length >= 2 ? _path[1] : null;
    final act = _path.length >= 3 ? _path[2] : null;
    final objCode = node.leafConfig?.objectCode ??
        obj?.leafConfig?.objectCode ??
        '${cat?.codeDigit ?? '2'}${obj?.codeDigit ?? '1'}';
    final actDigit = act?.codeDigit ?? '0';
    final code4 = '$objCode$actDigit${node.codeDigit}';
    setState(() {
      _breadcrumbText =
          '${_path.map((e) => e.label).join(' > ')} > ${node.label}';
      _needsParam = node.leafConfig?.needsParam ?? false;
    });
    _recordRecentAndApply(code4);
  }

  void _goBack() {
    setState(() {
      if (_fastBuffer.isNotEmpty) {
        _fastBuffer = _fastBuffer.substring(0, _fastBuffer.length - 1);
      } else if (_path.isNotEmpty) {
        _path.removeLast();
        _breadcrumbText = _path.isEmpty
            ? 'Menu principal'
            : _path.map((e) => e.label).join(' > ');
      }
    });
  }

  void _onDigit(String d) {
    // Try navigating current level first if user is stepping through menu
    final items = _currentItems;
    // Note: at non-action levels, '0' acts as Back when fast buffer is empty
    if (d == '0' && !_isActionLevel && _fastBuffer.isEmpty && _path.isNotEmpty) {
      _goBack();
      return;
    }

    // Check fast buffer (expert 4-digit direct entry)
    final nextBuf = '$_fastBuffer$d';
    if (nextBuf.length == 4) {
      final resolved = _resolveDigits(nextBuf);
      if (resolved != null) {
        setState(() {
          _breadcrumbText = resolved.$2;
          _needsParam = resolved.$3;
          _paramHint = resolved.$4.isEmpty ? 'Paramètre (m)' : resolved.$4;
        });
        _recordRecentAndApply(resolved.$1);
        return;
      }
      setState(() => _fastBuffer = '');
      return;
    }

    final match = items.where((n) => n.codeDigit == d).firstOrNull;
    if (match != null) {
      _fastBuffer = nextBuf;
      _selectNode(match);
    } else {
      setState(() => _fastBuffer = nextBuf);
    }
  }

  void _onValidate() {
    _recordRecentAndApply(_composedCode);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final char = event.character;
    if (char != null && RegExp(r'^[0-9]$').hasMatch(char)) {
      _onDigit(char);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace) {
      _goBack();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _onValidate();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final items = _currentItems;
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // One-click recall of the last code used (mobile and desktop).
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: widget.lastUsedCode == null
                  ? null
                  : () => widget.onApplyCode(widget.lastUsedCode!),
              icon: const Icon(Icons.replay, size: 18),
              label: Text(
                widget.lastUsedCode == null
                    ? 'Rappel dernier code (aucun)'
                    : 'Rappel dernier code  ↺ ${widget.lastUsedCode}',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),

          // Breadcrumb + live code display (fixed height: recent codes moved to fixed slot)
          if (_recentCodes.isNotEmpty) ...[
            SizedBox(
              height: 30,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _recentCodes.length,
                separatorBuilder: (_, _) => const SizedBox(width: 4),
                itemBuilder: (_, i) {
                  final c = _recentCodes[i];
                  return ActionChip(
                    label: Text(
                      c,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => widget.onApplyCode(c),
                  );
                },
              ),
            ),
            const SizedBox(height: 4),
          ],

          // Breadcrumb + live code display
          GestureDetector(
            onTap: () => _focusNode.requestFocus(),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      if (_path.isNotEmpty)
                        InkWell(
                          onTap: _goBack,
                          child: const Padding(
                            padding: EdgeInsets.only(right: 6),
                            child: Icon(Icons.arrow_back, size: 16),
                          ),
                        ),
                      Expanded(
                        child: Text(
                          _breadcrumbText,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        _fastBuffer.isNotEmpty
                            ? 'Saisie: $_fastBuffer'
                            : _composedCode,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),

          // Hierarchical list menu: Expanded on compact mobile so keypad is ALWAYS pinned to bottom!
          if (widget.compact)
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(
                    color:
                        Theme.of(context).dividerColor.withValues(alpha: 0.35),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: items.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Chargement du menu...',
                              style: TextStyle(fontSize: 12)),
                        ),
                      )
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final node = items[i];
                          return InkWell(
                            onTap: () => _selectNode(node),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 22,
                                    height: 22,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primaryContainer,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      node.codeDigit,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      node.label,
                                      style: const TextStyle(fontSize: 12.5),
                                    ),
                                  ),
                                  Icon(
                                    node.children.isNotEmpty
                                        ? Icons.chevron_right
                                        : Icons.check_circle_outline,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            )
          else
            SizedBox(
              height: 210,
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(
                    color:
                        Theme.of(context).dividerColor.withValues(alpha: 0.35),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: items.isEmpty
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Chargement du menu...',
                              style: TextStyle(fontSize: 12)),
                        ),
                      )
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final node = items[i];
                          return InkWell(
                            onTap: () => _selectNode(node),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 7,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 22,
                                    height: 22,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primaryContainer,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      node.codeDigit,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      node.label,
                                      style: const TextStyle(fontSize: 12.5),
                                    ),
                                  ),
                                  Icon(
                                    node.children.isNotEmpty
                                        ? Icons.chevron_right
                                        : Icons.check_circle_outline,
                                    size: 16,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),

          const SizedBox(height: 6),

          // Compact numeric keypad (1..9, 0 = Retour/0, Backspace, OK) — pinned position!
          GridView.count(
            crossAxisCount: 4,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 5,
            crossAxisSpacing: 5,
            childAspectRatio: widget.compact ? 2.05 : 2.15,
            children: [
              for (final k in ['1', '2', '3', '⌫'])
                k == '⌫'
                    ? OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                        ),
                        onPressed: _goBack,
                        child: const Icon(Icons.backspace_outlined, size: 18),
                      )
                    : OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                        ),
                        onPressed: () => _onDigit(k),
                        child: Text(
                          k,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
              for (final k in ['4', '5', '6', '0'])
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: EdgeInsets.zero,
                  ),
                  onPressed: () => _onDigit(k),
                  child: Text(
                    k == '0' && !_isActionLevel && _path.isNotEmpty
                        ? '0/↩'
                        : k,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              for (final k in ['7', '8', '9', 'OK'])
                k == 'OK'
                    ? FilledButton(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                        ),
                        onPressed: _onValidate,
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.check, size: 16),
                              SizedBox(width: 2),
                              Text(
                                'OK',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        ),
                      )
                    : OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                        ),
                        onPressed: () => _onDigit(k),
                        child: Text(
                          k,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
            ],
          ),
          if (_needsParam) ...[
            const SizedBox(height: 6),
            TextField(
              controller: _paramCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: _paramHint,
                isDense: true,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
