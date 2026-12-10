use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use crate::db::models::MeasuredPointDto;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CodingRuleDto {
    pub code: String,
    pub layer_name: String,
    pub color_hex: String,
    pub symbol_type: String,
    pub default_size: f64,
    pub description: String,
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
    vec![
        CodingRuleDto {
            code: "MUR".to_string(),
            layer_name: "BATI_MUR".to_string(),
            color_hex: "#EF5350".to_string(),
            symbol_type: "none".to_string(),
            default_size: 0.4,
            description: "Mur / Bâti".to_string(),
        },
        CodingRuleDto {
            code: "BORD".to_string(),
            layer_name: "VOIRIE_BORDURE".to_string(),
            color_hex: "#9E9E9E".to_string(),
            symbol_type: "none".to_string(),
            default_size: 0.4,
            description: "Bordure de voirie".to_string(),
        },
        CodingRuleDto {
            code: "CLOT".to_string(),
            layer_name: "CLOTURE".to_string(),
            color_hex: "#66BB6A".to_string(),
            symbol_type: "none".to_string(),
            default_size: 0.4,
            description: "Clôture / Haie".to_string(),
        },
        CodingRuleDto {
            code: "ARBRE".to_string(),
            layer_name: "VEGETATION".to_string(),
            color_hex: "#4CAF50".to_string(),
            symbol_type: "circle".to_string(),
            default_size: 0.6,
            description: "Arbre / Végétation".to_string(),
        },
        CodingRuleDto {
            code: "REG".to_string(),
            layer_name: "RESEAUX".to_string(),
            color_hex: "#42A5F5".to_string(),
            symbol_type: "square".to_string(),
            default_size: 0.5,
            description: "Regard / Réseaux".to_string(),
        },
        CodingRuleDto {
            code: "OUV".to_string(),
            layer_name: "OUVERTURES".to_string(),
            color_hex: "#26C6DA".to_string(),
            symbol_type: "none".to_string(),
            default_size: 0.4,
            description: "Ouverture / Porte / Fenêtre".to_string(),
        },
    ]
}

#[derive(Debug, Clone)]
struct ParsedCode {
    base_code: String,
    line_num: String,
    modifier: Option<char>,
    param: Option<f64>,
}

fn parse_code_token(raw: &str) -> Option<ParsedCode> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    let parts: Vec<&str> = trimmed.split_whitespace().collect();
    let head = parts[0].to_uppercase();

    // Split trailing digits from head: e.g. BORD1 -> ("BORD", "1")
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

    let modifier = parts
        .get(1)
        .and_then(|s| s.chars().next())
        .map(|c| c.to_ascii_uppercase())
        .filter(|c| matches!(c, 'D' | 'I' | 'F' | 'C' | 'A' | 'S'));

    let param = parts.get(2).and_then(|s| s.replace(',', ".").parse::<f64>().ok());

    Some(ParsedCode {
        base_code,
        line_num,
        modifier,
        param,
    })
}

#[derive(Debug, Clone)]
struct OpenLine {
    layer_name: String,
    color_hex: String,
    points: Vec<CadPoint2D>,
    pending_arc_mid: Option<CadPoint2D>,
}

fn circle_from_3_points(p1: &CadPoint2D, p2: &CadPoint2D, p3: &CadPoint2D) -> Option<CadArcDto> {
    let d = 2.0 * (p1.x * (p2.y - p3.y) + p2.x * (p3.y - p1.y) + p3.x * (p1.y - p2.y));
    if d.abs() < 1e-9 {
        return None;
    }
    let p1_sq = p1.x * p1.x + p1.y * p1.y;
    let p2_sq = p2.x * p2.x + p2.y * p2.y;
    let p3_sq = p3.x * p3.x + p3.y * p3.y;

    let ux = (p1_sq * (p2.y - p3.y) + p2_sq * (p3.y - p1.y) + p3_sq * (p1.y - p2.y)) / d;
    let uy = (p1_sq * (p3.x - p2.x) + p2_sq * (p1.x - p3.x) + p3_sq * (p2.x - p1.x)) / d;
    let radius = ((p1.x - ux).powi(2) + (p1.y - uy).powi(2)).sqrt();

    let a1 = (p1.y - uy).atan2(p1.x - ux);
    let a2 = (p2.y - uy).atan2(p2.x - ux);
    let a3 = (p3.y - uy).atan2(p3.x - ux);

    let two_pi = std::f64::consts::TAU;
    let norm = |a: f64| -> f64 {
        let mut r = a % two_pi;
        if r < 0.0 {
            r += two_pi;
        }
        r
    };

    let ccw_12 = norm(a2 - a1);
    let ccw_13 = norm(a3 - a1);
    let sweep = if ccw_12 <= ccw_13 {
        ccw_13
    } else {
        ccw_13 - two_pi
    };

    Some(CadArcDto {
        layer_name: String::new(),
        color_hex: String::new(),
        center_x: ux,
        center_y: uy,
        radius,
        start_angle: a1,
        sweep_angle: sweep,
    })
}

/// Parses sequential Covadis-style codes on survey points into drawable CAD entities.
pub fn parse_survey_coding(points: &[MeasuredPointDto], rules: &[CodingRuleDto]) -> CadSceneDto {
    let rule_map: HashMap<String, &CodingRuleDto> =
        rules.iter().map(|r| (r.code.to_uppercase(), r)).collect();

    let mut open_lines: HashMap<(String, String), OpenLine> = HashMap::new();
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
            *layer_counts.entry(line.layer_name.clone()).or_insert(0) += 1;
            polylines.push(CadPolylineDto {
                layer_name: line.layer_name,
                color_hex: line.color_hex,
                closed,
                points: line.points,
            });
        }
    };

    for pt in points {
        let Some(parsed) = parse_code_token(&pt.code) else {
            continue;
        };

        let rule = rule_map.get(&parsed.base_code).copied();
        let layer_name = rule
            .map(|r| r.layer_name.clone())
            .unwrap_or_else(|| format!("CALQUE_{}", parsed.base_code));
        let color_hex = rule
            .map(|r| r.color_hex.clone())
            .unwrap_or_else(|| "#90CAF9".to_string());
        let symbol_type = rule
            .map(|r| r.symbol_type.clone())
            .unwrap_or_else(|| "circle".to_string());
        let default_size = rule.map(|r| r.default_size).unwrap_or(0.5);

        layer_colors.entry(layer_name.clone()).or_insert_with(|| color_hex.clone());

        let cad_pt = CadPoint2D {
            x: pt.x,
            y: pt.y,
            z: pt.z,
        };
        let key = (parsed.base_code.clone(), parsed.line_num.clone());

        match parsed.modifier {
            Some('S') => {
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
            Some('D') => {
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
                    },
                );
            }
            Some('A') => {
                if let Some(line) = open_lines.get_mut(&key) {
                    line.pending_arc_mid = Some(cad_pt);
                } else {
                    open_lines.insert(
                        key,
                        OpenLine {
                            layer_name,
                            color_hex,
                            points: vec![cad_pt],
                            pending_arc_mid: None,
                        },
                    );
                }
            }
            Some('I') => {
                if let Some(line) = open_lines.get_mut(&key) {
                    if let Some(mid) = line.pending_arc_mid.take() {
                        if let Some(p1) = line.points.last() {
                            if let Some(mut arc) = circle_from_3_points(p1, &mid, &cad_pt) {
                                arc.layer_name = line.layer_name.clone();
                                arc.color_hex = line.color_hex.clone();
                                *layer_counts.entry(line.layer_name.clone()).or_insert(0) += 1;
                                arcs.push(arc);
                                if line.points.len() >= 2 {
                                    let finished = OpenLine {
                                        layer_name: line.layer_name.clone(),
                                        color_hex: line.color_hex.clone(),
                                        points: std::mem::take(&mut line.points),
                                        pending_arc_mid: None,
                                    };
                                    flush_line(finished, false, &mut polylines, &mut layer_counts);
                                } else {
                                    line.points.clear();
                                }
                                line.points.push(cad_pt);
                                continue;
                            } else {
                                line.points.push(mid);
                            }
                        }
                    }
                    line.points.push(cad_pt);
                } else {
                    open_lines.insert(
                        key,
                        OpenLine {
                            layer_name,
                            color_hex,
                            points: vec![cad_pt],
                            pending_arc_mid: None,
                        },
                    );
                }
            }
            Some('F') => {
                if let Some(mut line) = open_lines.remove(&key) {
                    if let Some(mid) = line.pending_arc_mid.take() {
                        if let Some(p1) = line.points.last() {
                            if let Some(mut arc) = circle_from_3_points(p1, &mid, &cad_pt) {
                                arc.layer_name = line.layer_name.clone();
                                arc.color_hex = line.color_hex.clone();
                                *layer_counts.entry(line.layer_name.clone()).or_insert(0) += 1;
                                arcs.push(arc);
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
            Some('C') => {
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
                    if let Some(mid) = line.pending_arc_mid.take() {
                        if let Some(p1) = line.points.last() {
                            if let Some(mut arc) = circle_from_3_points(p1, &mid, &cad_pt) {
                                arc.layer_name = line.layer_name.clone();
                                arc.color_hex = line.color_hex.clone();
                                *layer_counts.entry(line.layer_name.clone()).or_insert(0) += 1;
                                arcs.push(arc);
                                line.points.clear();
                                line.points.push(cad_pt);
                                continue;
                            } else {
                                line.points.push(mid);
                            }
                        }
                    }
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
        }
    }

    #[test]
    fn test_closed_wall_mur_d_to_c() {
        let rules = default_coding_rules();
        let pts = vec![
            pt("P1", "MUR D", 0.0, 0.0),
            pt("P2", "MUR", 6.0, 0.0),
            pt("P3", "MUR I", 6.0, 4.0),
            pt("P4", "MUR C", 0.0, 4.0),
        ];
        let scene = parse_survey_coding(&pts, &rules);
        assert_eq!(scene.polylines.len(), 1);
        assert!(scene.polylines[0].closed);
        assert_eq!(scene.polylines[0].layer_name, "BATI_MUR");
        assert_eq!(scene.polylines[0].points.len(), 4);
    }

    #[test]
    fn test_multiline_simultaneous_bord1_bord2() {
        let rules = default_coding_rules();
        let pts = vec![
            pt("P1", "BORD1 D", 0.0, 0.0),
            pt("P2", "BORD2 D", 0.0, 5.0),
            pt("P3", "BORD1 I", 10.0, 0.0),
            pt("P4", "BORD2 F", 10.0, 5.0),
            pt("P5", "BORD1 F", 20.0, 0.0),
        ];
        let scene = parse_survey_coding(&pts, &rules);
        assert_eq!(scene.polylines.len(), 2);
        assert!(scene.polylines.iter().all(|p| p.layer_name == "VOIRIE_BORDURE"));
        assert!(scene.polylines.iter().all(|p| !p.closed));
    }

    #[test]
    fn test_3point_arc_and_symbol() {
        let rules = default_coding_rules();
        let pts = vec![
            pt("P1", "CLOT D", 0.0, 0.0),
            pt("P2", "CLOT A", 1.0, 1.0),
            pt("P3", "CLOT F", 2.0, 0.0),
            pt("P4", "ARBRE S 0.8", 5.0, 5.0),
        ];
        let scene = parse_survey_coding(&pts, &rules);
        assert_eq!(scene.arcs.len(), 1);
        assert!((scene.arcs[0].center_x - 1.0).abs() < 1e-6);
        assert!((scene.arcs[0].center_y - 0.0).abs() < 1e-6);
        assert!((scene.arcs[0].radius - 1.0).abs() < 1e-6);

        assert_eq!(scene.symbols.len(), 1);
        assert_eq!(scene.symbols[0].symbol_type, "circle");
        assert!((scene.symbols[0].size - 0.8).abs() < 1e-6);
    }
}
