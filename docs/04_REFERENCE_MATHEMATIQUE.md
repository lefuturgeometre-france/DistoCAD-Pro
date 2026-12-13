# 04 — Référence Mathématique (`rust_core/src/math/` & `coding/geometry.rs`)

Toutes les formules ci-dessous sont implémentées en double précision (`f64`) dans `rust_core` et couvertes par des tests unitaires (`cargo test`).

---

## 1. Conversion Polaire 3D → Cartésien (`polar.rs`)

### Conventions d'angles
- **Gisement / Angle horizontal ($Hz$)** : en radians, **Nord ($+Y$) = $0$**, sens **horaire** (Est $+X$ = $\pi/2$).
- **Angle vertical ($V$)** : angle zénithal en radians ($0$ = zénith $+Z$, $\pi/2$ = horizontale, $\pi$ = nadir).

### Équations
À partir d'une station $(X_s, Y_s, Z_s, G_0, h_i)$ et d'une observation $(Hz, V, D_i, h_t)$ :

$$G = G_0 + Hz$$

$$D_h = D_i \cdot \sin(V)$$

$$X = X_s + D_h \cdot \sin(G)$$

$$Y = Y_s + D_h \cdot \cos(G)$$

$$Z = Z_s + h_i + D_i \cdot \cos(V) - h_t$$

---

## 2. Transformation de Helmert 2D/3D (`helmert.rs`)

Pour un relèvement libre sur $N \ge 2$ points de référence connus $(X_i, Y_i, Z_i)$ visés en coordonnées locales $(x_i, y_i, z_i)$ depuis la nouvelle station :

1. Calcul des barycentres $(\bar{X}, \bar{Y})$ et $(\bar{x}, \bar{y})$, puis des coordonnées centrées $(\Delta X_i, \Delta Y_i)$ et $(\Delta x_i, \Delta y_i)$.
2. Orientation optimale $G_0$ par moindres carrés :

$$A = \sum_{i=1}^{N} (\Delta X_i \Delta x_i + \Delta Y_i \Delta y_i), \qquad B = \sum_{i=1}^{N} (\Delta X_i \Delta y_i - \Delta Y_i \Delta x_i)$$

$$G_0 = \operatorname{atan2}(B, A) \pmod{2\pi}$$

3. Facteur d'échelle $k = 1$ (rigide par défaut) ou $k = \frac{\sqrt{A^2 + B^2}}{\sum (\Delta x_i^2 + \Delta y_i^2)}$.
4. Translation de la station :

$$X_s = \bar{X} - k(\bar{x}\cos G_0 + \bar{y}\sin G_0), \qquad Y_s = \bar{Y} - k(-\bar{x}\sin G_0 + \bar{y}\cos G_0)$$

5. Altitude $Z_s$ par moyenne pondérée ($w_i = \frac{1}{D_{h,i}^2 + 1}$) :

$$Z_s = \frac{\sum w_i \cdot (Z_i - (h_i + D_i \cos V_i - h_t))}{\sum w_i}$$

6. Résidus par point $(\Delta x_i, \Delta y_i, \Delta xy_i, \Delta z_i)$ et écarts-types globaux $\text{RMS}_{XY}$ et $\text{RMS}_Z$ :

$$\Delta xy_i = \sqrt{\Delta x_i^2 + \Delta y_i^2}, \qquad \text{RMS}_{XY} = \sqrt{\frac{1}{N}\sum_{i=1}^{N} \Delta xy_i^2}, \qquad \text{RMS}_Z = \sqrt{\frac{1}{N}\sum_{i=1}^{N} \Delta z_i^2}$$

Ces indicateurs (exprimés en millimètres dans le **Rapport de Stations & Écarts**) sont comparés aux seuils `warn_threshold_mm` et `fail_threshold_mm` pour attribuer le statut `CONFORME`, `ALERTE` ou `HORS_TOLERANCE`.

---

## 3. Détection automatique des 3 points de repère (`auto_match.rs`)

À partir de $M \ge 3$ visées locales sans matricule et d'une liste de $K \ge 3$ points candidats connus :
1. Prend les 3 premières visées locales et calcule leurs distances 2D et 3D deux à deux ainsi que le produit vectoriel orienté `cross2d`.
2. Parcourt les triplets ordonnés $(A, B, C)$ de candidats :
   - Vérifie la congruence des 3 côtés (en 3D et en 2D) dans la tolérance `tolerance_m` (ex: $0.03\text{ m}$).
   - Vérifie la cohérence du sens de rotation (`cross2d` de même signe que les visées locales).
3. Pour chaque triplet compatible, résout la transformation de Helmert, projette les éventuelles visées supplémentaires ($> 3$) pour associer le candidat le plus proche, puis retient l'appariement minimisant le $\text{RMS}_{XY}$.

---

## 4. Projection sur Plan de Façade (`facade.rs`)

- **2 points** : l'axe horizontal unitaire $\vec{u} = (u_x, u_y)$ va du point 1 vers le point 2 ; la normale est $\vec{n} = (-u_y, u_x)$.
- **$N > 2$ points** : ajustement aux moindres carrés par ACP 2D (vecteur propre principal de la matrice de covariance : $\theta = \frac{1}{2}\operatorname{atan2}(2 S_{xy}, S_{xx} - S_{yy})$).
- Projection d'un point $(x, y, z)$ dans le repère vertical $(U, V, W)$ :

$$U = (x - x_0) u_x + (y - y_0) u_y, \qquad V = z, \qquad W = (x - x_0) n_x + (y - y_0) n_y$$

---

## 5. Constructeurs géométriques (`coding/geometry.rs`) & COGO (`cogo.rs`)

- **Rectangle 3 points ($P_1, P_2, P_3$)** : projection orthogonale de $P_3$ sur le côté $\vec{P_1 P_2}$ pour garantir des angles droits exacts, puis calcul de $P_4 = P_1 + (P_3 - P_2')$.
- **Rectangle 2 points ($P_1, P_2$, largeur $w$)** : translation perpendiculaire de $\pm w \cdot \vec{n}$ pour obtenir $P_3, P_4$.
- **Cercle / Arc 3 points ($P_1, P_2, P_3$)** : centre circonscrit par déterminant $2 \times 2$ des médiatrices, rayon $R = \|C - P_1\|$, sens de balayage déterminé par le produit vectoriel $(P_2 - P_1) \times (P_3 - P_1)$.
- **Spline Catmull-Rom** : interpolation $C^1$ passant exactement par tous les points de contrôle.
- **COGO** :
  - *Intersection de 2 droites* : résolution paramétrique $2 \times 2$ avec moyenne des altitudes interpolées $Z_1, Z_2$.
  - *Projection orthogonale* : abscisse $s = \vec{AP} \cdot \vec{u}$ et déport signé $d = \vec{AP} \cdot \vec{n}$.
  - *Décalage parallèle (Offset)* : intersection des segments décalés (ou bissectrice normalisée $1 / \cos(\alpha/2)$) aux sommets.
  - *Implantation (`compute_stakeout`)* :
    - $\Delta Hz = \operatorname{normalize\_pi}(G_{\text{cible}} - G_{\text{visée}})$ (Gauche/Droite en degrés et grades)
    - $\Delta D_h = D_{h,\text{cible}} - D_{h,\text{mesuré}}$
    - $\Delta Z = Z_{\text{cible}} - Z_{\text{mesuré}}$
    - Tolérance validée si $\Delta XY \le \text{tol}$ et $|\Delta Z| \le \text{tol}$.


---

## 6. Calculs Smart Room, Loi Carrez & Normalisation Bulle P2P (Phase 7)

### Normalisation de la Bulle P2P (`normalize_tilt_axis_deg`)
Pour traiter uniformément les capteurs rapportant une élévation centrée sur $0^\circ$ et les angles zénithaux/nadir centrés sur $\pm 90^\circ$ :
- L'angle est d'abord ramené dans $[-180^\circ, +180^\circ]$.
- Si $45^\circ \le \alpha \le 135^\circ$ : $\alpha_{\text{norm}} = \alpha - 90^\circ$.
- Si $-135^\circ \le \alpha \le -45^\circ$ : $\alpha_{\text{norm}} = \alpha + 90^\circ$.
- Sinon : $\alpha_{\text{norm}} = \alpha$.

### Métrés Smart Room (`rust_core/src/math/smart_room.rs`)
- **Surface au sol** par formule du lacet (*Shoelace*) :
  $$A_{\text{sol}} = \frac{1}{2} \left| \sum_{i=1}^{n} (x_i y_{i+1} - x_{i+1} y_i) \right|$$
- **Surface nette des murs** :
  $$A_{\text{murs nets}} = \max\!\left(0,\; P \cdot H_{\text{plafond}} - \sum_{\text{ouvertures}} (L_{\text{ouv}} \cdot H_{\text{ouv}})\right)$$
- **Surface Loi Carrez ($H \ge 1{,}80\text{ m}$)** :
  - Pour une zone sous-pente de largeur $W$, profondeur $D$, hauteur basse $h_{\text{low}}$ et hauteur haute $h_{\text{high}}$ :
    - Si $h_{\text{high}} < 1{,}80\text{ m}$, toute la zone $W \cdot D$ est exclue.
    - Si $h_{\text{low}} < 1{,}80\text{ m} < h_{\text{high}}$, la fraction exclue vaut $\frac{1{,}80 - h_{\text{low}}}{h_{\text{high}} - h_{\text{low}}}$.
- **Mise à l'échelle Plan Simple (`rescale_sketch_wall`)** :
  - Facteur d'échelle uniforme $k = \frac{L_{\text{mesurée}}}{L_{\text{esquissée}}}$ appliqué à tous les sommets autour de l'origine de la pièce.
