# 01 — Guide Utilisateur (Manuel Terrain & Bureau)

Ce guide décrit l'utilisation complète de **DistoCAD Pro**, depuis la création d'un chantier sur le terrain jusqu'à l'export DWG/PDF au bureau.

---

## 1. Prise en main & Gestion des Projets

Au lancement, le **Dashboard Projets** (`ProjectDashboardScreen`) affiche vos chantiers existants avec barre de recherche et filtres par type (`Plan 2D`, `Façade`, `Relevé 3D`, `Projet Complet`).

### Créer et organiser un projet
1. Cliquez sur **Nouveau Projet** (bouton `+` en bas à droite).
2. Renseignez le **type**, le **nom**, le **client**, l'**adresse** et les **notes initiales**.
3. Le projet s'ouvre sur sa **Fiche Projet** composée de 3 onglets :
   - **Plans & Relevés** : ajoutez autant de plans indépendants que nécessaire (ex: *RDC*, *Façade Sud*, *Terrain*) en choisissant leur mode (`PLAN`, `FACADE`, `3D`). Cliquer sur un relevé ouvre l'espace de travail *Split View*.
   - **Photos** : prenez une photo directement sur mobile ou importez une image sur PC avec légende.
   - **Infos & Notes** : éditez les métadonnées client et tenez un carnet de notes de chantier.

### Transfert Mobile ↔ PC (`.distocad`)
- **Exporter** : dans le menu `⋮` d'une carte projet sur le Dashboard, sélectionnez **Exporter (.distocad)**. L'archive ZIP générée embarque la base SQLite du projet, les photos, les notes et les règles de codification.
- **Importer** : cliquez sur **Importer .distocad** dans la barre supérieure du Dashboard. Les identifiants SQLite sont automatiquement réalloués pour éviter tout conflit.

---

## 2. Connexion au Leica DISTO X4 + DST 360

Dans le panneau latéral droit de l'espace de travail :
- **Bascule Mode Simulateur / Mode DISTO Réel** : utilisez le bouton de mode matériel pour développer/tester sans laser ou vous connecter au matériel réel.
- **Mode Simulateur** : saisissez $Hz$ (°), $V$ (°) et $D_i$ (m), ou cliquez sur **Simuler une pièce rectangulaire** pour générer instantanément 4 mesures cohérentes.
- **Mode Réel & Mise à niveau P2P** :
  1. Activez le Bluetooth et lancez le scan depuis le panneau matériel.
  2. Sélectionnez votre **Leica DISTO X4**.
  3. Ouvrez l'**Assistant Mise en Station P2P (DST 360)** pour vérifier l'inclinaison du trépied (voyant vert dans la tolérance), renseigner la hauteur d'appareil $h_i$ et déclencher la visée laser à distance.

---

## 3. Gestion des Stations & Recalage

Par défaut, une station initiale `ST1` est créée à $(1000.00, 1000.00, 100.00)$ avec $h_i = 1.50\text{ m}$ et $G_0 = 0$.

### Changer de station / Recalage
Cliquez sur **Changer de station / Recalage** dans le sélecteur de station. Deux modes sont disponibles :

1. **Mode A — Revenir sur une station existante** :
   - Sélectionnez une station déjà enregistrée (ex: `ST1`).
   - Visez un point de repère connu pour recalibrer l'orientation $G_0$ (affichage immédiat de l'écart angulaire et métrique).
2. **Mode B — Station libre (Helmert) avec Détection Automatique des 3 Repères** :
   - Marquez au préalable vos cibles fixes comme **Points de repère** (bouton `Repère` sur un point).
   - Installez le DISTO sur la nouvelle station et visez **3 points de repère** (ou plus) **sans avoir à indiquer leur matricule**.
   - Cliquez sur **Détection Auto (3+ repères)** : le moteur Rust compare les triangles 2D/3D et propose automatiquement l'appariement (ex: `V1 → REP_04`, `V2 → REP_07`, `V3 → REP_12`).
   - Contrôlez les résidus $\Delta XY$ et $\Delta Z$ en millimètres :
     - **Vert** : $< 5\text{ mm}$ (excellent)
     - **Orange** : $5\text{ à }10\text{ mm}$ (acceptable)
     - **Rouge** : $> 10\text{ mm}$ (à revérifier)
   - Validez pour activer la nouvelle station.

### Rapport des écarts de stations & Contrôle topographique
Cliquez sur **Rapport Écarts Stations** (dans le sélecteur de stations ou sur un relevé de la Fiche Projet) pour consulter :
- La liste de toutes les stations (`INITIALE`, `RETOUR`, `LIBRE_HELMERT`), leurs coordonnées $(X_s, Y_s, Z_s)$, $G_0$, $h_i$ et le nombre de points levés.
- Les résidus détaillés ($\Delta X, \Delta Y, \Delta XY, \Delta Z$ en mm) pour chaque repère visé ainsi que les contrôles de fermeture ($\Delta G_0$, écart de distance).
- Le statut automatique selon les seuils configurables (par défaut $5\text{ mm}$ Alerte, $10\text{ mm}$ Tolérance) : **`CONFORME`**, **`ALERTE`** ou **`HORS_TOLERANCE`**.
- L'export dédié en **PDF** ou **CSV** (également inclus automatiquement dans le Rapport PDF complet du projet).

---

## 4. Mesure & Codification Tachéomètre

DistoCAD Pro suit le workflow strict **« Mesure d'abord, Codification ensuite »** :
1. Cliquez sur **Mesurer** (ou déclenchez le DISTO) : le point est immédiatement enregistré, affiché en surbrillance sur le croquis et sélectionné.
2. Attribuez son code via le **Menu Tachéomètre hiérarchique** :
   - **Navigation tactile ou clavier (`1`–`9`)** : parcourez les 4 niveaux (`Catégorie → Objet → Action → Géométrie`).
   - **Saisie rapide experte** : tapez directement les 4 chiffres (ex: `2112` pour *Bâti > Mur > Intermédiaire > Ligne droite*) au clavier physique ou tactile : les 4 niveaux sont traversés et le code est appliqué immédiatement.
   - **Touches utiles** : `0` (hors niveau Action) ou `⌫` (`Backspace`) pour remonter d'un niveau, `Entrée` pour valider, barre des **4 derniers codes** en haut pour répéter en 1 clic.
   - *(Voir la référence complète dans [02 — Table de Codification](02_TABLE_CODIFICATION.md)).*

### Édition manuelle & Calques
Sur le Canvas 2D, la barre supérieure gauche permet de compléter le plan sans altérer les observations brutes :
- **Relier** : cliquez sur 2 points ou plus puis sur **Tracer**.
- **Arc 3 pts** : sélectionnez 3 points existants pour tracer un arc manuel.
- **Point** : créez un point manuel par clic (ou accrochage **OSNAP** sur un sommet DXF) ou saisie $(X, Y, Z)$.
- **Texte libre** & **Note** : ajoutez des annotations DXF (`TEXT`) ou des punaises de chantier cliquables.
- **Mesure 2 pts** & **Surface** : obtenez $D_h, D_i, \Delta Z$, gisement, pente % ou l'aire ($m^2$) et le périmètre ($m$) d'une polyligne fermée.
- **Annuler / Rétablir (`Undo` / `Redo`)** : disponibles dans la barre supérieure.
- **Tiroir Calques** (icône calques à droite) : affichez/masquez les calques système, métier et fonds de plan DXF, et activez/désactivez l'accrochage OSNAP.

---

## 5. Organisation par 9 Menus & Gestion Multi-Façades

L'espace de travail s'organise autour d'une barre de navigation latérale (`NavigationRail` sur PC/tablette, `Drawer` sur mobile) à **9 menus dédiés** afin de garder l'écran **Levé & Codes** 100 % dégagé :
1. **Levé & Codes** : croquis interactif, bouton **MESURER** et menu tachéomètre hiérarchique.
2. **Connexion** : scan Bluetooth, appairage DISTO X4, bascule Réel/Simulateur, niveau P2P, Transfer PC.
3. **Temps Réel** : LCD virtuel ($D_i, D_h, Hz, V, X, Y, Z$), pilotage Laser/Tracking, épinglage mini-bandeau.
4. **Stations** : liste des stations, création, retour sur station, recalage Helmert, gestion des repères.
5. **Points** : tableau complet filtrable/recherchable, édition et centrage sur le croquis.
6. **Façades** : gestion **Multi-Façades** (`Façade Nord`, `Façade Sud`, etc.) avec création à 2 ou $N$ points, renommage, suppression et réglage de la **tolérance de profondeur $\pm W$** (ex: $\pm 1.5\text{ m}$).
7. **Contrôle** : Rapport des écarts de stations, mesure 2 pts, surface, COGO, calques et fonds DXF/CSV.
8. **Implantation** : sélection de cible et guidage visuel temps réel ($\Delta Hz, \Delta D_h, \Delta Z$).
9. **Export** : DXF (Plan / Façade spécifique / **toutes les façades en lot** / 3D), DWG 1-clic, CSV, LandXML, PDF et `.distocad`.

En haut du Canvas :
- **Plan 2D (Dessus)** : vue en plan classique $(X, Y)$ avec grille métrique, zoom molette/pincement et pan.
- **Façade (Élévation)** : basculez instantanément entre toutes vos façades enregistrées via le menu déroulant de la barre supérieure.
- **Vue 3D** : orbite 360° (clic gauche / 1 doigt), pan (clic droit / 2 doigts), zoom (molette / pincement) et préréglages **Dessus / Face / Droite / Isométrique**.
- **Split 2D/3D** : disponible sur grand écran (PC) pour travailler simultanément en plan et en 3D.
- **Mode Plein Soleil** : icône Soleil dans la barre supérieure pour basculer sur un thème blanc pur à contraste maximal en extérieur.

---

## 6. Outils Avancés (Fonds de plan, Implantation, COGO, Transfer PC)

- **Import Fond de plan DXF & Points CSV/TXT** (icône *Importer* dans la barre supérieure) : importez un semis de points en tant que repères ou un DXF en fond de plan verrouillé (opacité et niveaux de gris réglables, accrochage **OSNAP**).
- **Mode Implantation** : cliquez sur l'icône **Implanter** (`navigation`) sur un point sélectionné ou dans la liste des points. L'écran de guidage affiche en direct $\Delta Hz$ (degrés et grades), $\Delta D_h$ (avancer/reculer) et $\Delta Z$ (monter/descendre), passant au vert sous la tolérance définie.
- **Calculs COGO** (icône calculatrice) :
  - *Intersection de 2 droites* (4 points → création du point d'intersection)
  - *Projection orthogonale* (abscisse et déport sur segment)
  - *Décalage parallèle (Offset)* à gauche, à droite ou fermé
  - *Division de segment* en $N$ parties égales.
- **Transfer PC (Windows)** : dans le panneau de mesure sur Windows, activez la copie presse-papiers automatique ou l'**Injection Clavier (*Keyboard Wedge*)** pour envoyer chaque mesure (`X;Y;Z`, etc.) directement dans Excel, AutoCAD ou Covadis.

---

## 7. Exports (DXF, DWG, CSV, LandXML, PDF)

Cliquez sur l'icône **Exporter** dans la barre supérieure :
- **DXF (AC1015)** : choix du mode (`Plan 2D`, `Façade U/V`, `3D`) et de la précision $Z$ (2 ou 3 décimales).
- **DWG 1-clic (LibreDWG intégré)** : génère le DXF puis le convertit silencieusement en `.dwg` (`ACAD2000` à `ACAD2018`) avec barre de progression, validation de l'en-tête et bouton **Ouvrir le dossier**. *(Un moteur externe ODA File Converter reste configurable en option).*
- **CSV / TXT** : séparateur (`;`, `,`, Tab) et colonnes personnalisables.
- **LandXML** : export standard `CgPoints` + `PlanFeatures`.
- **Rapport PDF** : dossier complet style *DISTO Plan* (cartouche projet, croquis, stations, résidus, listing des points, planche photos).
