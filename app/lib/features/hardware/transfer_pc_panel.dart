import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'transfer_pc_service.dart';

class TransferPcState extends ChangeNotifier {
  bool autoClipboard = false;
  bool keyboardWedge = false;
  TransferFormat format = TransferFormat.xyzSemicolon;
  TransferTrailingKey trailingKey = TransferTrailingKey.enter;
  String lastSent = '';

  void setAutoClipboard(bool v) {
    autoClipboard = v;
    notifyListeners();
  }

  void setKeyboardWedge(bool v) {
    keyboardWedge = v;
    notifyListeners();
  }

  void setFormat(TransferFormat f) {
    format = f;
    notifyListeners();
  }

  void setTrailingKey(TransferTrailingKey k) {
    trailingKey = k;
    notifyListeners();
  }

  void setLastSent(String text) {
    lastSent = text;
    notifyListeners();
  }
}

class TransferPcPanel extends StatelessWidget {
  final TransferPcState state;

  const TransferPcPanel({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.keyboard_alt_outlined, size: 18),
                    const SizedBox(width: 6),
                    Text(
                      'Transfert Live (PC)',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ],
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Copie auto presse-papiers'),
                  value: state.autoClipboard,
                  onChanged: state.setAutoClipboard,
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Injection clavier (Excel / CAO)'),
                  value: state.keyboardWedge,
                  onChanged: state.setKeyboardWedge,
                ),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<TransferFormat>(
                        initialValue: state.format,
                        decoration: const InputDecoration(labelText: 'Format'),
                        items: const [
                          DropdownMenuItem(
                              value: TransferFormat.xyzSemicolon,
                              child: Text('X;Y;Z')),
                          DropdownMenuItem(
                              value: TransferFormat.xyzComma,
                              child: Text('X,Y,Z')),
                          DropdownMenuItem(
                              value: TransferFormat.slopeDist,
                              child: Text('Distance (Di)')),
                          DropdownMenuItem(
                              value: TransferFormat.dhDz,
                              child: Text('Di;Z')),
                        ],
                        onChanged: (v) {
                          if (v != null) state.setFormat(v);
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: DropdownButtonFormField<TransferTrailingKey>(
                        initialValue: state.trailingKey,
                        decoration:
                            const InputDecoration(labelText: 'Touche fin'),
                        items: const [
                          DropdownMenuItem(
                              value: TransferTrailingKey.enter,
                              child: Text('Entrée')),
                          DropdownMenuItem(
                              value: TransferTrailingKey.tab,
                              child: Text('Tab')),
                          DropdownMenuItem(
                              value: TransferTrailingKey.none,
                              child: Text('Aucune')),
                        ],
                        onChanged: (v) {
                          if (v != null) state.setTrailingKey(v);
                        },
                      ),
                    ),
                  ],
                ),
                if (state.lastSent.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Dernier envoi : ${state.lastSent}',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: Colors.green,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
