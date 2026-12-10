use std::collections::{HashMap, HashSet};
use std::f64::consts::TAU;
use std::fmt::Write as _;

use crate::coding::CadSceneDto;
use crate::db::models::{ManualEntityDto, MeasuredPointDto, StationDto};
use crate::math::{project_point_to_facade, FacadePlaneDto};

fn hex_to_aci(hex: &str) -> u8 {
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

fn dxf_line_type(layer: &str) -> &'static str {
    if layer.contains("AXE") || layer.contains("TALUS") {
        "DASHED"
    } else {
        "CONTINUOUS"
    }
}

fn map_coords(
    x: f64,
    y: f64,
    z: f64,
    mode: &str,
    facade: Option<&FacadePlaneDto>,
) -> (f64, f64, f64) {
    if mode.eq_ignore_ascii_case("FACADE") {
        if let Some(plane) = facade {
            let (u, v, w) = project_point_to_facade(plane, x, y, z);
            return (u, v, w);
        }
    }
    (x, y, z)
}

#[allow(clippy::too_many_arguments)]
pub fn generate_dxf_string(
    stations: &[StationDto],
    points: &[MeasuredPointDto],
    manual_entities: &[ManualEntityDto],
    cad_scene: &CadSceneDto,
    mode: &str,
    decimals: usize,
    facade_plane: Option<&FacadePlaneDto>,
) -> String {
    let mut out = String::with_capacity(16_384);
    let prec = decimals.clamp(1, 6);
    let is_3d = mode.eq_ignore_ascii_case("3D");

    // HEADER
    let _ = writeln!(out, "0\nSECTION\n2\nHEADER");
    let _ = writeln!(out, "9\n$ACADVER\n1\nAC1015");
    let _ = writeln!(out, "9\n$INSUNITS\n70\n6");
    let _ = writeln!(out, "0\nENDSEC");

    // TABLES (LTYPE + LAYER)
    let _ = writeln!(out, "0\nSECTION\n2\nTABLES");
    let _ = writeln!(out, "0\nTABLE\n2\nLTYPE\n70\n2");
    let _ = writeln!(
        out,
        "0\nLTYPE\n2\nCONTINUOUS\n70\n0\n3\nSolid line\n72\n65\n73\n0\n40\n0.0"
    );
    let _ = writeln!(
        out,
        "0\nLTYPE\n2\nDASHED\n70\n0\n3\nDashed __ __ __\n72\n65\n73\n2\n40\n0.75\n49\n0.5\n49\n-0.25"
    );
    let _ = writeln!(out, "0\nENDTAB");

    let mut layers: Vec<(String, u8, &'static str)> = vec![
        ("TOPO_POINTS".into(), 4, "CONTINUOUS"),
        ("TOPO_MATRICULES".into(), 7, "CONTINUOUS"),
        ("TOPO_ALTITUDES".into(), 2, "CONTINUOUS"),
        ("TOPO_STATIONS".into(), 1, "CONTINUOUS"),
        ("TOPO_TEXTES_MANUELS".into(), 30, "CONTINUOUS"),
        ("MANUEL".into(), 30, "CONTINUOUS"),
    ];
    let mut seen: HashSet<String> = layers.iter().map(|l| l.0.clone()).collect();
    for l in &cad_scene.layers {
        if seen.insert(l.name.clone()) {
            layers.push((l.name.clone(), hex_to_aci(&l.color_hex), dxf_line_type(&l.name)));
        }
    }

    let _ = writeln!(out, "0\nTABLE\n2\nLAYER\n70\n{}", layers.len());
    for (name, aci, ltype) in &layers {
        let _ = writeln!(
            out,
            "0\nLAYER\n2\n{name}\n70\n0\n62\n{aci}\n6\n{ltype}"
        );
    }
    let _ = writeln!(out, "0\nENDTAB");
    let _ = writeln!(out, "0\nENDSEC");

    // BLOCKS (Symbols)
    let _ = writeln!(out, "0\nSECTION\n2\nBLOCKS");
    for (bname, is_sq) in [("SYM_CIRCLE", false), ("SYM_SQUARE", true), ("SYM_STATION", true)] {
        let _ = writeln!(out, "0\nBLOCK\n8\n0\n2\n{bname}\n70\n0\n10\n0.0\n20\n0.0\n30\n0.0");
        if is_sq {
            let _ = writeln!(
                out,
                "0\nLWPOLYLINE\n8\n0\n90\n4\n70\n1\n10\n-0.5\n20\n-0.5\n10\n0.5\n20\n-0.5\n10\n0.5\n20\n0.5\n10\n-0.5\n20\n0.5"
            );
        } else {
            let _ = writeln!(out, "0\nCIRCLE\n8\n0\n10\n0.0\n20\n0.0\n30\n0.0\n40\n0.5");
        }
        let _ = writeln!(out, "0\nENDBLK\n8\n0");
    }
    let _ = writeln!(out, "0\nENDSEC");

    // ENTITIES
    let _ = writeln!(out, "0\nSECTION\n2\nENTITIES");

    // Stations
    if !mode.eq_ignore_ascii_case("FACADE") {
        for s in stations {
            let _ = writeln!(
                out,
                "0\nINSERT\n8\nTOPO_STATIONS\n2\nSYM_STATION\n10\n{:.4}\n20\n{:.4}\n30\n{:.4}\n41\n0.4\n42\n0.4\n43\n0.4",
                s.x, s.y, s.z
            );
            let _ = writeln!(
                out,
                "0\nTEXT\n8\nTOPO_STATIONS\n10\n{:.4}\n20\n{:.4}\n30\n{:.4}\n40\n0.25\n1\n{}",
                s.x + 0.25,
                s.y + 0.1,
                s.z,
                s.name
            );
        }
    }

    // Points, Matricules, Altitudes
    for pt in points {
        let (px, py, pz) = map_coords(pt.x, pt.y, pt.z, mode, facade_plane);
        let _ = writeln!(
            out,
            "0\nPOINT\n8\nTOPO_POINTS\n10\n{px:.4}\n20\n{py:.4}\n30\n{pz:.4}"
        );
        let _ = writeln!(
            out,
            "0\nTEXT\n8\nTOPO_MATRICULES\n10\n{:.4}\n20\n{:.4}\n30\n{pz:.4}\n40\n0.20\n1\n{}",
            px + 0.12,
            py + 0.08,
            pt.point_number
        );
        let _ = writeln!(
            out,
            "0\nTEXT\n8\nTOPO_ALTITUDES\n10\n{:.4}\n20\n{:.4}\n30\n{pz:.4}\n40\n0.16\n1\n{:.prec$}",
            px + 0.12,
            py - 0.18,
            pt.z
        );
    }

    // CAD Polylines
    for poly in &cad_scene.polylines {
        if poly.points.len() < 2 {
            continue;
        }
        let flag = if poly.closed { 1 } else { 0 };
        if is_3d {
            let flag3d = if poly.closed { 9 } else { 8 };
            let _ = writeln!(
                out,
                "0\nPOLYLINE\n8\n{}\n66\n1\n70\n{flag3d}\n10\n0.0\n20\n0.0\n30\n0.0",
                poly.layer_name
            );
            for p in &poly.points {
                let _ = writeln!(
                    out,
                    "0\nVERTEX\n8\n{}\n70\n32\n10\n{:.4}\n20\n{:.4}\n30\n{:.4}",
                    poly.layer_name, p.x, p.y, p.z
                );
            }
            let _ = writeln!(out, "0\nSEQEND\n8\n{}", poly.layer_name);
        } else {
            let _ = writeln!(
                out,
                "0\nLWPOLYLINE\n8\n{}\n90\n{}\n70\n{flag}",
                poly.layer_name,
                poly.points.len()
            );
            for p in &poly.points {
                let (px, py, _) = map_coords(p.x, p.y, p.z, mode, facade_plane);
                let _ = writeln!(out, "10\n{px:.4}\n20\n{py:.4}");
            }
        }
    }

    // CAD Arcs & Circles
    if !mode.eq_ignore_ascii_case("FACADE") {
        for arc in &cad_scene.arcs {
            if (arc.sweep_angle.abs() - TAU).abs() < 1e-3 {
                let _ = writeln!(
                    out,
                    "0\nCIRCLE\n8\n{}\n10\n{:.4}\n20\n{:.4}\n30\n0.0\n40\n{:.4}",
                    arc.layer_name, arc.center_x, arc.center_y, arc.radius
                );
            } else {
                let mut start_deg = arc.start_angle.to_degrees();
                let mut end_deg = (arc.start_angle + arc.sweep_angle).to_degrees();
                if arc.sweep_angle < 0.0 {
                    std::mem::swap(&mut start_deg, &mut end_deg);
                }
                let _ = writeln!(
                    out,
                    "0\nARC\n8\n{}\n10\n{:.4}\n20\n{:.4}\n30\n0.0\n40\n{:.4}\n50\n{:.4}\n51\n{:.4}",
                    arc.layer_name, arc.center_x, arc.center_y, arc.radius, start_deg, end_deg
                );
            }
        }

        for sym in &cad_scene.symbols {
            let bname = if sym.symbol_type == "square" {
                "SYM_SQUARE"
            } else {
                "SYM_CIRCLE"
            };
            let _ = writeln!(
                out,
                "0\nINSERT\n8\n{}\n2\n{bname}\n10\n{:.4}\n20\n{:.4}\n30\n0.0\n41\n{:.3}\n42\n{:.3}\n43\n{:.3}",
                sym.layer_name, sym.x, sym.y, sym.size, sym.size, sym.size
            );
        }
    }

    // Manual entities
    let pt_map: HashMap<i64, &MeasuredPointDto> =
        points.iter().map(|p| (p.observation_id, p)).collect();
    for ent in manual_entities {
        match ent.entity_type.as_str() {
            "TEXT_FREE" | "TEXT_NOTE" | "SITE_NOTE" => {
                let (tx, ty, tz) = map_coords(ent.x, ent.y, ent.z, mode, facade_plane);
                let height = (ent.font_size * 0.02).clamp(0.12, 1.0);
                let _ = writeln!(
                    out,
                    "0\nTEXT\n8\nTOPO_TEXTES_MANUELS\n10\n{tx:.4}\n20\n{ty:.4}\n30\n{tz:.4}\n40\n{height:.3}\n50\n{:.2}\n1\n{}",
                    ent.angle_deg, ent.text_content_safe()
                );
            }
            "LINE" | "POLYLINE" => {
                let ids: Vec<i64> = parse_id_list(&ent.point_ids_json);
                let coords: Vec<(f64, f64, f64)> = ids
                    .iter()
                    .filter_map(|id| pt_map.get(id))
                    .map(|p| map_coords(p.x, p.y, p.z, mode, facade_plane))
                    .collect();
                if coords.len() >= 2 {
                    let _ = writeln!(
                        out,
                        "0\nLWPOLYLINE\n8\n{}\n90\n{}\n70\n0",
                        ent.layer_name,
                        coords.len()
                    );
                    for (cx, cy, _) in coords {
                        let _ = writeln!(out, "10\n{cx:.4}\n20\n{cy:.4}");
                    }
                }
            }
            _ => {}
        }
    }

    let _ = writeln!(out, "0\nENDSEC\n0\nEOF");
    out
}

trait SafeDxfText {
    fn text_content_safe(&self) -> String;
}

impl SafeDxfText for ManualEntityDto {
    fn text_content_safe(&self) -> String {
        self.text_content.replace(['\r', '\n'], " ")
    }
}

fn parse_id_list(json_str: &str) -> Vec<i64> {
    json_str
        .trim_matches(|c| c == '[' || c == ']')
        .split(',')
        .filter_map(|s| s.trim().parse::<i64>().ok())
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::coding::parser::{default_coding_rules, parse_survey_coding};

    fn pt(id: i64, num: &str, code: &str, x: f64, y: f64, z: f64) -> MeasuredPointDto {
        MeasuredPointDto {
            observation_id: id,
            project_id: 1,
            survey_id: 1,
            station_id: 1,
            point_number: num.to_string(),
            hz_rad: 0.0,
            v_rad: 1.57,
            slope_dist: 5.0,
            target_height: 1.5,
            code: code.to_string(),
            label: String::new(),
            mode: "plan".to_string(),
            timestamp: String::new(),
            x,
            y,
            z,
            is_reference_point: false,
        }
    }

    #[test]
    fn test_dxf_export_contains_layers_blocks_and_entities() {
        let rules = default_coding_rules();
        let pts = vec![
            pt(1, "P1", "2102", 1000.0, 1000.0, 100.0),
            pt(2, "P2", "2112", 1006.0, 1000.0, 100.0),
            pt(3, "P3", "2132", 1006.0, 1004.0, 100.0),
            pt(4, "P4", "3444 0.8", 1002.0, 1002.0, 100.0),
        ];
        let scene = parse_survey_coding(&pts, &rules);
        let dxf = generate_dxf_string(&[], &pts, &[], &scene, "PLAN", 2, None);

        assert!(dxf.contains("AC1015"));
        assert!(dxf.contains("TOPO_POINTS"));
        assert!(dxf.contains("TOPO_MATRICULES"));
        assert!(dxf.contains("TOPO_ALTITUDES"));
        assert!(dxf.contains("BATI_MUR"));
        assert!(dxf.contains("LWPOLYLINE"));
        assert!(dxf.contains("INSERT"));
        assert!(dxf.contains("100.00"));
        assert!(dxf.ends_with("0\nEOF\n"));
    }
}
