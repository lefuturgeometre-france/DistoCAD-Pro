# 03 — Architecture Technique

## 1. Vue d'ensemble

**DistoCAD Pro** suit une architecture modulaire en monorepo séparant strictement l'interface utilisateur, le cœur métier Rust et les pilotes matériels natifs :

```text
+-------------------------------------------------------------------+
|                      UI Flutter (app/lib/)                        |
|  Dashboard · Hub Projet · Canvas 2D · Vue 3D · COGO · Implantation|
+---------------------------------+---------------------------------+
                                  |
         flutter_rust_bridge      |      MethodChannel / EventChannel
         (FFI Rust <-> Dart)      |      (com.distocad/leica_disto*)
                                  v
+---------------------------------+---------------------------------+
|      Cœur Rust (rust_core/src/) |   Pilotes Natifs / Simulateur   |
|  - math/ (Polaire, Helmert,     |  - SimulatedDistoService        |
|    AutoMatch, Façade, COGO)     |  - Android (LeicaDistoPlugin.kt)|
|  - coding/ (Menu, Parseur, Géom)|  - Windows (leica_disto_plugin) |
|  - exporters/ (DXF, DWG, CSV)   |  - iOS (LeicaDistoPlugin.swift) |
|  - importers/ (DXF, CSV)        |                                 |
|  - db/ (SQLite WAL + Archives)  |                                 |
+---------------------------------+---------------------------------+
```

---

## 2. Arborescence commentée

### Application Flutter (`app/lib/`)
- `core/` : thèmes (`AppTheme.dark()`, `light()`, `sunlight()`), constantes métier (`AppConstants`).
- `features/projects/` : `ProjectDashboardScreen`, `ProjectHubScreen`, `TopoProjectController` (état central, Undo/Redo, exports `.distocad`).
- `features/hardware/` : interface abstraite `DistoHardwareService`, `SimulatedDistoService`, `RealDistoService`, `TransferPcService` (Win32 `SendInput`).
- `features/stations/` : sélecteur de station, `HelmertResectionDialog` (station existante & station libre auto-match), `P2PLevelingDialog`.
- `features/measurement/` : `WorkspaceScreen` (navigation par 9 menus via `NavigationRail` / `Drawer`, vue `Levé & Codes` épurée), `TachymeterKeypad` (menu hiérarchique 4 niveaux).
- `features/workspace_menus/` : vues dédiées `MenuConnectionView`, `MenuLiveTelemetryView`, `MenuStationsView`, `MenuPointsView`, `MenuFacadesView`, `MenuControlView`, `MenuStakeoutView`, `MenuExportsView`.
- `features/canvas_2d/` : `TopoCanvasView` (zoom/pan, outils manuels, OSNAP) et `TopoCanvasPainter` (spatial culling).
- `features/viewer_3d/` : `Topo3DView` et `Topo3DPainter` (projection perspective `vector_math`).
- `features/cogo/`, `stakeout/`, `importers/`, `coding/`, `exports/`, `diagnostics/`.
- `src/rust/` : bindings générés automatiquement par `flutter_rust_bridge_codegen`.

### Cœur Rust (`rust_core/src/`)
- `api/topo_api.rs` : façade publique exposée à Flutter.
- `math/` : `polar.rs`, `helmert.rs`, `auto_match.rs`, `facade.rs`, `cogo.rs`.
- `coding/` : `menu_tree.rs` (arbre JSON récursif), `parser.rs` (parseur séquentiel numérique/Covadis), `geometry.rs` (constructeurs 2/3 pts, splines).
- `exporters/` : `dxf_exporter.rs`, `dwg_converter.rs` (LibreDWG `dxf2dwg` + ODA), `text_exporters.rs` (CSV, LandXML).
- `importers/` : `dxf_importer.rs`, `points_importer.rs`.
- `db/` : `models.rs`, `sqlite.rs` (schéma, migrations, `WAL`, backups glissants), `archive.rs` (export/import `.distocad`).

---

## 3. Base de données SQLite & Principe Observations / Coordonnées

SQLite est ouvert avec `PRAGMA foreign_keys = ON; PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;`. Un backup glissant (`VACUUM INTO`, 5 dernières sessions conservées dans `backups/`) est exécuté à l'initialisation.

### Séparation Observations Brutes / Coordonnées Calculées
Les mesures brutes du laser (`hz_rad`, `v_rad`, `slope_dist`, `target_height`) sont stockées **séparément** des coordonnées cartésiennes (`computed_points`). Lors d'un recalage ou d'une modification de station ($X_s, Y_s, Z_s, G_0, h_i$), la fonction `recompute_station_points` recalcule tous les points rattachés sans aucune perte de précision.

### Tables SQLite (`rust_core/src/db/sqlite.rs`)

| Table | Colonnes principales | Rôle |
| :--- | :--- | :--- |
| `projects` | `id`, `name`, `project_type`, `client_name`, `address`, `notes`, `reference_code`, `coding_profile_id`, `created_at`, `updated_at` | Fiches chantiers |
| `surveys` | `id`, `project_id` (FK), `name`, `mode` (`PLAN`/`FACADE`/`3D`), `created_at` | Plans / relevés d'un projet |
| `stations` | `id`, `project_id` (FK), `survey_id`, `name`, `x`, `y`, `z`, `g0_orientation`, `instrument_height`, `is_active` | Stations topographiques |
| `observations` | `id`, `project_id` (FK), `survey_id`, `station_id`, `point_number`, `hz_rad`, `v_rad`, `slope_dist`, `target_height`, `code`, `label`, `mode`, `is_reference_point`, `timestamp` | Observations polaires brutes |
| `computed_points` | `observation_id` (PK, FK), `x`, `y`, `z` | Coordonnées 3D calculées |
| `manual_entities` | `id`, `survey_id` (FK), `entity_type` (`POLYLINE`/`ARC3`/`TEXT_FREE`/`SITE_NOTE`), `point_ids_json`, `layer_name`, `text_content`, `color`, `x`, `y`, `z`, `angle_deg`, `font_size` | Compléments manuels sur le croquis |
| `underlays` | `id`, `survey_id` (FK), `name`, `entities_json`, `created_at` | Fonds de plan DXF importés |
| `facades` | `id`, `survey_id` (FK), `name`, `origin_x`, `origin_y`, `origin_z`, `axis_u_x`, `axis_u_y`, `thickness_tolerance`, `created_at` | Plans de façade multiples avec filtre de profondeur $\pm W$ |
| `station_reports` | `id`, `survey_id`, `station_id`, `station_type`, `rms_xy_mm`, `rms_z_mm`, `max_dxy_mm`, `scale_factor`, `delta_g0_deg`, `control_dist_diff_mm`, `residuals_json`, `created_at` | Rapports d'écarts et résidus de recalage |
| `project_photos` | `id`, `project_id` (FK), `survey_id`, `file_path`, `caption`, `taken_at` | Photos de chantier |
| `project_notes` | `id`, `project_id` (FK), `title`, `content`, `created_at` | Notes de chantier |
| `coding_rules` | `code` (PK), `numeric_code`, `layer_name`, `color_hex`, `symbol_type`, `default_size`, `description`, `line_type` | Règles de codification actives |
| `coding_profiles` | `id`, `name`, `rules_json` | Profils métier réutilisables |
| `app_settings` | `key` (PK), `value` | Paramètres persistés (ex: `tachymeter_menu_json`) |

---

## 4. Flux de données d'une mesure

1. **Acquisition** : le DISTO X4 (via `RealDistoService` / plugin natif) ou `SimulatedDistoService` émet un `RawDistoMeasurement(hzDeg, vDeg, slopeDistM)`.
2. **Journalisation** : `DiagnosticsService` enregistre la trame brute horodatée.
3. **Calcul & Persistance** : `TopoProjectController.recordMeasurement` appelle `rust_api.addObservation` → `polar_to_cartesian` calcule $(X, Y, Z)$ → insertion atomique dans `observations` + `computed_points`.
4. **Codification & Dessin** : l'utilisateur attribue un code (`2112`) via `TachymeterKeypad` → `parse_survey_coding` reconstruit `CadSceneDto` (polylignes, arcs, symboles, calques) → `TopoCanvasPainter` / `Topo3DPainter` rafraîchissent l'affichage.
5. **Export** : `export_survey_dxf` / `export_survey_dwg` produisent le DXF AC1015 puis le convertissent en `.dwg` via `dxf2dwg` (LibreDWG).


---

## 5. Évolutions Phase 7 (Smart Room, Photo Cotée & Réglages)

- **Tables SQLite ajoutées (`rust_core/src/db/sqlite.rs`)** :
  - `smart_rooms` (`id`, `survey_id`, `name`, `json_data`, `updated_at`) : stockage JSON des pièces Smart Room et Plan Simple (murs, ouvertures, zones sous-pente/faux plafond).
  - `photo_annotations` (`photo_id`, `json_data`, `updated_at`) : stockage vectoriel des cotes, rectangles, cercles et textes sur les photos du projet.
- **Réglages persistants (`app/lib/features/settings/settings_service.dart`)** :
  - Persistés dans `distocad_settings.json` (répertoire support applicatif), incluant la liste des appareils DISTO appairés, la reconnexion automatique, les unités, les tolérances, le retour bip/haptique et le Wakelock natif (`setWakelock` / `playBeep` via `MethodChannel`).
- **Normalisation Bulle P2P** :
  - L'inclinaison sur l'axe Y est normalisée autour de `0.0°` à l'horizontale (`normalize_tilt_axis_deg` en Rust, `NormalizeTiltAxisDeg` en C++ Windows, `normalizeTiltAxisDeg` en Kotlin Android et `_normalizeTiltAxisDeg` en Dart) afin d'éliminer le décalage `-90°` sur les trames d'inclinaison.
