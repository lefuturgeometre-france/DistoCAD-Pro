use std::collections::HashMap;
use std::f64::consts::TAU;

use serde::{Deserialize, Serialize};

use crate::coding::geometry::{
    arc_from_3_points, catmull_rom_spline, circle_from_2_points, rectangle_from_2_points,
    rectangle_from_3_points, CadPoint3D,
};
use crate::db::models::MeasuredPointDto;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CodingRuleDto {
    pub code: String,
    pub numeric_code: String,
    pub layer_name: String,
    pub color_hex: String,
    pub symbol_type: String,
    pub default_size: f64,
    pub description: String,
    pub line_type: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CadPoint2D {
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CadPolylineDto {
    pub layer_name: String,
    pub color_hex: String,
    pub closed: bool,
    pub points: Vec<CadPoint2D>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CadArcDto {
    pub layer_name: String,
    pub color_hex: String,
    pub center_x: f64,
    pub center_y: f64,
    pub radius: f64,
    pub start_angle: f64,
    pub sweep_angle: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CadSymbolDto {
    pub layer_name: String,
    pub color_hex: String,
    pub symbol_type: String,
    pub x: f64,
    pub y: f64,
    pub size: f64,
    pub label: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CadLayerDto {
    pub name: String,
    pub color_hex: String,
    pub entity_count: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CadSceneDto {
    pub polylines: Vec<CadPolylineDto>,
    pub arcs: Vec<CadArcDto>,
    pub symbols: Vec<CadSymbolDto>,
    pub layers: Vec<CadLayerDto>,
}

pub fn default_coding_rules() -> Vec<CodingRuleDto> {
    let entries: &[(&str, &str, &str, &str, &str, f64, &str)] = &[
        // 0 - Dessin libre rapide
        ("LIBRE_LIGNE", "01", "DESSIN_LIBRE", "#FFA726", "none", 0.4, "Ligne libre"),
        ("LIBRE_ARC", "02", "DESSIN_LIBRE", "#29B6F6", "none", 0.4, "Arc libre"),
        ("REF", "53", "TOPO_REFERENCES", "#FFCA28", "target", 0.4, "Référence / Cible"),
        // 1 - Voirie & Sols
        ("BORD_G", "11", "VOIRIE_BORDURE_G", "#9E9E9E", "none", 0.4, "Bordure Gauche"),
        ("BORD_D", "12", "VOIRIE_BORDURE_D", "#BDBDBD", "none", 0.4, "Bordure Droite"),
        ("CANIV", "13", "VOIRIE_CANIVEAU", "#78909C", "none", 0.4, "Caniveau"),
        ("FE", "14", "VOIRIE_FIL_EAU", "#29B6F6", "none", 0.4, "Fil d'eau"),
        ("BITUME", "15", "VOIRIE_ENROBE", "#546E7A", "none", 0.4, "Bitume / Enrobé"),
        ("TROT", "16", "VOIRIE_TROTTOIR", "#B0BEC5", "none", 0.4, "Trottoir"),
        ("AXE", "17", "VOIRIE_AXE", "#FFA726", "none", 0.4, "Axe chaussée"),
        // 2 - Bâti & Clôtures
        ("MUR", "21", "BATI_MUR", "#EF5350", "none", 0.4, "Mur / Bâti"),
        ("FAC", "22", "BATI_FACADE", "#E53935", "none", 0.4, "Façade"),
        ("OUV", "23", "OUVERTURES", "#26C6DA", "none", 0.4, "Ouverture / Porte / Fenêtre"),
        ("CLOT", "24", "CLOTURE", "#66BB6A", "none", 0.4, "Clôture"),
        ("POT", "25", "BATI_PILIER", "#FF7043", "square", 0.4, "Pilier / Poteau"),
        ("ESC", "26", "BATI_ESCALIER", "#AB47BC", "none", 0.4, "Escalier"),
        // 3 - Végétation & Espaces Verts
        ("HERBE", "31", "VEGETATION_SOL", "#8BC34A", "none", 0.4, "Herbe / Pelouse"),
        ("JARD", "32", "VEGETATION_MASSIF", "#AED581", "none", 0.4, "Jardin / Massif"),
        ("HAIE", "33", "VEGETATION_HAIE", "#558B2F", "none", 0.4, "Haie"),
        ("ARBRE", "34", "VEGETATION", "#4CAF50", "circle", 0.8, "Arbre"),
        ("TAL_H", "35", "TOPO_TALUS_HAUT", "#8D6E63", "none", 0.4, "Talus haut"),
        ("TAL_B", "36", "TOPO_TALUS_BAS", "#A1887F", "none", 0.4, "Talus bas"),
        // 4 - Réseaux & Mobilier
        ("PLAQ2", "41", "RESEAUX_PLAQUES", "#42A5F5", "none", 0.6, "Plaque rect. 2 pts"),
        ("PLAQ3", "42", "RESEAUX_PLAQUES", "#42A5F5", "none", 0.6, "Plaque rect. 3 pts"),
        ("REG2", "43", "RESEAUX_REGARDS", "#1E88E5", "circle", 0.6, "Regard / Plaque circ."),
        ("COFF", "44", "RESEAUX_COFFRETS", "#5C6BC0", "none", 0.5, "Coffret technique"),
        ("CAND", "45", "MOBILIER_CANDELABRE", "#FFEE58", "circle", 0.4, "Candélabre / Poteau"),
        ("BAC", "46", "RESEAUX_BAC", "#26A69A", "circle", 0.3, "Bouche à clé"),
    ];

    entries
        .iter()
        .map(
            |(code, num, layer, color, sym, size, desc)| CodingRuleDto {
                code: (*code).to_string(),
                numeric_code: (*num).to_string(),
                layer_name: (*layer).to_string(),
                color_hex: (*color).to_string(),
                symbol_type: (*sym).to_string(),
                default_size: *size,
                description: (*desc).to_string(),
                line_type: if layer.contains("AXE") || layer.contains("TALUS") {
                    "DASHED".to_string()
                } else {
                    "CONTINUOUS".to_string()
                },
            },
        )
        .collect()
}

#[derive(Debug, Clone)]
struct ParsedCode {
    object_key: String,
    line_num: String,
    action: Option<char>,   // '0'=Start, '1'=Inter, '2'=End, '3'=Close, '4'=Symbol
    geometry: Option<char>, // '1'=Arc/Curve, '2'=Line, '3'=Obj2pts, '4'=Obj3pts
    param: Option<f64>,
}

fn parse_code_token(raw: &str) -> Option<ParsedCode> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let parts: Vec<&str> = trimmed.split_whitespace().collect();
    let head = parts[0].to_uppercase();
    let param = parts.get(1).and_then(|s| s.replace(',', ".").parse::<f64>().ok())
        .or_else(|| parts.get(2).and_then(|s| s.replace(',', ".").parse::<f64>().ok()));

    // 100% Numeric 4-digit syntax: [OBJET(2)][ACTION(1)][GEOM(1)]
    if head.len() == 4 && head.chars().all(|c| c.is_ascii_digit()) {
        let obj = head[0..2].to_string();
        let action = head.chars().nth(2);
        let geom = head.chars().nth(3);
        return Some(ParsedCode {
            object_key: obj,
            line_num: String::new(),
            action,
            geometry: geom,
            param,
        });
    }

    // Also support 2-digit numeric prefix alone (e.g. "21")
    if head.len() == 2 && head.chars().all(|c| c.is_ascii_digit()) {
        return Some(ParsedCode {
            object_key: head,
            line_num: String::new(),
            action: None,
            geometry: Some('2'),
            param,
        });
    }

    // Legacy fallback for text codes
    let split_idx = head
        .char_indices()
        .rev()
        .take_while(|(_, c)| c.is_ascii_digit())
        .last()
        .map(|(idx, _)| idx)
        .unwrap_or(head.len());

    let base_code = head[..split_idx].to_string();
    let line_num = head[split_idx..].to_string();
    if base_code.is_empty() {
        return None;
    }

    let mod_str = parts.get(1).map(|s| s.to_uppercase());
    let (action, geometry) = match mod_str.as_deref() {
        Some("D") => (Some('0'), Some('2')),
        Some("I") => (Some('1'), Some('2')),
        Some("F") => (Some('2'), Some('2')),
        Some("C") => (Some('3'), Some('2')),
        Some("S") => (Some('4'), Some('2')),
        Some("A") | Some("ARC3") => (Some('1'), Some('1')),
        Some("CRB") => (Some('1'), Some('1')),
        _ => (None, Some('2')),
    };

    Some(ParsedCode {
        object_key: base_code,
        line_num,
        action,
        geometry,
        param,
    })
}

#[derive(Debug, Clone)]
struct OpenLine {
    layer_name: String,
    color_hex: String,
    points: Vec<CadPoint2D>,
    pending_arc_mid: Option<CadPoint2D>,
    is_curve: bool,
}

fn to_p3(p: &CadPoint2D) -> CadPoint3D {
    CadPoint3D {
        x: p.x,
        y: p.y,
        z: p.z,
    }
}

fn to_p2(p: &CadPoint3D) -> CadPoint2D {
    CadPoint2D {
        x: p.x,
        y: p.y,
        z: p.z,
    }
}

/// Parses sequential 4-digit numeric codes `[OBJET(2)][ACTION(1)][GEOM(1)]` (and legacy codes)
/// into drawable CAD entities.
pub fn parse_survey_coding(points: &[MeasuredPointDto], rules: &[CodingRuleDto]) -> CadSceneDto {
    let mut rule_map: HashMap<String, &CodingRuleDto> = HashMap::new();
    for r in rules {
        rule_map.insert(r.code.to_uppercase(), r);
        if !r.numeric_code.is_empty() {
            rule_map.insert(r.numeric_code.clone(), r);
        }
    }

    let mut open_lines: HashMap<(String, String), OpenLine> = HashMap::new();
    let mut multi_pt_buffers: HashMap<String, Vec<(CadPoint2D, Option<f64>)>> = HashMap::new();

    let mut polylines: Vec<CadPolylineDto> = Vec::new();
    let mut arcs: Vec<CadArcDto> = Vec::new();
    let mut symbols: Vec<CadSymbolDto> = Vec::new();
    let mut layer_colors: HashMap<String, String> = HashMap::new();
    let mut layer_counts: HashMap<String, i64> = HashMap::new();

    let flush_line = |line: OpenLine,
                      closed: bool,
                      polylines: &mut Vec<CadPolylineDto>,
                      layer_counts: &mut HashMap<String, i64>| {
        if line.points.len() >= 2 {
            let final_points = if line.is_curve && line.points.len() >= 3 {
                let p3: Vec<CadPoint3D> = line.points.iter().map(to_p3).collect();
                catmull_rom_spline(&p3, 8).iter().map(to_p2).collect()
            } else {
                line.points
            };
            *layer_counts.entry(line.layer_name.clone()).or_insert(0) += 1;
            polylines.push(CadPolylineDto {
                layer_name: line.layer_name,
                color_hex: line.color_hex,
                closed,
                points: final_points,
            });
        }
    };

    for pt in points {
        let Some(parsed) = parse_code_token(&pt.code) else {
            continue;
        };

        let rule = rule_map.get(&parsed.object_key).copied();
        let layer_name = rule
            .map(|r| r.layer_name.clone())
            .unwrap_or_else(|| format!("CALQUE_{}", parsed.object_key));
        let color_hex = rule
            .map(|r| r.color_hex.clone())
            .unwrap_or_else(|| "#90CAF9".to_string());
        let symbol_type = rule
            .map(|r| r.symbol_type.clone())
            .unwrap_or_else(|| "circle".to_string());
        let default_size = rule.map(|r| r.default_size).unwrap_or(0.5);

        layer_colors
            .entry(layer_name.clone())
            .or_insert_with(|| color_hex.clone());

        let cad_pt = CadPoint2D {
            x: pt.x,
            y: pt.y,
            z: pt.z,
        };

        // Geometry = '3' (2-pt object) or '4' (3-pt object)
        if parsed.geometry == Some('3') {
            let buf_key = format!("{}_2", parsed.object_key);
            let buf = multi_pt_buffers.entry(buf_key).or_default();
            if parsed.action == Some('0') {
                buf.clear();
            }
            buf.push((cad_pt, parsed.param));
            if buf.len() == 2 {
                let p1 = to_p3(&buf[0].0);
                let p2 = to_p3(&buf[1].0);
                let is_circle = symbol_type == "circle" || parsed.object_key == "43";
                if is_circle {
                    if let Some((cx, cy, r)) = circle_from_2_points(&p1, &p2) {
                        *layer_counts.entry(layer_name.clone()).or_insert(0) += 1;
                        arcs.push(CadArcDto {
                            layer_name,
                            color_hex,
                            center_x: cx,
                            center_y: cy,
                            radius: r,
                            start_angle: 0.0,
                            sweep_angle: TAU,
                        });
                    }
                } else {
                    let w = buf[1].1.or(buf[0].1).unwrap_or(default_size);
                    if let Some(corners) = rectangle_from_2_points(&p1, &p2, w) {
                        *layer_counts.entry(layer_name.clone()).or_insert(0) += 1;
                        polylines.push(CadPolylineDto {
                            layer_name,
                            color_hex,
                            closed: true,
                            points: corners.iter().map(to_p2).collect(),
                        });
                    }
                }
                buf.clear();
            }
            continue;
        }

        if parsed.geometry == Some('4') && parsed.action != Some('4') {
            let buf_key = format!("{}_3", parsed.object_key);
            let buf = multi_pt_buffers.entry(buf_key).or_default();
            if parsed.action == Some('0') {
                buf.clear();
            }
            buf.push((cad_pt, parsed.param));
            if buf.len() == 3 {
                let p1 = to_p3(&buf[0].0);
                let p2 = to_p3(&buf[1].0);
                let p3 = to_p3(&buf[2].0);
                let is_circle = symbol_type == "circle" || parsed.object_key == "43";
                if is_circle {
                    if let Some((cx, cy, r, _, _)) = arc_from_3_points(&p1, &p2, &p3) {
                        *layer_counts.entry(layer_name.clone()).or_insert(0) += 1;
                        arcs.push(CadArcDto {
                            layer_name,
                            color_hex,
                            center_x: cx,
                            center_y: cy,
                            radius: r,
                            start_angle: 0.0,
                            sweep_angle: TAU,
                        });
                    }
                } else if let Some(corners) = rectangle_from_3_points(&p1, &p2, &p3) {
                    *layer_counts.entry(layer_name.clone()).or_insert(0) += 1;
                    polylines.push(CadPolylineDto {
                        layer_name,
                        color_hex,
                        closed: true,
                        points: corners.iter().map(to_p2).collect(),
                    });
                }
                buf.clear();
            }
            continue;
        }

        let key = (parsed.object_key.clone(), parsed.line_num.clone());
        let is_arc_geom = parsed.geometry == Some('1');

        match parsed.action {
            Some('4') => {
                // Isolated point / Symbol
                let sym = if symbol_type == "none" {
                    "circle".to_string()
                } else {
                    symbol_type
                };
                *layer_counts.entry(layer_name.clone()).or_insert(0) += 1;
                symbols.push(CadSymbolDto {
                    layer_name,
                    color_hex,
                    symbol_type: sym,
                    x: pt.x,
                    y: pt.y,
                    size: parsed.param.unwrap_or(default_size),
                    label: pt.point_number.clone(),
                });
            }
            Some('0') => {
                if let Some(prev) = open_lines.remove(&key) {
                    flush_line(prev, false, &mut polylines, &mut layer_counts);
                }
                open_lines.insert(
                    key,
                    OpenLine {
                        layer_name,
                        color_hex,
                        points: vec![cad_pt],
                        pending_arc_mid: None,
                        is_curve: is_arc_geom,
                    },
                );
            }
            Some('1') => {
                if let Some(line) = open_lines.get_mut(&key) {
                    if is_arc_geom && line.pending_arc_mid.is_none() && !line.points.is_empty() {
                        line.pending_arc_mid = Some(cad_pt);
                    } else if let Some(mid) = line.pending_arc_mid.take() {
                        if let Some(p1) = line.points.last() {
                            if let Some((cx, cy, r, start_angle, sweep_angle)) =
                                arc_from_3_points(&to_p3(p1), &to_p3(&mid), &to_p3(&cad_pt))
                            {
                                *layer_counts.entry(line.layer_name.clone()).or_insert(0) += 1;
                                arcs.push(CadArcDto {
                                    layer_name: line.layer_name.clone(),
                                    color_hex: line.color_hex.clone(),
                                    center_x: cx,
                                    center_y: cy,
                                    radius: r,
                                    start_angle,
                                    sweep_angle,
                                });
                                line.points.clear();
                                line.points.push(cad_pt);
                                continue;
                            } else {
                                line.points.push(mid);
                            }
                        }
                        line.points.push(cad_pt);
                    } else {
                        line.points.push(cad_pt);
                    }
                } else {
                    open_lines.insert(
                        key,
                        OpenLine {
                            layer_name,
                            color_hex,
                            points: vec![cad_pt],
                            pending_arc_mid: None,
                            is_curve: is_arc_geom,
                        },
                    );
                }
            }
            Some('2') => {
                if let Some(mut line) = open_lines.remove(&key) {
                    if let Some(mid) = line.pending_arc_mid.take() {
                        if let Some(p1) = line.points.last() {
                            if let Some((cx, cy, r, start_angle, sweep_angle)) =
                                arc_from_3_points(&to_p3(p1), &to_p3(&mid), &to_p3(&cad_pt))
                            {
                                *layer_counts.entry(line.layer_name.clone()).or_insert(0) += 1;
                                arcs.push(CadArcDto {
                                    layer_name: line.layer_name.clone(),
                                    color_hex: line.color_hex.clone(),
                                    center_x: cx,
                                    center_y: cy,
                                    radius: r,
                                    start_angle,
                                    sweep_angle,
                                });
                                flush_line(line, false, &mut polylines, &mut layer_counts);
                                continue;
                            } else {
                                line.points.push(mid);
                            }
                        }
                    }
                    line.points.push(cad_pt);
                    flush_line(line, false, &mut polylines, &mut layer_counts);
                }
            }
            Some('3') => {
                if let Some(mut line) = open_lines.remove(&key) {
                    if let Some(mid) = line.pending_arc_mid.take() {
                        line.points.push(mid);
                    }
                    line.points.push(cad_pt);
                    flush_line(line, true, &mut polylines, &mut layer_counts);
                }
            }
            None => {
                if let Some(line) = open_lines.get_mut(&key) {
                    line.points.push(cad_pt);
                } else if symbol_type != "none" {
                    *layer_counts.entry(layer_name.clone()).or_insert(0) += 1;
                    symbols.push(CadSymbolDto {
                        layer_name,
                        color_hex,
                        symbol_type,
                        x: pt.x,
                        y: pt.y,
                        size: default_size,
                        label: pt.point_number.clone(),
                    });
                }
            }
            _ => {}
        }
    }

    for (_, line) in open_lines {
        flush_line(line, false, &mut polylines, &mut layer_counts);
    }

    let mut layers: Vec<CadLayerDto> = layer_colors
        .into_iter()
        .map(|(name, color_hex)| {
            let entity_count = *layer_counts.get(&name).unwrap_or(&0);
            CadLayerDto {
                name,
                color_hex,
                entity_count,
            }
        })
        .collect();
    layers.sort_by(|a, b| a.name.cmp(&b.name));

    CadSceneDto {
        polylines,
        arcs,
        symbols,
        layers,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pt(num: &str, code: &str, x: f64, y: f64) -> MeasuredPointDto {
        MeasuredPointDto {
            observation_id: 1,
            project_id: 1,
            survey_id: 1,
            station_id: 1,
            point_number: num.to_string(),
            hz_rad: 0.0,
            v_rad: 1.5707963,
            slope_dist: 1.0,
            target_height: 1.5,
            code: code.to_string(),
            label: String::new(),
            mode: "plan".to_string(),
            timestamp: String::new(),
            x,
            y,
            z: 100.0,
            is_reference_point: false,
        }
    }

    #[test]
    fn test_numeric_2112_wall_sequence() {
        let rules = default_coding_rules();
        // 2102 (Start Mur Straight) -> 2112 (Inter Mur Straight) -> 2112 -> 2132 (Close Mur Straight)
        let pts = vec![
            pt("P1", "2102", 0.0, 0.0),
            pt("P2", "2112", 6.0, 0.0),
            pt("P3", "2112", 6.0, 4.0),
            pt("P4", "2132", 0.0, 4.0),
        ];
        let scene = parse_survey_coding(&pts, &rules);
        assert_eq!(scene.polylines.len(), 1);
        assert!(scene.polylines[0].closed);
        assert_eq!(scene.polylines[0].layer_name, "BATI_MUR");
        assert_eq!(scene.polylines[0].points.len(), 4);
    }

    #[test]
    fn test_numeric_free_line_01_and_arc_02() {
        let rules = default_coding_rules();
        let pts = vec![
            pt("P1", "0102", 0.0, 0.0),
            pt("P2", "0122", 5.0, 0.0),
            pt("P3", "0201", 0.0, 0.0),
            pt("P4", "0211", 1.0, 1.0),
            pt("P5", "0221", 2.0, 0.0),
        ];
        let scene = parse_survey_coding(&pts, &rules);
        assert_eq!(scene.polylines.len(), 1);
        assert_eq!(scene.polylines[0].layer_name, "DESSIN_LIBRE");
        assert_eq!(scene.arcs.len(), 1);
        assert!((scene.arcs[0].center_x - 1.0).abs() < 1e-6);
        assert!((scene.arcs[0].radius - 1.0).abs() < 1e-6);
    }

    #[test]
    fn test_numeric_plaq3_42_and_arbre_34() {
        let rules = default_coding_rules();
        let pts = vec![
            pt("P1", "4204", 0.0, 0.0),
            pt("P2", "4214", 1.0, 0.0),
            pt("P3", "4224", 1.0, 0.5),
            pt("P4", "3444 0.8", 5.0, 5.0),
        ];
        let scene = parse_survey_coding(&pts, &rules);
        assert_eq!(scene.polylines.len(), 1);
        assert!(scene.polylines[0].closed);
        assert_eq!(scene.polylines[0].points.len(), 4);
        assert_eq!(scene.symbols.len(), 1);
        assert!((scene.symbols[0].size - 0.8).abs() < 1e-6);
    }
}
