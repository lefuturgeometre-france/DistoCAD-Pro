# 05 — Intégration Matériel & SDK Leica (DISTO X4 + DST 360)

## 1. Architecture de la couche matérielle (`DistoHardwareService`)

L'interface UI ne communique jamais directement avec les SDK constructeurs. Elle utilise le contrat abstrait `DistoHardwareService` (`app/lib/features/hardware/disto_hardware_service.dart`), qui expose :
- `Stream<DistoStatus> get statusStream` (état connecté, nom de l'appareil, batterie %, niveau à bulle OK)
- `Stream<RawDistoMeasurement> get measurementStream` (`hzDeg`, `vDeg`, `slopeDistM`)
- `connect()`, `disconnect()`, `triggerMeasurement()`, `scanDevices()`.

Deux implémentations interchangeables existent :
1. **`SimulatedDistoService`** : simulateur intégré permettant la saisie manuelle $(Hz, V, D_i)$ et la génération d'une pièce rectangulaire de test.
2. **`RealDistoService`** : pont vers les plugins natifs via `MethodChannel("com.distocad/leica_disto")` et `EventChannel("com.distocad/leica_disto_events")`.

---

## 2. Intégration par plateforme

### Android — Plugin Kotlin (`LeicaDistoPlugin.kt`)
- **Emplacement** : `app/android/app/src/main/kotlin/com/distocad/app/LeicaDistoPlugin.kt` et `app/android/app/libs/sdk-release.aar` (déclaré dans `app/android/app/build.gradle.kts`).
- Encapsule le SDK Leica Android (scan BLE, connexion au DISTO X4 + DST 360, réception des trames $Hz, V, D_i$, inclinaison, batterie, déclenchement laser à distance).

### Windows — Plugin C++ (`leica_disto_plugin.cpp`)
- **Emplacement** : `app/windows/runner/leica_disto_plugin.cpp` et `.h`, compilés dans `CMakeLists.txt` avec `windowsapp.lib` (WinRT BLE / SDK Leica Windows dans `leica_sdk/`).
- Envoie les mesures vers Dart via `EventChannel`.
- Fonctionne conjointement avec `TransferPcService` (`app/lib/features/hardware/transfer_pc_service.dart`) qui utilise l'API Win32 `SendInput` pour l'injection clavier (*Keyboard Wedge*).

### iOS — Driver BLE GATT Swift (`LeicaDistoPlugin.swift`)
- **Emplacement** : `app/ios/Runner/LeicaDistoPlugin.swift` utilisant `CoreBluetooth`.
- Profil GATT DISTO X4 configuré :
  - Service : `3AB10100-F831-4395-B29D-570977D5BF94`
  - Caractéristique Distance : `3AB10101-F831-4395-B29D-570977D5BF94`
  - Caractéristique Angles (Hz / V) : `3AB10102-F831-4395-B29D-570977D5BF94`
  - Caractéristique Commandes : `3AB10109-F831-4395-B29D-570977D5BF94`

---

## 3. Permissions OS requises

### Android (`app/android/app/src/main/AndroidManifest.xml`)
- `BLUETOOTH`, `BLUETOOTH_ADMIN` (`maxSdkVersion="30"`)
- `BLUETOOTH_SCAN` (`usesPermissionFlags="neverForLocation"`), `BLUETOOTH_CONNECT` (Android 12+)
- `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`

### iOS (`Info.plist`)
- `NSBluetoothAlwaysUsageDescription` (accès Bluetooth BLE pour le DISTO X4)
- `NSCameraUsageDescription` / `NSPhotoLibraryUsageDescription` (photos de chantier)

---

## 4. Dépannage matériel

- **Le DISTO n'apparaît pas au scan** : vérifiez que le Bluetooth du DISTO X4 est actif, que l'appareil n'est pas déjà appairé avec *Leica DISTO Plan* en arrière-plan, et que les permissions Bluetooth + Localisation sont accordées sur Android.
- **Inclinaison DST 360 hors tolérance** : ouvrez l'assistant **Mise en station P2P** et ajustez le trépied jusqu'à ce que le niveau à bulle virtuel passe au vert.
- **Vérifier les trames reçues** : ouvrez **Logs & Diagnostic** (icône terminal) pour consulter chaque trame brute `Hz`, `V`, `Di` et exporter le journal en `.txt`.
- **Crash Bluetooth Windows (`abort() has been called`) & `Nuget.exe`** :
  - Le plugin C++ (`app/windows/runner/leica_disto_plugin.cpp`) initialise WinRT via `SafeInitMta()` sur des threads workers MTA (zéro `.get()` sur le thread UI STA) et encapsule tous les appels et callbacks BLE/GATT dans des blocs `try/catch`. Si le Bluetooth Windows est éteint ou absent, l'application remonte une erreur propre dans le journal de diagnostic sans jamais planter.
  - La dépendance `permission_handler_windows` requiert `nuget.exe` dans le `PATH` lors du build Windows (`winget install Microsoft.NuGet`).
- **Spécificités DISTO X4 + DST 360 (Yeti P2P)** :
  - D'après `YetiDevice.getAvailableCommands()` dans le SDK officiel Leica, seules les commandes `Custom`, `DistanceDC` (`raiseEvent 10`), `StartMeasurePlan` (`raiseEvent 100`), `StartSmartRoom` (`raiseEvent 200`) et `StartBaseMode` (`raiseEvent 300`) sont supportées en mode P2P. Le pilotage **Laser ON/OFF** (`o`/`p` des modèles BLE classiques) n'est **pas** supporté par le firmware DISTO X4 en mode P2P et a donc été retiré de l'interface.
  - La **Mesure Continue** est assurée côté logiciel (`RealDistoService`) par une boucle `Timer` toutes les **500 ms** appelant `triggerSingleMeasurement()`, protégée par un verrou anti-chevauchement (`_isMeasurementInFlight`, timeout de sécurité 2 s) pour éviter de saturer le DISTO X4 et de déclencher l'erreur 245.
