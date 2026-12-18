# 05 — Intégration Matériel & SDK Leica (DISTO X4 + DST 360)

## 1. Architecture de la couche matérielle (`DistoHardwareService`)

L'interface UI ne communique jamais directement avec les SDK constructeurs. Elle utilise le contrat abstrait `DistoHardwareService` (`app/lib/features/hardware/disto_hardware_service.dart`), qui expose :

- `DistoStatus get status` : état connecté, nom, batterie, `bubbleLevelOk`, `dst360Attached`.
- `DistoLiveTelemetry get latestTelemetry` : dernière trame (`distanceM`, `hzDeg`, `vDeg`, `tiltXDeg`, `tiltYDeg`, `tiltValid`, `tiltSource`, `inclinationStatus`, `isTracking`...).
- `Stream<DistoLiveTelemetry> get telemetryStream` : flux de télémétrie (LCD, bulle, curseur laser).
- `Stream<RawDistoMeasurement> get measurementStream` : mesures exploitables (levé).
- `connect()`, `disconnect()`, `startScan()`, `triggerSingleMeasurement()`, `startContinuousMeasurement()`, `stopContinuousMeasurement()`, `clearDevice()`, `startP2PMode()`.

Deux implémentations interchangeables :

1. **`SimulatedDistoService`** *(disponible uniquement en mode Debug/Développement ; entièrement masqué et désactivé en `kReleaseMode`)* : saisie manuelle $(Hz, V, D_i)$, pièce rectangulaire de test, et **suivi continu à 1 s** identique au matériel.
2. **`RealDistoService`** : pont vers les plugins natifs via `MethodChannel("distocad/hardware_cmd")` et `EventChannel("distocad/hardware_stream")`.

> **Détection réelle du DST 360** : le DISTO X4 expose les UUID P2P (`3AB1010F`) même sans adaptateur DST 360. `dst360Attached` est donc initialisé à `false` à chaque connexion et n'est activé que si la sonde `getSoftwareVersion fta` sur `DISTOCOM` retourne une version valide (non erreur `@E`/`Err`) ou si une trame `IMU_P2P` contient un angle horizontal $Hz$ non nul ($|Hz| > 10^{-4}\text{ rad}$). Sans DST 360, les commandes de distance simple (`'g'` sur `DS_COMMAND`) sont utilisées sans forcer le mode P2P (`raiseEvent 100`).

---

## 2. Unités et signification des trames

| Champ | Unité native | Conversion | Remarque |
|---|---|---|---|
| Distance (IMU_BASIC, DS_DISTANCE) | m (float Little-Endian) | aucune | `-9999` = valeur invalide |
| `inclination` (IMU_BASIC) | radian si `incl_unit == 0`, sinon unité affichée par l'appareil | × 180/π | angle vertical $V$ de la visée |
| `direction` (IMU_BASIC) | radian | × 180/π | azimut $Hz$ |
| `Hz` / `Ve` (IMU_P2P) | radian | × 180/π | angles P2P du DST 360 |
| Quaternion (IMU_QUATERNION) | sans unité (4 floats normalisés) | `atan2` / `asin` → degrés | 2 axes de la bulle |
| `inclinationStatus` (IMU_P2P) | code entière (int16) | affiché tel quel | `0` = mesure valide |

> Les flottants BLE sont **Little-Endian** (`std::memcpy` côté C++, `ByteOrder.LITTLE_ENDIAN` côté Kotlin).

---

## 3. Intégration par plateforme

### Android — Plugin Kotlin (`LeicaDistoPlugin.kt`)

- **Emplacement** : `app/android/app/src/main/kotlin/com/distocad/app/LeicaDistoPlugin.kt`.
- **SDK** : `app/android/app/libs/sdk-release.aar` (copie de `leica_sdk/DISTO_SDK_united_for_Android_V1.11.4_EN/.../Library/sdk-release.aar`), déclaré dans `app/android/app/build.gradle.kts` (`implementation(files("libs/sdk-release.aar"))`).
- **Rôle** : scan BLE, connexion GATT, activation des notifications/indications (`CCCD` = `ENABLE_INDICATION_VALUE` si la caractéristique l'exige), lecture de la batterie, réception $D_i$, $Hz$, $V$, quaternion, statut P2P.
- **Mode P2P (Yeti)** : la mesure simple utilise `raiseEvent 10` sur `IMU_DISTOCOM_RECEIVE (3AB10120)` ; le mode P2P utilise `raiseEvent 100`. Sur un DISTO BLE classique, la commande reste `g` sur `DS_COMMAND`.
- **Robustesse** : reconnexion automatique après 2 s, `resetTilt()` à chaque connexion, deux surcharges de `onCharacteristicChanged` (API < 33 et API 33+ avec `value: ByteArray`).

### Windows — Plugin C++ (`leica_disto_plugin.cpp`)

- **Emplacement** : `app/windows/runner/leica_disto_plugin.cpp` / `.h`, compilés dans `CMakeLists.txt` avec WinRT BLE.
- **Rôle** : même profil GATT, décodage quaternion, émission des événements vers Dart.
- **Threads** : WinRT initialisé en MTA (`SafeInitMta()`), zéro `.get()` bloquant sur le thread UI, callbacks protégés par `try/catch`.

### iOS — Driver BLE Swift (`LeicaDistoPlugin.swift`)

- **Emplacement** : `app/ios/Runner/LeicaDistoPlugin.swift` (`CoreBluetooth`).
- Le profil GATT reste le même. L'UI mobile (bandeau compact, sélecteur `Carte / Clavier / Les deux`, rappel du dernier code) est commune à Android et iOS.

### Caractéristiques BLE utilisées

| Nom | UUID | Contenu |
|---|---|---|
| Service DISTO | `3AB10100-F831-4395-B29D-570977D5BF94` | service principal |
| DS_DISTANCE | `3AB10101-…` | float distance (m) |
| DS_INCLINATION | `3AB10103-…` | float inclinaison (rad) |
| DS_DIRECTION | `3AB10105-…` | float azimut (rad) |
| DS_COMMAND | `3AB10109-…` | commandes 1 octet (`g`, `t`, `s`, `p`, `o`) |
| IMU_BASIC_MEASUREMENTS | `3AB1010D-…` | distance + inclinaison + direction (rad) |
| IMU_P2P | `3AB1010F-…` | Hz + Ve (rad) + statut d'inclinaison |
| **IMU_QUATERNION** | `3AB10110-…` | qX, qY, qZ, qW (float) + flags |
| IMU_DISTOCOM_RECEIVE | `3AB10120-…` | commandes texte (`raiseEvent 10/100`) |
| IMU_DISTOCOM_TRANSMIT / EVENT | `3AB10121` / `3AB10122` | réponses texte |
| Batterie | `180F` / `2A19` | pourcentage |

---

## 4. Mesure continue — boucle logicielle à 1 seconde

`RealDistoService` ne dépend plus du mode *tracking* natif pour cadencher les mesures :

```
Timer.periodic(1000 ms) → _pollSingleMeasurementForTracking()
                         ├─ si _isMeasurementInFlight : attendre
                         │   (sauf dépassement du timeout 2,5 s)
                         └─ sinon triggerSingleMeasurement()
```

- **Propriétaire unique** : c'est `RealDistoService` qui porte `isTracking`. Les trames natives ne réécrivent jamais ce drapeau (seul le mode tracking natif, non utilisé, le fournit).
- **Verrou anti-chevauchement** : `_isMeasurementInFlight` + `_inFlightStartedAt`.
- **Timeout de sécurité** : `2,5 s` (`RealDistoService.inFlightTimeout`). Une trame perdue ne bloque jamais la boucle.
- **Libération du verrou** : à chaque événement `measurement` renvoyé par le natif. Les plugins émettent désormais la mesure **même pendant le suivi** ; Dart ne la transmet jamais au relevé quand `isTracking == true`, ni quand la trame répond à une demande de la boucle (cas d'un « Stop » pendant une mesure en cours).
- **Arrêt immédiat** : `stopContinuousMeasurement()` annule le `Timer`, remet `isTracking = false` et publie la télémétrie.
- **Effet** : LCD, bulle et curseur laser se rafraîchissent chaque seconde ; **aucun point n'est créé automatiquement** par le suivi (seul le menu **Levé & Codes** enregistre une mesure simple, et le bouton **Enregistrer le point** du menu **Temps Réel** enregistre à la demande).

---

## 5. Bulle P2P — décodage réel

### Avec DST 360 (source `quaternion`) et orientation Smart Room (X4 seul)

Paquet `IMU_QUATERNION` (18 octets) :

```
[0..4]   float qX
[4..8]   float qY
[8..12]  float qZ
[12..16] float qW
[16..18] int16 timestampAndFlags
```

Normalisation puis angles (`DecodeQuaternionLeicaYUp` en C++ / `handleQuaternion` en Kotlin) :

```
roll  = atan2(2(qw·qx + qy·qz), 1 − 2(qx² + qy²))   → degrés
pitch = asin(2(qw·qy − qz·qx))                      → degrés

# Azimut horaire Smart Room (invariant au roulis ±90° sur le côté) :
lx = 2(qx·qz + qw·qy)
lz = 1 − 2(qx² + qy²)
hzCw = atan2(lx, lz)                                → degrés [0..360[

# Élévation verticale de l'axe laser local X (invariant au roulis !) :
r10 = 2(qx·qy + qw·qz)
elevDeg = acos(|r10|)                               → ~4°–9° sur mur horizontal, ~89° vers plafond
lastVDeg = 90 − elevDeg                             → ~1° vers plafond (détecté ≥ 40° d'élévation)
```

- **Sécurité sans DST 360** : si `dst360Attached == false`, le DISTO X4 seul ne fournit pas d'angles horizontaux absolus utilisables pour un levé topographique complet : l'onglet **Temps Réel** masque/désactive l'injection dans le levé et les mesures restent des mesures simples (utilisables en *Smart Room*, *Plan Simple*, *Photo Cotée* ou dans les champs texte/notes).
- `tiltX` = **roll** (rotation autour de l'axe de visée) → déplacement horizontal de la bulle.
- `tiltY` = **pitch** (rotation autour de l'axe latéral) → déplacement vertical de la bulle (inversé à l'écran : `dy = −tiltY`).
- `tiltSource = "quaternion"`, `tiltValid = true` : la bulle est un **niveau 2 axes en direct**.
- `inclinationStatus` est affiché si différent de `0`.

### Avec le DISTO X4 seul (source `inclination`)

- Aucune inclinaison continue hors mesure. Le plugin expose la **dernière inclinaison mesurée** : `tiltY = V − 90°`, `tiltX = 0`.
- L'UI l'indique explicitement (« Dernière inclinaison mesurée — il y a N s ») et ne la considère **jamais** comme un niveau 2 axes : `tiltIsTwoAxis == false`, donc pas de voyant « dans la tolérance ».
- Pour rafraîchir la valeur : lancez une mesure ou le suivi 1 s.

### Simulateur

- `tiltSource = "simulated"`, valeurs animées à chaque trame ; la bulle se comporte comme un vrai niveau 2 axes.

### Axes et vérification terrain

Les valeurs **X** et **Y** en degrés sont affichées à côté de la bulle. Sur le terrain, inclinez le DST 360 vers la droite puis vers l'avant : la bulle doit suivre le même sens que le niveau physique. Si votre montage inverse un axe, le signe se corrige dans `roll_deg`/`pitch_deg` (C++), `handleQuaternion` (Kotlin) ou `P2PBubblePanel`.

---

## 6. Configuration Android et compilation de l'APK

### Configuration vérifiée

- `compileSdk = 37` (exigé par `permission_handler_android` 13.x), `targetSdk` = valeur Flutter, `minSdk = 27` (exigé par `sdk-release.aar`), `ndkVersion = "28.2.13676358"`.
- `ndk { abiFilters += listOf("arm64-v8a") }` : un seul ABI, compatible avec tous les téléphones Android récents.
- `rust_core` compilé pour `aarch64-linux-android` via `rust_builder` (cargokit) et le NDK `28.2.13676358`.
- Signature : `release` signé avec la clé **debug** tant qu'aucun keystore de production n'est configuré (installation directe possible).
- Permissions (`AndroidManifest.xml`) : `BLUETOOTH` / `BLUETOOTH_ADMIN` (`maxSdkVersion=30`), `BLUETOOTH_SCAN` (`neverForLocation`), `BLUETOOTH_CONNECT`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`.
- Le plugin est enregistré dans `MainActivity.configureFlutterEngine()`.

### Commandes

> Prérequis : Android SDK Platform 37 et NDK `28.2.13676358` installés (Android Studio → SDK Manager → onglet *SDK Tools*), puis `rustup target add aarch64-linux-android`.

```bash
rustup target add aarch64-linux-android
cd app
# APK arm64-v8a (téléphones Android récents, recommandé)
flutter build apk --release --target-platform android-arm64

# APK universel : ajoutez d'abord les cibles Rust armv7 et x86_64, puis :
# rustup target add armv7-linux-androideabi x86_64-linux-android
# flutter build apk --release
```

Fichier produit : `app/build/app/outputs/flutter-apk/app-release.apk`.

> Le projet limite volontairement `abiFilters` à `arm64-v8a` (`app/android/app/build.gradle.kts`) et le NDK utilisé est `28.2.13676358`.

Pour installer sur le téléphone :

```bash
adb install -r app/build/app/outputs/flutter-apk/app-release.apk
```

---

## 7. Dépannage matériel

- **Le DISTO n'apparaît pas au scan** : vérifiez le Bluetooth du DISTO X4, fermez *Leica DISTO Plan* (un seul client BLE à la fois), accordez Bluetooth + Localisation sur Android 12+.
- **Erreur 245** : conflit d'état P2P / DST 360. Posez le X4 sur le DST 360, nivelez, cliquez sur **Clear DISTO**, puis relancez le mode P2P.
- **La bulle reste sur « Dernière inclinaison mesurée »** : le quaternion DST 360 n'arrive pas. Vérifiez que le DST 360 est bien clipsé, que le mode P2P est lancé (`raiseEvent 100`) et consultez **Logs & Diagnostic** : la ligne `IMU_QUATERNION` doit apparaître.
- **La mesure continue s'arrête ou saute des secondes** : consultez les lignes `Mesure continue` du journal. Un timeout de 2,5 s indique une trame perdue ; la boucle reprend seule à la seconde suivante.
- **Vérifier les trames brutes** : **Logs & Diagnostic** affiche `[BLE_RAW]` (UUID, longueur, hexadécimal), `IMU_BASIC`, `IMU_P2P`, `IMU_QUATERNION`.
- **Crash Bluetooth Windows (`abort()`)** : WinRT est initialisé en MTA et chaque appel BLE est isolé par `try/catch`. La dépendance `permission_handler_windows` demande `nuget.exe` dans le `PATH` (`winget install Microsoft.NuGet`).
- **Erreur 243 (Mode de mesure incompatible)** : survient lorsqu'une commande de distance simple est envoyée alors que le DISTO X4 est couplé au DST 360. Lorsque `dst360Attached` est actif, DistoCAD Pro maintient le mode P2P (`raiseEvent 100`) même en mode *Plan Simple* et utilise la distance issue de `DistanceDC` (`raiseEvent 10`). Sans DST 360, la commande classique `'g'` sur `DS_COMMAND` (`3AB10109`) est utilisée.
- **Bulle P2P & rafraîchissement en direct** : l'Assistant Mise en Station P2P interroge activement `refreshTilt` toutes les 1 s (`IMU_QUATERNION` `3AB10110` et `IMU_P2P` `3AB1010F`) sans déclencher le laser, tout en normalisant les angles autour de `0.0°`.
