import 'package:material_ui/material_ui.dart';

import '../../src/rust/db/models.dart';
import '../hardware/disto_hardware_service.dart';
import '../projects/topo_project_controller.dart';
import '../stakeout/stakeout_dialog.dart';

class MenuStakeoutView extends StatefulWidget {
  final TopoProjectController controller;
  final DistoHardwareService hardware;

  const MenuStakeoutView({
    super.key,
    required this.controller,
    required this.hardware,
  });

  @override
  State<MenuStakeoutView> createState() => _MenuStakeoutViewState();
}

class _MenuStakeoutViewState extends State<MenuStakeoutView> {
  String _search = '';

  void _openStakeout(MeasuredPointDto pt) {
    showDialog(
      context: context,
      builder: (_) => StakeoutDialog(
        controller: widget.controller,
        hardware: widget.hardware,
        initialTarget: pt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.trim().toLowerCase();
    final pts = widget.controller.points.where((p) {
      if (q.isEmpty) return true;
      return p.pointNumber.toLowerCase().contains(q) ||
          p.code.toLowerCase().contains(q) ||
          p.label.toLowerCase().contains(q);
    }).toList();

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Implantation (Piquetage)',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              SizedBox(
                width: 260,
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Filtrer le point cible...',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: pts.isEmpty
                ? const Center(
                    child: Text('Aucun point disponible pour l\'implantation.'),
                  )
                : ListView.separated(
                    itemCount: pts.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (_, i) {
                      final p = pts[pts.length - 1 - i];
                      return Card(
                        child: ListTile(
                          leading: const Icon(Icons.navigation_outlined,
                              color: Colors.greenAccent),
                          title: Text(
                            '${p.pointNumber} ${p.code.isNotEmpty ? "[${p.code}]" : ""} ${p.label}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'X=${p.x.toStringAsFixed(3)}  Y=${p.y.toStringAsFixed(3)}  Z=${p.z.toStringAsFixed(3)}',
                            style: const TextStyle(
                                fontFamily: 'monospace', fontSize: 12),
                          ),
                          trailing: FilledButton.icon(
                            onPressed: () => _openStakeout(p),
                            icon: const Icon(Icons.my_location, size: 16),
                            label: const Text('Implanter'),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
