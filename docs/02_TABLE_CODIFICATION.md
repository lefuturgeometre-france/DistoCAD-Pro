# 02 — Table de Codification Numérique (Style Covadis)

DistoCAD Pro utilise une codification **100 % numérique** à 4 chiffres (avec paramètre optionnel après un espace), conçue pour être saisie sans regarder l'écran sur un pavé tactile ou un clavier physique.

---

## 1. Syntaxe `[OBJET (2)] [ACTION (1)] [GEOMETRIE (1)]`

Un code complet s'écrit `OOAG` (ex: `2112`) ou `OOAG PARAM` (ex: `3444 0.80`).

### Chiffres 1-2 : Objet / Calque (`OO`)
Identifie la famille métier et le calque DXF de destination (voir tableau complet ci-dessous).

### Chiffre 3 : Action / Statut (`A`)
| Chiffre | Action | Rôle géométrique |
| :---: | :--- | :--- |
| `0` | **Ouverture / Début** | Ouvre une nouvelle polyligne sur le calque de l'objet |
| `1` | **Intermédiaire** | Ajoute un sommet à la polyligne en cours *(implicite si déjà ouverte)* |
| `2` | **Fermeture / Fin** | Ajoute le point et termine la polyligne ouverte |
| `3` | **Clôture** | Ajoute le point, relie au premier point (`0`) et ferme la polyligne |
| `4` | **Point isolé / Symbole** | Insère un bloc/symbole ponctuel (ou point d'un objet multi-points) |

### Chiffre 4 : Géométrie (`G`)
| Chiffre | Géométrie | Rôle géométrique |
| :---: | :--- | :--- |
| `1` | **Arc / Courbe** | Arc par 3 points (`0`, `1`, `2`) ou courbe lissée (Catmull-Rom) |
| `2` | **Ligne droite** | Polyligne à segments droits |
| `3` | **Objet 2 points** | Constructeur automatique 2 pts (ex: plaque rect. 2 pts + largeur, cercle centre+bord) |
| `4` | **Objet 3 points** | Constructeur automatique 3 pts (ex: plaque rect. 3 coins → 4e coin calculé, cercle 3 pts) |

---

## 2. Table des codes par défaut

| Code Objet | Mnémonique | Description | Calque DXF | Couleur (Hex / ACI) | Symbole | Taille défaut |
| :---: | :--- | :--- | :--- | :--- | :--- | :---: |
| `01` | `LIBRE_LIGNE` | Ligne libre | `DESSIN_LIBRE` | `#FFA726` / 30 | `none` | 0.4 |
| `02` | `LIBRE_ARC` | Arc libre | `DESSIN_LIBRE` | `#29B6F6` / 4 | `none` | 0.4 |
| `11` | `BORD_G` | Bordure Gauche | `VOIRIE_BORDURE_G` | `#9E9E9E` / 8 | `none` | 0.4 |
| `12` | `BORD_D` | Bordure Droite | `VOIRIE_BORDURE_D` | `#BDBDBD` / 8 | `none` | 0.4 |
| `13` | `CANIV` | Caniveau | `VOIRIE_CANIVEAU` | `#78909C` / 8 | `none` | 0.4 |
| `14` | `FE` | Fil d'eau | `VOIRIE_FIL_EAU` | `#29B6F6` / 4 | `none` | 0.4 |
| `15` | `BITUME` | Bitume / Enrobé | `VOIRIE_ENROBE` | `#546E7A` / 8 | `none` | 0.4 |
| `16` | `TROT` | Trottoir | `VOIRIE_TROTTOIR` | `#B0BEC5` / 8 | `none` | 0.4 |
| `17` | `AXE` | Axe chaussée | `VOIRIE_AXE` | `#FFA726` / 30 (`DASHED`) | `none` | 0.4 |
| `21` | `MUR` | Mur / Bâti | `BATI_MUR` | `#EF5350` / 1 | `none` | 0.4 |
| `22` | `FAC` | Façade | `BATI_FACADE` | `#E53935` / 1 | `none` | 0.4 |
| `23` | `OUV` | Ouverture / Porte / Fenêtre | `OUVERTURES` | `#26C6DA` / 4 | `none` | 0.4 |
| `24` | `CLOT` | Clôture | `CLOTURE` | `#66BB6A` / 3 | `none` | 0.4 |
| `25` | `POT` | Pilier / Poteau | `BATI_PILIER` | `#FF7043` / 30 | `square` | 0.4 |
| `26` | `ESC` | Escalier | `BATI_ESCALIER` | `#AB47BC` / 6 | `none` | 0.4 |
| `31` | `HERBE` | Herbe / Pelouse | `VEGETATION_SOL` | `#8BC34A` / 3 | `none` | 0.4 |
| `32` | `JARD` | Jardin / Massif | `VEGETATION_MASSIF` | `#AED581` / 3 | `none` | 0.4 |
| `33` | `HAIE` | Haie | `VEGETATION_HAIE` | `#558B2F` / 3 | `none` | 0.4 |
| `34` | `ARBRE` | Arbre *(param: Ø m)* | `VEGETATION` | `#4CAF50` / 3 | `circle` | 0.8 |
| `35` | `TAL_H` | Talus haut | `TOPO_TALUS_HAUT` | `#8D6E63` / 34 (`DASHED`) | `none` | 0.4 |
| `36` | `TAL_B` | Talus bas | `TOPO_TALUS_BAS` | `#A1887F` / 34 (`DASHED`) | `none` | 0.4 |
| `41` | `PLAQ2` | Plaque rect. 2 pts *(param: larg. m)* | `RESEAUX_PLAQUES` | `#42A5F5` / 5 | `none` | 0.6 |
| `42` | `PLAQ3` | Plaque rect. 3 pts | `RESEAUX_PLAQUES` | `#42A5F5` / 5 | `none` | 0.6 |
| `43` | `REG2` | Regard / Plaque circulaire | `RESEAUX_REGARDS` | `#1E88E5` / 5 | `circle` | 0.6 |
| `44` | `COFF` | Coffret technique *(param: larg. m)* | `RESEAUX_COFFRETS` | `#5C6BC0` / 5 | `none` | 0.5 |
| `45` | `CAND` | Candélabre / Poteau | `MOBILIER_CANDELABRE` | `#FFEE58` / 2 | `circle` | 0.4 |
| `46` | `BAC` | Bouche à clé | `RESEAUX_BAC` | `#26A69A` / 4 | `circle` | 0.3 |
| `53` | `REF` | Référence / Cible *(marque auto `is_reference_point = true`)* | `TOPO_REFERENCES` | `#FFCA28` / 2 | `target` | 0.4 |

*(Note : le code `53` — ex. `5342` ou `REF` — marque automatiquement le point comme **Point de repère / Cible** utilisable pour les recalages Helmert et changements de station. Le parseur reste également rétrocompatible avec les anciens codes alphabétiques de Phase 1/2 tels que `MUR D`, `MUR I`, `MUR C`, `ARBRE S 0.5`.)*

---

## 3. Exemples pratiques de levés

### Exemple A : Lever un mur fermé (4 coins)
| Point | Code saisi | Signification |
| :---: | :---: | :--- |
| `P1` | `2102` | Mur (`21`) + Début (`0`) + Ligne droite (`2`) |
| `P2` | `2112` | Mur (`21`) + Intermédiaire (`1`) + Ligne droite (`2`) |
| `P3` | `2112` | Mur (`21`) + Intermédiaire (`1`) + Ligne droite (`2`) |
| `P4` | `2132` | Mur (`21`) + Clôture (`3`) + Ligne droite (`2`) → ferme sur `P1` |

### Exemple B : Lever une bordure gauche + caniveau en parallèle (multi-lignes)
Le moteur maintient un flux indépendant par objet :
- `P1` : `1102` (ouvre `VOIRIE_BORDURE_G`)
- `P2` : `1302` (ouvre `VOIRIE_CANIVEAU` sans fermer la bordure)
- `P3` : `1112` (continue la bordure gauche)
- `P4` : `1312` (continue le caniveau)
- `P5` : `1122` (termine la bordure), `P6` : `1322` (termine le caniveau).

### Exemple C : Plaque rectangulaire 3 points (`42`)
Visez 3 coins consécutifs avec le code `4204` (ou `4244`) : le moteur calcule automatiquement le 4e sommet par parallélogramme et ferme le rectangle sur le calque `RESEAUX_PLAQUES`.

### Exemple D : Arc par 3 points (`02`)
- `P1` : `0201` (Début arc libre)
- `P2` : `0211` (Point de passage sur l'arc)
- `P3` : `0221` (Fin de l'arc) → génère un `ARC` exact en 2D/3D et en DXF/DWG.

---

## 4. Gestion des profils et export/import `.json`

1. Ouvrez **Codes** (`CodingManagerScreen`) depuis le Dashboard ou la barre supérieure d'un relevé.
2. Créez un nouveau profil (ex: *VRD / Voirie*, *Architecture / Bâtiment*, *Réseaux*) ou sélectionnez un profil actif pour le projet courant.
3. Ajoutez, modifiez ou supprimez n'importe quel code (numéro à 2 chiffres, mnémonique, calque, couleur hexadécimale, type de ligne, symbole).
4. Utilisez **Exporter JSON** et **Importer JSON** pour partager votre table entre votre PC Windows et vos terminaux Android/iOS.
