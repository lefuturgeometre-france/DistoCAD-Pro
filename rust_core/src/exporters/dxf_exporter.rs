use std::collections::HashSet;
use std::io::Cursor;

use dxf::entities::{Arc, Circle, Entity, EntityType, Insert, ModelPoint, Polyline, Text, Vertex};
use dxf::enums::AcadVersion;
use dxf::tables::Layer;
use dxf::{Block, Color, Drawing, Point, Vector};

use crate::coding::CadSceneDto;
use crate::db::models::{ManualEntityDto, MeasuredPointDto, StationDto};
use crate::math::{project_point_to_facade, FacadePlaneDto};

fn hex_to_aci(hex: &str) -> i16 {
    let clean = hex.trim_start_matches('#').to_uppercase();
    match clean.as_str() {
        "EF5350" | "E53935" => 1, // Red
        "FFEE58" | "FFB300" => 2, // Yellow
        "4CAF50" | "66BB6A" | "8BC34A" | "558B2F" | "AED581" => 3, // Green
        "26C6DA" | "29B6F6" | "26A69A" => 4, // Cyan
        "42A5F5" | "1E88E5" | "5C6BC0" => 5, // Blue
        "AB47BC" => 6,            // Magenta
        "FFA726" | "FF7043" => 30, // Orange
        "9E9E9E" | "BDBDBD" | "78909C" | "546E7A" | "B0BEC5" => 8, // Grey
        "8D6E63" | "A1887F" => 34, // Brown
        _ => 7,                   // White/Black
    }
}

pub fn sanitize_layer_name(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    for ch in raw.trim().chars() {
        let mapped = match ch {
            'À' | 'Á' | 'Â' | 'Ã' | 'Ä' | 'à' | 'á' | 'â' | 'ã' | 'ä' => 'A',
            'È' | 'É' | 'Ê' | 'Ë' | 'è' | 'é' | 'ê' | 'ë' => 'E',
            'Ì' | 'Í' | 'Î' | 'Ï' | 'ì' | 'í' | 'î' | 'ï' => 'I',
            'Ò' | 'Ó' | 'Ô' | 'Õ' | 'Ö' | 'ò' | 'ó' | 'ô' | 'õ' | 'ö' => 'O',
            'Ù' | 'Ú' | 'Û' | 'Ü' | 'ù' | 'ú' | 'û' | 'ü' => 'U',
            'Ç' | 'ç' => 'C',
            ' ' | '/' | '\\' | ':' | ';' | '*' | '?' | '"' | '<' | '>' | '|' => '_',
            c if c.is_ascii_alphanumeric() || c == '_' || c == '-' => c.to_ascii_uppercase(),
            _ => '_',
        };
        out.push(mapped);
    }
    if out.is_empty() {
        "0".to_string()
    } else {
        out
    }
}

fn is_valid_coord(x: f64, y: f64, z: f64) -> bool {
    x.is_finite() && y.is_finite() && z.is_finite()
}

fn map_coords(
    x: f64,
    y: f64,
    z: f64,
    mode: &str,
    facade: Option<&FacadePlaneDto>,
) -> Option<(f64, f64, f64)> {
    if !is_valid_coord(x, y, z) {
        return None;
    }
    let out = if mode.eq_ignore_ascii_case("FACADE") {
        if let Some(fp) = facade {
            let (u, v, _) = project_point_to_facade(fp, x, y, z);
            (u, v, 0.0)
        } else {
            (x, z, 0.0)
        }
    } else if mode.eq_ignore_ascii_case("3D") {
        (x, y, z)
    } else {
        (x, y, 0.0)
    };
    if is_valid_coord(out.0, out.1, out.2) {
        Some(out)
    } else {
        None
    }
}

fn ensure_layer(drawing: &mut Drawing, declared: &mut HashSet<String>, name: &str, aci: i16) -> String {
    let clean = sanitize_layer_name(name);
    if !declared.contains(&clean) {
        declared.insert(clean.clone());
        let mut layer = Layer::default();
        layer.name = clean.clone();
        layer.color = Color::from_index(aci as u8);
        drawing.add_layer(layer);
    }
    clean
}

fn add_block_def(drawing: &mut Drawing, name: &str, radius: f64, is_square: bool) {
    let mut blk = Block::default();
    blk.name = name.to_string();
    if is_square {
        let mut poly = Polyline::default();
        poly.set_is_closed(true);
        let pts = [
            (-radius, -radius),
            (radius, -radius),
            (radius, radius),
            (-radius, radius),
        ];
        for (px, py) in pts {
            poly.add_vertex(&mut *drawing, Vertex::new(Point::new(px, py, 0.0)));
        }
        blk.entities.push(Entity::new(EntityType::Polyline(poly)));
    } else {
        let c = Circle::new(Point::new(0.0, 0.0, 0.0), radius);
        blk.entities.push(Entity::new(EntityType::Circle(c)));
    }
    drawing.add_block(blk);
}

fn add_text_entity(drawing: &mut Drawing, layer: &str, x: f64, y: f64, z: f64, height: f64, val: &str, rot_deg: f64) {
    let clean_val = val.replace(['\r', '\n'], " ").trim().to_string();
    if clean_val.is_empty() || !is_valid_coord(x, y, z) {
        return;
    }
    let mut t = Text::default();
    t.location = Point::new(x, y, z);
    t.text_height = if height.is_finite() && height > 0.01 { height } else { 0.15 };
    t.value = clean_val;
    t.rotation = if rot_deg.is_finite() { rot_deg } else { 0.0 };
    let mut ent = Entity::new(EntityType::Text(t));
    ent.common.layer = layer.to_string();
    drawing.add_entity(ent);
}

pub fn generate_dxf_string(
    stations: &[StationDto],
    points: &[MeasuredPointDto],
    manual_entities: &[ManualEntityDto],
    scene: &CadSceneDto,
    mode: &str,
    decimals: usize,
    facade: Option<&FacadePlaneDto>,
) -> String {
    let mut drawing = Drawing::new();
    // AC1009 (R12) guarantees universal zero-error import in AutoCAD, Covadis, Mensura, QCAD, ZWCAD
    drawing.header.version = AcadVersion::R12;
    drawing.header.default_text_height = 0.15;

    let mut declared_layers = HashSet::new();
    declared_layers.insert("0".to_string());

    // System layers
    let l_points = ensure_layer(&mut drawing, &mut declared_layers, "TOPO_POINTS", 4);
    let l_matricules = ensure_layer(&mut drawing, &mut declared_layers, "TOPO_MATRICULES", 7);
    let l_altitudes = ensure_layer(&mut drawing, &mut declared_layers, "TOPO_ALTITUDES", 2);
    let l_stations = ensure_layer(&mut drawing, &mut declared_layers, "TOPO_STATIONS", 1);
    let l_manual_txt = ensure_layer(&mut drawing, &mut declared_layers, "TOPO_TEXTES_MANUELS", 30);
    let _l_manual = ensure_layer(&mut drawing, &mut declared_layers, "MANUEL", 30);

    // Register coding layers
    for layer in &scene.layers {
        ensure_layer(&mut drawing, &mut declared_layers, &layer.name, hex_to_aci(&layer.color_hex));
    }

    // Block definitions
    add_block_def(&mut drawing, "STATION_MARK", 0.25, false);
    add_block_def(&mut drawing, "SYM_CIRCLE", 0.50, false);
    add_block_def(&mut drawing, "SYM_SQUARE", 0.50, true);

    let is_3d = mode.eq_ignore_ascii_case("3D");

    // 1. Stations
    for s in stations {
        if let Some((sx, sy, sz)) = map_coords(s.x, s.y, s.z, mode, facade) {
            let mut ins = Insert::default();
            ins.name = "STATION_MARK".to_string();
            ins.location = Point::new(sx, sy, sz);
            let mut ent = Entity::new(EntityType::Insert(ins));
            ent.common.layer = l_stations.clone();
            drawing.add_entity(ent);

            add_text_entity(&mut drawing, &l_stations, sx + 0.25, sy + 0.15, sz, 0.22, &s.name, 0.0);
        }
    }

    // 2. Measured points (POINT + matricule TEXT + altitude TEXT)
    for pt in points {
        if let Some((px, py, pz)) = map_coords(pt.x, pt.y, pt.z, mode, facade) {
            let mp = ModelPoint::new(Point::new(px, py, pz));
            let mut ent = Entity::new(EntityType::ModelPoint(mp));
            ent.common.layer = l_points.clone();
            drawing.add_entity(ent);

            add_text_entity(&mut drawing, &l_matricules, px + 0.10, py + 0.10, pz, 0.14, &pt.point_number, 0.0);
            if pt.z.is_finite() {
                let z_txt = format!("{:.*}", decimals, pt.z);
                add_text_entity(&mut drawing, &l_altitudes, px + 0.10, py - 0.16, pz, 0.12, &z_txt, 0.0);
            }
        }
    }

    // 3. Polylines (deduplicated consecutive vertices, >= 2 distinct points)
    for poly_dto in &scene.polylines {
        let mut verts: Vec<(f64, f64, f64)> = Vec::new();
        for p in &poly_dto.points {
            if let Some(c) = map_coords(p.x, p.y, p.z, mode, facade) {
                if let Some(last) = verts.last() {
                    let dx = c.0 - last.0;
                    let dy = c.1 - last.1;
                    let dz = c.2 - last.2;
                    if dx * dx + dy * dy + dz * dz < 1e-10 {
                        continue;
                    }
                }
                verts.push(c);
            }
        }
        if verts.len() < 2 {
            continue;
        }
        let layer = ensure_layer(&mut drawing, &mut declared_layers, &poly_dto.layer_name, hex_to_aci(&poly_dto.color_hex));
        let mut poly = Polyline::default();
        poly.set_is_closed(poly_dto.closed);
        poly.set_is_3d_polyline(is_3d);
        for (vx, vy, vz) in verts {
            poly.add_vertex(&mut drawing, Vertex::new(Point::new(vx, vy, vz)));
        }
        let mut ent = Entity::new(EntityType::Polyline(poly));
        ent.common.layer = layer;
        drawing.add_entity(ent);
    }

    // 4. Arcs & Circles
    for arc_dto in &scene.arcs {
        if !arc_dto.radius.is_finite() || arc_dto.radius <= 1e-6 {
            continue;
        }
        if let Some((cx, cy, cz)) = map_coords(arc_dto.center_x, arc_dto.center_y, 0.0, mode, facade) {
            let layer = ensure_layer(&mut drawing, &mut declared_layers, &arc_dto.layer_name, hex_to_aci(&arc_dto.color_hex));
            if (arc_dto.sweep_angle.abs() - 360.0).abs() < 1e-3 {
                let c = Circle::new(Point::new(cx, cy, cz), arc_dto.radius);
                let mut ent = Entity::new(EntityType::Circle(c));
                ent.common.layer = layer;
                drawing.add_entity(ent);
            } else {
                let (s_deg, e_deg) = if arc_dto.sweep_angle >= 0.0 {
                    (arc_dto.start_angle, arc_dto.start_angle + arc_dto.sweep_angle)
                } else {
                    (arc_dto.start_angle + arc_dto.sweep_angle, arc_dto.start_angle)
                };
                let mut arc = Arc::new(Point::new(cx, cy, cz), arc_dto.radius, s_deg, e_deg);
                arc.normal = Vector::z_axis();
                let mut ent = Entity::new(EntityType::Arc(arc));
                ent.common.layer = layer;
                drawing.add_entity(ent);
            }
        }
    }

    // 5. Symbols
    for sym in &scene.symbols {
        if let Some((sx, sy, sz)) = map_coords(sym.x, sym.y, 0.0, mode, facade) {
            let layer = ensure_layer(&mut drawing, &mut declared_layers, &sym.layer_name, hex_to_aci(&sym.color_hex));
            let blk_name = if sym.symbol_type.eq_ignore_ascii_case("square") {
                "SYM_SQUARE"
            } else {
                "SYM_CIRCLE"
            };
            let sc = if sym.size.is_finite() && sym.size > 0.01 { sym.size } else { 0.5 };
            let mut ins = Insert::default();
            ins.name = blk_name.to_string();
            ins.location = Point::new(sx, sy, sz);
            ins.x_scale_factor = sc;
            ins.y_scale_factor = sc;
            ins.z_scale_factor = sc;
            let mut ent = Entity::new(EntityType::Insert(ins));
            ent.common.layer = layer;
            drawing.add_entity(ent);
        }
    }

    // 6. Manual entities
    let pt_map: std::collections::HashMap<i64, &MeasuredPointDto> =
        points.iter().map(|p| (p.observation_id, p)).collect();
    for m in manual_entities {
        if m.entity_type == "TEXT_FREE" || m.entity_type == "TEXT_NOTE" {
            if let Some((tx, ty, tz)) = map_coords(m.x, m.y, m.z, mode, facade) {
                let h = (m.font_size * 0.015).max(0.12);
                add_text_entity(&mut drawing, &l_manual_txt, tx, ty, tz, h, &m.text_content, m.angle_deg);
            }
        } else if m.entity_type == "POLYLINE" || m.entity_type == "LINE" {
            if let Ok(ids) = serde_json::from_str::<Vec<i64>>(&m.point_ids_json) {
                let mut verts = Vec::new();
                for id in ids {
                    if let Some(p) = pt_map.get(&id) {
                        if let Some(c) = map_coords(p.x, p.y, p.z, mode, facade) {
                            verts.push(c);
                        }
                    }
                }
                if verts.len() >= 2 {
                    let layer = ensure_layer(&mut drawing, &mut declared_layers, &m.layer_name, hex_to_aci(&m.color));
                    let mut poly = Polyline::default();
                    poly.set_is_3d_polyline(is_3d);
                    for (vx, vy, vz) in verts {
                        poly.add_vertex(&mut drawing, Vertex::new(Point::new(vx, vy, vz)));
                    }
                    let mut ent = Entity::new(EntityType::Polyline(poly));
                    ent.common.layer = layer;
                    drawing.add_entity(ent);
                }
            }
        }
    }

    let mut out_buf: Vec<u8> = Vec::new();
    let _ = drawing.save(&mut out_buf);
    let raw = String::from_utf8_lossy(&out_buf).to_string();
    // Enforce strict CRLF line endings for AutoCAD compatibility
    if raw.contains("\r\n") {
        raw
    } else {
        raw.replace('\n', "\r\n")
    }
}

pub fn validate_dxf_string(content: &str) -> Result<usize, String> {
    if content.trim().is_empty() {
        return Err("Le fichier DXF généré est vide.".to_string());
    }
    if !content.contains("EOF") {
        return Err("Marqueur EOF manquant dans le fichier DXF.".to_string());
    }
    let mut cursor = Cursor::new(content.as_bytes());
    let parsed = Drawing::load(&mut cursor)
        .map_err(|e| format!("Validation DXF échouée : {e}"))?;
    Ok(parsed.entities().count())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::coding::parse_survey_coding;
    use crate::coding::parser::default_coding_rules;

    #[test]
    fn test_dxf_export_contains_layers_blocks_and_entities() {
        let station = StationDto {
            id: 1,
            project_id: 1,
            survey_id: 1,
            name: "ST1".to_string(),
            x: 1000.0,
            y: 1000.0,
            z: 100.0,
            g0_orientation: 0.0,
            instrument_height: 1.5,
            is_active: true,
            calc_x: 1000.0,
            calc_y: 1000.0,
            calc_z: 100.0,
            calc_g0_orientation: 0.0,
            is_locked: false,
        };
        let pts = vec![
            MeasuredPointDto {
                observation_id: 1,
                project_id: 1,
                survey_id: 1,
                station_id: 1,
                point_number: "P1".to_string(),
                hz_rad: 0.0,
                v_rad: 1.57,
                slope_dist: 5.0,
                target_height: 1.5,
                code: "2102".to_string(),
                label: "".to_string(),
                mode: "plan".to_string(),
                timestamp: "2026-01-01".to_string(),
                x: 1000.0,
                y: 1005.0,
                z: 100.0,
                is_reference_point: false,
            },
            MeasuredPointDto {
                observation_id: 2,
                project_id: 1,
                survey_id: 1,
                station_id: 1,
                point_number: "P2".to_string(),
                hz_rad: 1.57,
                v_rad: 1.57,
                slope_dist: 5.0,
                target_height: 1.5,
                code: "2122".to_string(),
                label: "".to_string(),
                mode: "plan".to_string(),
                timestamp: "2026-01-01".to_string(),
                x: 1005.0,
                y: 1005.0,
                z: 100.0,
                is_reference_point: false,
            },
            MeasuredPointDto {
                observation_id: 3,
                project_id: 1,
                survey_id: 1,
                station_id: 1,
                point_number: "P3".to_string(),
                hz_rad: 0.5,
                v_rad: 1.57,
                slope_dist: 4.0,
                target_height: 1.5,
                code: "3444 0.8".to_string(),
                label: "".to_string(),
                mode: "plan".to_string(),
                timestamp: "2026-01-01".to_string(),
                x: 1002.0,
                y: 1003.0,
                z: 100.2,
                is_reference_point: false,
            },
        ];
        let rules = default_coding_rules();
        let scene = parse_survey_coding(&pts, &rules);
        let dxf = generate_dxf_string(&[station], &pts, &[], &scene, "PLAN", 3, None);

        assert!(dxf.contains("BATI_MUR"));
        assert!(dxf.contains("TOPO_POINTS"));
        assert!(dxf.contains("STATION_MARK"));
        assert!(dxf.contains("\r\n"));

        // Strict round-trip re-parse with dxf crate
        let ent_count = validate_dxf_string(&dxf).expect("DXF must re-parse with 0 errors");
        assert!(ent_count >= 10);
    }

    #[test]
    fn test_dxf_export_strict_reparse_roundtrip_all_entities() {
        let station = StationDto {
            id: 1,
            project_id: 1,
            survey_id: 1,
            name: "ST_TEST".to_string(),
            x: 1000.0,
            y: 1000.0,
            z: 100.0,
            g0_orientation: 0.0,
            instrument_height: 1.5,
            is_active: true,
            calc_x: 1000.0,
            calc_y: 1000.0,
            calc_z: 100.0,
            calc_g0_orientation: 0.0,
            is_locked: false,
        };
        let pts = vec![
            MeasuredPointDto {
                observation_id: 1,
                project_id: 1,
                survey_id: 1,
                station_id: 1,
                point_number: "A1".to_string(),
                hz_rad: 0.0,
                v_rad: 1.57,
                slope_dist: 5.0,
                target_height: 1.5,
                code: "0201".to_string(),
                label: "".to_string(),
                mode: "plan".to_string(),
                timestamp: "".to_string(),
                x: 1000.0,
                y: 1000.0,
                z: 100.0,
                is_reference_point: false,
            },
            MeasuredPointDto {
                observation_id: 2,
                project_id: 1,
                survey_id: 1,
                station_id: 1,
                point_number: "A2".to_string(),
                hz_rad: 0.5,
                v_rad: 1.57,
                slope_dist: 5.0,
                target_height: 1.5,
                code: "0211".to_string(),
                label: "".to_string(),
                mode: "plan".to_string(),
                timestamp: "".to_string(),
                x: 1002.0,
                y: 1002.0,
                z: 100.5,
                is_reference_point: false,
            },
            MeasuredPointDto {
                observation_id: 3,
                project_id: 1,
                survey_id: 1,
                station_id: 1,
                point_number: "A3".to_string(),
                hz_rad: 1.0,
                v_rad: 1.57,
                slope_dist: 5.0,
                target_height: 1.5,
                code: "0221".to_string(),
                label: "".to_string(),
                mode: "plan".to_string(),
                timestamp: "".to_string(),
                x: 1004.0,
                y: 1000.0,
                z: 101.0,
                is_reference_point: false,
            },
        ];
        let rules = default_coding_rules();
        let scene = parse_survey_coding(&pts, &rules);
        let manual = vec![ManualEntityDto {
            id: 1,
            survey_id: 1,
            entity_type: "TEXT_FREE".to_string(),
            point_ids_json: "[]".to_string(),
            layer_name: "MANUEL".to_string(),
            text_content: "Hauteur 2.50m".to_string(),
            color: "#FFB300".to_string(),
            x: 1002.0,
            y: 1001.0,
            z: 100.0,
            angle_deg: 15.0,
            font_size: 12.0,
        }];

        for mode in ["PLAN", "3D", "FACADE"] {
            let dxf = generate_dxf_string(&[station.clone()], &pts, &manual, &scene, mode, 3, None);
            let count = validate_dxf_string(&dxf).expect("DXF strict reparse failed");
            assert!(count > 0, "Expected entities in mode {mode}");
        }
    }
}
