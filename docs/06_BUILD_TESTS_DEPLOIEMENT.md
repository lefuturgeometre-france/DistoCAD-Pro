# 06 — Build, Tests & Déploiement

## 1. Environnement de développement

| Outil | Rôle | Vérification |
| :--- | :--- | :--- |
| **Flutter SDK** | Interface Dart & builds multiplateformes | `flutter doctor -v` |
| **Rust (`rustup`)** | Cœur `rust_core` (`stable-x86_64-pc-windows-msvc`) | `rustc --version` |
| **VS 2022 / Build Tools C++** | Compilation native Windows & Rust MSVC | `cl.exe` / CMake |
| **LLVM / Clang** | Requis par `flutter_rust_bridge` | `clang --version` |
| **`flutter_rust_bridge_codegen`** | Génération des bindings Rust ↔ Dart | `flutter_rust_bridge_codegen --version` |
| **Inno Setup 6** *(optionnel)* | Création de l'installeur Windows `.exe` | `iscc` |
| **Android SDK / NDK + `cargo-ndk`** | Compilation APK / AAB `arm64-v8a` | `cargo ndk --version` |

*(Placez vos SDK constructeurs Leica propriétaires dans `leica_sdk/` à la racine, dossier ignoré par Git).*

---

## 2. Commandes de développement & Tests

### Régénérer les bindings Rust ↔ Dart
À exécuter depuis `app/` après toute modification de `rust_core/src/api/topo_api.rs` ou des DTOs :
```powershell
cd app
flutter_rust_bridge_codegen generate
```

### Lancer la suite de tests complète
```powershell
# Tests unitaires & d'intégration Rust (34 tests : math, codage, DXF/DWG, SQLite, E2E)
cd rust_core
cargo test

# Analyse statique & tests Flutter (dont benchmark Canvas 5 000 points / 500 polylignes)
cd ..\app
flutter analyze
flutter test
```

---

## 3. Builds Release Multiplateformes

### Windows (`.exe` + Installeur Inno Setup)
1. Compilez l'application en Release :
   ```powershell
   cd app
   flutter build windows --release
   ```
   Le dossier `app\build\windows\x64\runner\Release\` contient `app.exe`, `rust_core.dll` et le dossier `libredwg\` (`dxf2dwg.exe` + DLLs) copié automatiquement par `CMakeLists.txt`.
2. Générez l'installeur `DistoCAD_Pro_Setup.exe` avec Inno Setup 6 :
   ```powershell
   iscc packaging\windows\distocad_setup.iss
   ```
   L'installeur est produit dans `packaging\windows\output\DistoCAD_Pro_Setup.exe`.

### Android (`.apk` / `.aab`)
La configuration Release (`arm64-v8a`) se trouve dans `app/android/app/build.gradle.kts` :
```powershell
cd app
flutter build apk --release --target-platform android-arm64
# Ou pour Google Play Store :
flutter build appbundle --release --target-platform android-arm64
```
*(En cas d'erreur NDK `did not have a source.properties file`, supprimez le dossier NDK corrompu dans `%LOCALAPPDATA%\Android\sdk\ndk\` puis relancez la commande pour qu'Android Gradle le retélécharge).*

### iOS & macOS via GitHub Actions (`.github/workflows/build_all.yml`)
Le pipeline CI/CD exécute automatiquement à chaque `push` / `pull_request` sur `main` :
1. **`rust-tests`** : `cargo test` sur Ubuntu.
2. **`build-windows`** : télécharge LibreDWG `0.15` win64, exécute `flutter analyze` / `flutter test` et compile `flutter build windows --release`.
3. **`build-android`** : installe `cargo-ndk` + cible `aarch64-linux-android` et compile l'APK Release `arm64-v8a`.
4. **`build-apple`** (`macos-latest`) : compile `flutter build macos --release` et `flutter build ios --release --no-codesign`.

---

## 4. Fonctionnement & Mise à jour du convertisseur DWG intégré

- **Format DXF garanti compatible AutoCAD (`rust_core/src/exporters/dxf_exporter.rs`)** : généré via la crate Rust `dxf` (version **R12 / AC1009** par défaut, fins de ligne CRLF, séparateur décimal `.`, noms de calques assainis `A-Z0-9_-`, filtrage `NaN`/`Infinity`, polylignes à $\ge 2$ sommets distincts, blocs définis dans `BLOCKS`) et validé par re-parsing strict (`validate_dxf_string`) dans `cargo test`.
- **Moteur DWG par défaut** : **LibreDWG 0.15** (`dxf2dwg.exe` et ses 4 DLLs `libredwg-0.dll`, `libiconv-2.dll`, `libpcre2-8-0.dll`, `libpcre2-16-0.dll`) placé dans `packaging/windows/bin/libredwg/` (téléchargé automatiquement en CI, ignoré par Git). Avant chaque conversion DWG, `dwg_converter.rs` valide l'intégrité du DXF source.
- **Mise à jour** : remplacez les binaires de `packaging/windows/bin/libredwg/` par une nouvelle release officielle de LibreDWG et recompilez `flutter build windows --release`.
- **Option ODA File Converter** : pour une compatibilité AutoCAD DWG 2018 maximale, il est recommandé de renseigner le chemin vers `ODAFileConverter.exe` dans la fenêtre d'export (prioritaire sur LibreDWG s'il est configuré).
