import 'package:material_ui/material_ui.dart';

import '../../core/constants.dart';

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Aide & Documentation (Hors-ligne)'),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.tag), text: 'Codification Numérique'),
              Tab(icon: Icon(Icons.keyboard), text: 'Raccourcis & Terrain'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildCodingGuide(context),
            _buildShortcutsGuide(context),
          ],
        ),
      ),
    );
  }

  Widget _buildCodingGuide(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Syntaxe à 4 chiffres : [OBJET (2)] [ACTION (1)] [GÉOMÉTRIE (1)]',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 6),
                const Text(
                  'Exemple : 2112 = 21 (Mur) + 1 (Intermédiaire) + 2 (Ligne droite)',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Action (3e chiffre) :',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        for (final (d, l) in AppConstants.numericActions)
                          Text('  $d = $l', style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Géométrie (4e chiffre) :',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        for (final (d, l) in AppConstants.numericGeometries)
                          Text('  $d = $l', style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (final cat in AppConstants.tachymeterMenu)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${cat.shortcut}. ${cat.title}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const Divider(),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: cat.items.map((item) {
                      return Chip(
                        label: Text(
                          '${item.shortcut} — ${item.label}'
                          '${item.needsParam ? " (${item.paramHint ?? "param"})" : ""}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildShortcutsGuide(BuildContext context) {
    final shortcuts = <(String, String)>[
      ('Touches 1 à 9', 'Naviguer dans le menu tachéomètre / saisir un code'),
      ('Saisie rapide 4 chiffres', 'Ex: taper 2112 valide directement Mur > Intermédiaire > Ligne'),
      ('0 ou Backspace (⌫)', 'Remonter d\'un niveau dans le menu hiérarchique'),
      ('Entrée', 'Valider et appliquer le code composé au point sélectionné'),
      ('Molette / Pincement (2D)', 'Zoomer / Dézoomer sur le croquis'),
      ('Clic-glissé (2D)', 'Déplacer la vue (Pan)'),
      ('Clic gauche / 1 doigt (3D)', 'Orbite 360° autour du relevé'),
      ('Clic droit / 2 doigts (3D)', 'Panoramique dans la vue 3D'),
      ('Mode Plein Soleil', 'Icône Soleil dans la barre supérieure pour contraste extérieur'),
      ('Recalage Auto (3 repères)', 'Marquer 3 points comme Repères puis lancer Station Libre'),
      ('Export DWG 1-clic', 'Menu Exporter → Exporter en DWG (LibreDWG intégré)'),
    ];

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Column(
            children: [
              for (var i = 0; i < shortcuts.length; i++) ...[
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.chevron_right, size: 18),
                  title: Text(
                    shortcuts[i].$1,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  subtitle: Text(shortcuts[i].$2),
                ),
                if (i + 1 < shortcuts.length) const Divider(height: 1),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
