# DistoCAD Pro

**DistoCAD Pro** est un logiciel de topographie et de relevé multiplateforme (**Windows**, **Android**, **iOS**, **macOS**) combinant l'ergonomie terrain P2P de *Leica DISTO Plan* (DISTO X4 + DST 360) et un moteur de codification numérique inspiré de *Covadis*.

L'application repose sur une architecture hybride haute performance :
- **Interface utilisateur** : Flutter (Dart) adaptative PC / Tablette / Smartphone avec thème *Plein Soleil* pour chantier.
- **Cœur de calcul & CAO** : Rust (`rust_core`) relié via `flutter_rust_bridge` (polaire 3D, Helmert, détection auto de repères, façade, COGO, implantation, parseur Covadis, DXF/DWG/CSV/LandXML).
- **Base de données locale** : SQLite en mode `WAL` avec séparation stricte **Observations brutes / Coordonnées calculées** et sauvegardes glissantes automatiques.
- **Matériel** : Interface abstraite `DistoHardwareService` basculant entre un **Simulateur DISTO X4 + DST 360** intégré et les pilotes natifs (Kotlin Android, C++ Windows, CoreBluetooth iOS).

---

## Fonctionnalités clés

- **Gestion de projets multi-relevés** : Plans 2D, Façades, Relevés 3D, photos géolocalisées/légendées, carnet de notes et transfert portable `.distocad` (`.zip`).
- **Smart Room & Plan Simple (2D / 3D)** : Détection automatique du sens (gauche/droite/plafond) dès **2 murs mesurés**, liste de capture modifiable, vue Mur (portes/fenêtres/ouvertures/pentes), verrouillage des murs mesurés, rotation directe sans outil (2 doigts en tactile / clic droit à la souris).
- **Workflow Tachéomètre** : *Mesure d'abord, Codification ensuite* via un menu hiérarchique en liste 4 niveaux (`1-9`, `0` Retour, saisie rapide experte `2112`, cible/repère `53` / `REF`).
- **Recalage & Changement de station** : Retour sur station existante ou station libre par transformation de **Helmert 2D/3D** avec **détection automatique des 3 points de repère** par comparaison de triangles et affichage des résidus en millimètres.
- **Vues temps réel** : Plan 2D (zoom/pan, édition manuelle, OSNAP), Élévation Façade $(U, V, W)$, Vue 3D orbitale et mode *Split 2D/3D* sur PC.
- **Fonds de plan & Outils bureau** : Import DXF/CSV, Mode Implantation (guidage $\Delta Hz, \Delta D_h, \Delta Z$), calculs **COGO** (intersection, projection, décalage, division) et **Transfer PC** (*Keyboard Wedge* Win32).
- **Exports professionnels** : DXF (AC1015), **DWG 1-clic intégré** (LibreDWG `dxf2dwg` + option ODA), CSV/TXT configurable, LandXML et Rapport PDF.

---

## Prérequis & Démarrage rapide (*Quick Start*)

### Prérequis
- **Flutter SDK** (`>= 3.x`)
- **Rust** (`rustup` avec toolchain `stable-x86_64-pc-windows-msvc` sur Windows)
- **Visual Studio 2022 / Build Tools C++** (Windows) ou **Android SDK / NDK** (Android)
- **`flutter_rust_bridge_codegen`** (`cargo install flutter_rust_bridge_codegen`)

### Lancer en 5 commandes

```powershell
# 1. Tester le cœur mathématique et CAO Rust
cd rust_core; cargo test

# 2. Installer les dépendances Flutter
cd ..\app; flutter pub get

# 3. Régénérer les bindings Rust <-> Dart (si le code Rust a été modifié)
flutter_rust_bridge_codegen generate

# 4. Vérifier l'analyse statique et les tests Flutter
flutter analyze; flutter test

# 5. Lancer l'application sur Windows (ou compiler en Release)
flutter run -d windows
```

---

## Sommaire de la documentation

| Document | Contenu |
| :--- | :--- |
| [01 — Guide Utilisateur](docs/01_GUIDE_UTILISATEUR.md) | Manuel complet terrain & bureau (projets, DISTO X4, stations, codification, vues 2D/Façade/3D, COGO, implantation, exports) |
| [02 — Table de Codification](docs/02_TABLE_CODIFICATION.md) | Référence 100 % numérique `[OBJET][ACTION][GEOMETRIE]`, calques DXF, couleurs ACI, exemples et profils `.json` |
| [03 — Architecture Technique](docs/03_ARCHITECTURE_TECHNIQUE.md) | Clean Architecture Flutter/Rust/SQLite, arborescence `app/` & `rust_core/`, schéma SQLite complet et flux d'une mesure |
| [04 — Référence Mathématique](docs/04_REFERENCE_MATHEMATIQUE.md) | Formules exactes : polaire 3D, Helmert, détection auto 3 repères, projection façade, constructeurs 2/3 pts, COGO & implantation |
| [05 — Intégration Matériel & SDK](docs/05_INTEGRATION_MATERIEL_SDK.md) | Interface `DistoHardwareService`, Simulateur, drivers natifs Kotlin (Android), C++ (Windows), BLE GATT (iOS) et dépannage |
| [06 — Build, Tests & Déploiement](docs/06_BUILD_TESTS_DEPLOIEMENT.md) | Environnement dev, `cargo test`/`flutter test`, Inno Setup Windows, APK Android, CI/CD GitHub Actions et moteur DWG |
