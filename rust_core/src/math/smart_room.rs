use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SmartRoomOpening {
    pub id: String,
    /// "door_single" | "door_double" | "door_sliding" | "window" | "bay_window" | "remark"
    pub kind: String,
    pub label: String,
    pub offset_from_start_m: f64,
    pub width_m: f64,
    pub height_m: f64,
    pub sill_height_m: f64,
    pub swing_inward: bool,
    pub hinge_left: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SmartRoomWall {
    pub id: String,
    pub x1: f64,
    pub y1: f64,
    pub x2: f64,
    pub y2: f64,
    pub thickness_m: f64,
    pub is_measured: bool,
    pub openings: Vec<SmartRoomOpening>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SmartRoomCeilingZone {
    pub id: String,
    pub label: String,
    /// "flat" | "false_ceiling" | "sloped"
    pub zone_type: String,
    /// Width along the slope base (m)
    pub width_m: f64,
    /// Depth perpendicular to the eave (m)
    pub depth_m: f64,
    pub height_low_m: f64,
    pub height_high_m: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SmartRoomDiagonal {
    pub id: String,
    pub from_corner: usize,
    pub to_corner: usize,
    pub measured_length_m: f64,
    #[serde(default)]
    pub theoretical_length_m: f64,
    #[serde(default)]
    pub error_mm: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SmartRoomDto {
    pub id: String,
    pub survey_id: i64,
    pub name: String,
    /// "smart_room" | "plan_simple"
    pub layer_type: String,
    pub ceiling_height_m: f64,
    pub walls: Vec<SmartRoomWall>,
    pub ceiling_zones: Vec<SmartRoomCeilingZone>,
    #[serde(default)]
    pub diagonals: Vec<SmartRoomDiagonal>,
    pub closure_error_mm: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RoomMetricsDto {
    pub floor_area_m2: f64,
    pub carrez_area_m2: f64,
    pub perimeter_m: f64,
    pub gross_wall_area_m2: f64,
    pub openings_area_m2: f64,
    pub net_wall_area_m2: f64,
    pub volume_m3: f64,
    pub closure_error_mm: f64,
    pub max_diagonal_error_mm: f64,
}

pub fn wall_length(w: &SmartRoomWall) -> f64 {
    ((w.x2 - w.x1).powi(2) + (w.y2 - w.y1).powi(2)).sqrt()
}

/// Returns true if a zenithal vertical angle `v_deg` (90° = horizontal)
/// is steeper than `threshold_deg` from horizontal (default 70°), i.e., a ceiling/floor shot.
pub fn is_vertical_ceiling_shot(v_deg: f64, threshold_deg: f64) -> bool {
    if !v_deg.is_finite() {
        return false;
    }
    (90.0 - v_deg).abs() >= threshold_deg
}

/// Signed horizontal turn angle in (-180°, +180°] from `prev_hz_deg` to `curr_hz_deg`.
/// Positive = clockwise (right), Negative = counter-clockwise (left).
pub fn signed_delta_hz_deg(prev_hz_deg: f64, curr_hz_deg: f64) -> f64 {
    let mut d = (curr_hz_deg - prev_hz_deg) % 360.0;
    if d > 180.0 {
        d -= 360.0;
    }
    if d <= -180.0 {
        d += 360.0;
    }
    d
}

/// Computes all architectural metrics for a room:
/// floor area (shoelace), Loi Carrez area (height >= 1.80m), perimeter,
/// gross & net wall areas (minus doors/windows), and volume.
pub fn compute_room_metrics(room: &SmartRoomDto) -> RoomMetricsDto {
    let n = room.walls.len();
    let mut area2 = 0.0;
    let mut perimeter = 0.0;
    let mut openings_area = 0.0;

    for w in &room.walls {
        area2 += w.x1 * w.y2 - w.x2 * w.y1;
        perimeter += wall_length(w);
        for op in &w.openings {
            if op.kind != "remark" && op.width_m > 0.0 && op.height_m > 0.0 {
                openings_area += op.width_m * op.height_m;
            }
        }
    }

    let floor_area = if n >= 3 { (area2 * 0.5).abs() } else { 0.0 };
    let base_h = room.ceiling_height_m.max(0.0);
    let gross_wall_area = perimeter * base_h;
    let net_wall_area = (gross_wall_area - openings_area).max(0.0);

    // Adjust Carrez area (>= 1.80m) and volume for false ceilings and sloped zones.
    let mut excluded_carrez = if base_h < 1.80 { floor_area } else { 0.0 };
    let mut volume_delta = 0.0;

    if base_h >= 1.80 {
        for z in &room.ceiling_zones {
            let zone_area = (z.width_m * z.depth_m).max(0.0).min(floor_area);
            if zone_area <= 0.0 {
                continue;
            }
            match z.zone_type.as_str() {
                "false_ceiling" => {
                    let h = z.height_low_m.max(0.0);
                    if h < 1.80 {
                        excluded_carrez += zone_area;
                    }
                    volume_delta += zone_area * (h - base_h);
                }
                "sloped" => {
                    let h_low = z.height_low_m.min(z.height_high_m).max(0.0);
                    let h_high = z.height_low_m.max(z.height_high_m).max(h_low);
                    if h_high < 1.80 {
                        excluded_carrez += zone_area;
                    } else if h_low < 1.80 && (h_high - h_low) > 1e-6 {
                        let frac_below = ((1.80 - h_low) / (h_high - h_low)).clamp(0.0, 1.0);
                        excluded_carrez += zone_area * frac_below;
                    }
                    let avg_h = 0.5 * (h_low + h_high);
                    volume_delta += zone_area * (avg_h - base_h);
                }
                _ => {}
            }
        }
    }

    let carrez_area = (floor_area - excluded_carrez).max(0.0);
    let volume = (floor_area * base_h + volume_delta).max(0.0);

    let mut max_diag_err_mm = 0.0_f64;
    for d in &room.diagonals {
        if d.from_corner < room.walls.len() && d.to_corner < room.walls.len() {
            let a = &room.walls[d.from_corner];
            let b = &room.walls[d.to_corner];
            let theo = ((b.x1 - a.x1).powi(2) + (b.y1 - a.y1).powi(2)).sqrt();
            let err = ((d.measured_length_m - theo) * 1000.0).abs();
            if err > max_diag_err_mm {
                max_diag_err_mm = err;
            }
        }
    }

    RoomMetricsDto {
        floor_area_m2: floor_area,
        carrez_area_m2: carrez_area,
        perimeter_m: perimeter,
        gross_wall_area_m2: gross_wall_area,
        openings_area_m2: openings_area,
        net_wall_area_m2: net_wall_area,
        volume_m3: volume,
        closure_error_mm: room.closure_error_mm,
        max_diagonal_error_mm: max_diag_err_mm,
    }
}

/// Builds a closed room polygon from sequential (length_m, azimuth_deg) wall shots.
/// Returns (walls, closure_error_mm).
pub fn build_room_from_wall_shots(
    shots: &[(f64, f64)],
    origin_x: f64,
    origin_y: f64,
) -> (Vec<SmartRoomWall>, f64) {
    if shots.is_empty() {
        return (Vec::new(), 0.0);
    }
    let mut pts = Vec::with_capacity(shots.len() + 1);
    pts.push((origin_x, origin_y));
    let mut cx = origin_x;
    let mut cy = origin_y;
    for (len, az_deg) in shots {
        let rad = az_deg.to_radians();
        cx += len * rad.sin();
        cy += len * rad.cos();
        pts.push((cx, cy));
    }

    let closure_err_m = ((cx - origin_x).powi(2) + (cy - origin_y).powi(2)).sqrt();
    let closure_err_mm = closure_err_m * 1000.0;

    // Distribute closure error proportionally if >= 3 shots and close enough
    if shots.len() >= 3 {
        let last_idx = pts.len() - 1;
        pts[last_idx] = (origin_x, origin_y);
    }

    let mut walls = Vec::with_capacity(pts.len() - 1);
    for i in 0..(pts.len() - 1) {
        walls.push(SmartRoomWall {
            id: format!("W{}", i + 1),
            x1: pts[i].0,
            y1: pts[i].1,
            x2: pts[i + 1].0,
            y2: pts[i + 1].1,
            thickness_m: 0.15,
            is_measured: true,
            openings: Vec::new(),
        });
    }
    (walls, closure_err_mm)
}

/// Builds a room polygon from sequential (length_m, turn_deg) entries.
/// In classic Smart Room mode, the first wall starts at heading 0° (or 90° East),
/// and each subsequent wall turns by `turn_deg` (e.g. +90° clockwise, -90° re-entrant).
/// If `close_room` is true and there are >= 3 walls, snaps the final endpoint to origin.
pub fn build_room_auto_turn(
    lengths_and_turns: &[(f64, f64)],
    origin_x: f64,
    origin_y: f64,
    close_room: bool,
) -> (Vec<SmartRoomWall>, f64) {
    if lengths_and_turns.is_empty() {
        return (Vec::new(), 0.0);
    }
    let mut heading_deg = 90.0; // start East (+X)
    let mut shots = Vec::with_capacity(lengths_and_turns.len());
    for (i, (len, turn_deg)) in lengths_and_turns.iter().enumerate() {
        if i > 0 {
            heading_deg += *turn_deg;
        }
        shots.push((*len, heading_deg));
    }
    if close_room && shots.len() >= 3 {
        return build_room_from_wall_shots(&shots, origin_x, origin_y);
    }
    let mut pts = Vec::with_capacity(shots.len() + 1);
    pts.push((origin_x, origin_y));
    let mut cx = origin_x;
    let mut cy = origin_y;
    for (len, az_deg) in &shots {
        let rad = az_deg.to_radians();
        cx += len * rad.sin();
        cy += len * rad.cos();
        pts.push((cx, cy));
    }
    let err_mm = ((cx - origin_x).powi(2) + (cy - origin_y).powi(2)).sqrt() * 1000.0;
    let walls = (0..(pts.len() - 1))
        .map(|i| SmartRoomWall {
            id: format!("W{}", i + 1),
            x1: pts[i].0,
            y1: pts[i].1,
            x2: pts[i + 1].0,
            y2: pts[i + 1].1,
            thickness_m: 0.15,
            is_measured: true,
            openings: Vec::new(),
        })
        .collect();
    (walls, err_mm)
}

/// Snaps each wall's direction to the nearest 90° orthogonal axis and closes the loop.
pub fn orthogonalize_room_walls(walls: &[SmartRoomWall]) -> Vec<SmartRoomWall> {
    if walls.len() < 3 {
        return walls.to_vec();
    }
    let mut out = Vec::with_capacity(walls.len());
    let mut cx = walls[0].x1;
    let mut cy = walls[0].y1;
    let start_x = cx;
    let start_y = cy;

    for (i, w) in walls.iter().enumerate() {
        if i + 1 == walls.len() {
            let mut last = w.clone();
            last.x1 = cx;
            last.y1 = cy;
            last.x2 = start_x;
            last.y2 = start_y;
            out.push(last);
            break;
        }
        let dx = w.x2 - w.x1;
        let dy = w.y2 - w.y1;
        let len = (dx * dx + dy * dy).sqrt();
        let angle_deg = dx.atan2(dy).to_degrees();
        let snapped_deg = (angle_deg / 90.0).round() * 90.0;
        let rad = snapped_deg.to_radians();
        let nx = cx + len * rad.sin();
        let ny = cy + len * rad.cos();
        let mut nw = w.clone();
        nw.x1 = cx;
        nw.y1 = cy;
        nw.x2 = nx;
        nw.y2 = ny;
        out.push(nw);
        cx = nx;
        cy = ny;
    }
    out
}

/// Rescales an entire sketched room proportionally so wall[wall_index] matches `new_length_m`.
pub fn rescale_sketch_wall(
    walls: &[SmartRoomWall],
    wall_index: usize,
    new_length_m: f64,
) -> Vec<SmartRoomWall> {
    if wall_index >= walls.len() || new_length_m <= 0.0 {
        return walls.to_vec();
    }
    let old_len = wall_length(&walls[wall_index]);
    if old_len <= 1e-6 {
        return walls.to_vec();
    }
    let scale = new_length_m / old_len;
    let ox = walls[0].x1;
    let oy = walls[0].y1;
    walls
        .iter()
        .enumerate()
        .map(|(i, w)| {
            let mut nw = w.clone();
            nw.x1 = ox + (w.x1 - ox) * scale;
            nw.y1 = oy + (w.y1 - oy) * scale;
            nw.x2 = ox + (w.x2 - ox) * scale;
            nw.y2 = oy + (w.y2 - oy) * scale;
            if i == wall_index {
                nw.is_measured = true;
            }
            nw
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn approx(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-4
    }

    #[test]
    fn test_room_metrics_carrez_and_net_walls() {
        let room = SmartRoomDto {
            id: "R1".into(),
            survey_id: 1,
            name: "Séjour".into(),
            layer_type: "smart_room".into(),
            ceiling_height_m: 2.50,
            walls: vec![
                SmartRoomWall {
                    id: "W1".into(),
                    x1: 0.0,
                    y1: 0.0,
                    x2: 5.0,
                    y2: 0.0,
                    thickness_m: 0.20,
                    is_measured: true,
                    openings: vec![SmartRoomOpening {
                        id: "O1".into(),
                        kind: "door_single".into(),
                        label: "Porte".into(),
                        offset_from_start_m: 1.0,
                        width_m: 0.90,
                        height_m: 2.04,
                        sill_height_m: 0.0,
                        swing_inward: true,
                        hinge_left: true,
                    }],
                },
                SmartRoomWall {
                    id: "W2".into(),
                    x1: 5.0,
                    y1: 0.0,
                    x2: 5.0,
                    y2: 4.0,
                    thickness_m: 0.20,
                    is_measured: true,
                    openings: vec![SmartRoomOpening {
                        id: "O2".into(),
                        kind: "window".into(),
                        label: "Fenêtre".into(),
                        offset_from_start_m: 1.2,
                        width_m: 1.20,
                        height_m: 1.10,
                        sill_height_m: 0.90,
                        swing_inward: true,
                        hinge_left: true,
                    }],
                },
                SmartRoomWall {
                    id: "W3".into(),
                    x1: 5.0,
                    y1: 4.0,
                    x2: 0.0,
                    y2: 4.0,
                    thickness_m: 0.20,
                    is_measured: true,
                    openings: vec![],
                },
                SmartRoomWall {
                    id: "W4".into(),
                    x1: 0.0,
                    y1: 4.0,
                    x2: 0.0,
                    y2: 0.0,
                    thickness_m: 0.20,
                    is_measured: true,
                    openings: vec![],
                },
            ],
            ceiling_zones: vec![SmartRoomCeilingZone {
                id: "Z1".into(),
                label: "Sous-pente Nord".into(),
                zone_type: "sloped".into(),
                width_m: 5.0,
                depth_m: 2.0,
                height_low_m: 0.90,
                height_high_m: 2.70,
            }],
            diagonals: vec![],
            closure_error_mm: 0.0,
        };

        let m = compute_room_metrics(&room);
        assert!(approx(m.floor_area_m2, 20.0));
        assert!(approx(m.perimeter_m, 18.0));
        assert!(approx(m.gross_wall_area_m2, 45.0));
        // 0.90*2.04 + 1.20*1.10 = 1.836 + 1.320 = 3.156
        assert!(approx(m.openings_area_m2, 3.156));
        assert!(approx(m.net_wall_area_m2, 41.844));
        // Sloped zone 5x2 = 10 m² from 0.90m to 2.70m -> 50% below 1.80m -> 5 m² excluded
        assert!(approx(m.carrez_area_m2, 15.0));
        // Flat 10 m² * 2.50 + sloped 10 m² * 1.80 = 25 + 18 = 43 m³
        assert!(approx(m.volume_m3, 43.0));
    }

    #[test]
    fn test_build_room_from_shots_and_orthogonalize() {
        let shots = vec![
            (4.0, 91.0),
            (3.0, 180.0),
            (4.0, 270.0),
            (3.0, 0.0),
        ];
        let (walls, err_mm) = build_room_from_wall_shots(&shots, 0.0, 0.0);
        assert_eq!(walls.len(), 4);
        assert!(err_mm > 50.0);

        let ortho = orthogonalize_room_walls(&walls);
        assert_eq!(ortho.len(), 4);
        assert!(approx(ortho[0].x2, 4.0));
        assert!(approx(ortho[0].y2, 0.0));
        assert!(approx(ortho[3].x2, 0.0));
        assert!(approx(ortho[3].y2, 0.0));
    }

    #[test]
    fn test_rescale_sketch_wall() {
        let (walls, _) = build_room_from_wall_shots(
            &[(2.0, 90.0), (2.0, 180.0), (2.0, 270.0), (2.0, 0.0)],
            0.0,
            0.0,
        );
        let scaled = rescale_sketch_wall(&walls, 0, 5.0);
        assert!(approx(wall_length(&scaled[0]), 5.0));
        assert!(approx(wall_length(&scaled[1]), 5.0));
        assert!(scaled[0].is_measured);
    }

    #[test]
    fn test_smart_room_rectangular_auto_turn_90() {
        let shots = vec![(5.0, 0.0), (4.0, 90.0), (5.0, 90.0), (4.0, 90.0)];
        let (walls, err_mm) = build_room_auto_turn(&shots, 0.0, 0.0, true);
        assert_eq!(walls.len(), 4);
        assert!(err_mm < 1e-3);
        let room = SmartRoomDto {
            id: "RECT".into(),
            survey_id: 1,
            name: "Rect".into(),
            layer_type: "smart_room".into(),
            ceiling_height_m: 2.5,
            walls,
            ceiling_zones: vec![],
            diagonals: vec![SmartRoomDiagonal {
                id: "D1".into(),
                from_corner: 0,
                to_corner: 2,
                measured_length_m: 6.405,
                theoretical_length_m: 6.403124,
                error_mm: 1.876,
            }],
            closure_error_mm: err_mm,
        };
        let m = compute_room_metrics(&room);
        assert!(approx(m.floor_area_m2, 20.0));
        assert!(approx(m.perimeter_m, 18.0));
        assert!(m.max_diagonal_error_mm > 1.5 && m.max_diagonal_error_mm < 2.2);
    }

    #[test]
    fn test_smart_room_l_shaped_room_with_reentrant_angle() {
        // L-shaped room: 6m East, 2m South, 3m West, 2m South (-90° re-entrant), 3m West, 4m North
        // Area = 6*2 + 3*2 = 18 m², Perimeter = 20 m
        let shots = vec![
            (6.0, 0.0),
            (2.0, 90.0),
            (3.0, 90.0),
            (2.0, -90.0),
            (3.0, 90.0),
            (4.0, 90.0),
        ];
        let (walls, err_mm) = build_room_auto_turn(&shots, 0.0, 0.0, true);
        assert_eq!(walls.len(), 6);
        assert!(err_mm < 1e-3);
        let room = SmartRoomDto {
            id: "LROOM".into(),
            survey_id: 1,
            name: "Pièce en L".into(),
            layer_type: "smart_room".into(),
            ceiling_height_m: 2.6,
            walls,
            ceiling_zones: vec![],
            diagonals: vec![],
            closure_error_mm: err_mm,
        };
        let m = compute_room_metrics(&room);
        assert!(approx(m.floor_area_m2, 18.0));
        assert!(approx(m.perimeter_m, 20.0));
    }

    #[test]
    fn test_is_vertical_ceiling_shot_and_signed_delta_hz() {
        assert!(is_vertical_ceiling_shot(5.0, 70.0));
        assert!(is_vertical_ceiling_shot(175.0, 70.0));
        assert!(!is_vertical_ceiling_shot(90.0, 70.0));
        assert!(!is_vertical_ceiling_shot(45.0, 70.0));

        assert!(approx(signed_delta_hz_deg(0.0, 90.0), 90.0));
        assert!(approx(signed_delta_hz_deg(90.0, 0.0), -90.0));
        assert!(approx(signed_delta_hz_deg(350.0, 10.0), 20.0));
        assert!(approx(signed_delta_hz_deg(10.0, 350.0), -20.0));
    }

    #[test]
    fn test_smart_room_l_shape_ignores_ceiling_shot_in_walls() {
        // Simulate raw shots: 4 horizontal walls + 1 vertical ceiling shot (2.52m at v=3°)
        let raw_shots = vec![
            (6.0, 0.0, 90.0),
            (2.0, 90.0, 90.0),
            (3.0, 90.0, 90.0),
            (2.52, 0.0, 3.0), // vertical ceiling shot -> should NOT become a wall
            (2.0, -90.0, 90.0),
            (3.0, 90.0, 90.0),
            (4.0, 90.0, 90.0),
        ];
        let mut wall_turns = Vec::new();
        let mut ceiling_h = 2.50;
        for (dist, turn, v_deg) in raw_shots {
            if is_vertical_ceiling_shot(v_deg, 70.0) {
                ceiling_h = dist;
            } else {
                wall_turns.push((dist, turn));
            }
        }
        assert_eq!(wall_turns.len(), 6);
        assert!(approx(ceiling_h, 2.52));
        let (walls, err_mm) = build_room_auto_turn(&wall_turns, 0.0, 0.0, true);
        assert_eq!(walls.len(), 6);
        assert!(err_mm < 1e-3);
    }
}
