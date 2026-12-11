use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DxfVertex {
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

/// Flat DXF entity: kind is one of LINE, POLYLINE, ARC, CIRCLE, POINT, TEXT.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DxfEntityDto {
    pub kind: String,
    pub layer: String,
    pub points: Vec<DxfVertex>,
    pub closed: bool,
    pub radius: f64,
    pub start_angle_deg: f64,
    pub end_angle_deg: f64,
    pub text: String,
    pub height: f64,
}

fn blank(kind: &str, layer: &str) -> DxfEntityDto {
    DxfEntityDto {
        kind: kind.to_string(),
        layer: layer.to_string(),
        points: Vec::new(),
        closed: false,
        radius: 0.0,
        start_angle_deg: 0.0,
        end_angle_deg: 0.0,
        text: String::new(),
        height: 0.0,
    }
}

/// Parses the ENTITIES section of an ASCII DXF string (R12 to R2018 group-code pairs).
pub fn parse_dxf(content: &str) -> Vec<DxfEntityDto> {
    let lines: Vec<&str> = content.lines().map(|l| l.trim_end_matches('\r')).collect();
    let mut pairs: Vec<(i32, String)> = Vec::with_capacity(lines.len() / 2);
    let mut i = 0;
    while i + 1 < lines.len() {
        if let Ok(code) = lines[i].trim().parse::<i32>() {
            pairs.push((code, lines[i + 1].trim().to_string()));
        }
        i += 2;
    }

    let mut out: Vec<DxfEntityDto> = Vec::new();
    let mut in_entities = false;
    let mut cur: Option<DxfEntityDto> = None;
    let mut legacy_polyline: Option<DxfEntityDto> = None;
    let mut cur_x: Option<f64> = None;

    let flush = |cur: &mut Option<DxfEntityDto>, out: &mut Vec<DxfEntityDto>| {
        if let Some(e) = cur.take() {
            out.push(e);
        }
    };

    let mut idx = 0;
    while idx < pairs.len() {
        let (code, val) = (&pairs[idx].0, &pairs[idx].1);
        idx += 1;

        if *code == 0 && val == "SECTION" {
            flush(&mut cur, &mut out);
            if idx < pairs.len() && pairs[idx].0 == 2 {
                in_entities = pairs[idx].1 == "ENTITIES";
            }
            continue;
        }
        if *code == 0 && val == "ENDSEC" {
            flush(&mut cur, &mut out);
            if let Some(p) = legacy_polyline.take() {
                out.push(p);
            }
            in_entities = false;
            continue;
        }
        if !in_entities {
            continue;
        }

        if *code == 0 {
            match val.as_str() {
                "VERTEX" => {
                    flush(&mut cur, &mut out);
                    cur = Some(blank("VERTEX", ""));
                    cur_x = None;
                }
                "SEQEND" => {
                    flush(&mut cur, &mut out);
                    if let Some(p) = legacy_polyline.take() {
                        out.push(p);
                    }
                }
                other => {
                    flush(&mut cur, &mut out);
                    if let Some(p) = legacy_polyline.take() {
                        out.push(p);
                    }
                    cur_x = None;
                    cur = match other {
                        "LINE" => Some(blank("LINE", "0")),
                        "LWPOLYLINE" => Some(blank("POLYLINE", "0")),
                        "POLYLINE" => {
                            legacy_polyline = Some(blank("POLYLINE", "0"));
                            None
                        }
                        "ARC" => Some(blank("ARC", "0")),
                        "CIRCLE" => Some(blank("CIRCLE", "0")),
                        "POINT" => Some(blank("POINT", "0")),
                        "TEXT" | "MTEXT" => Some(blank("TEXT", "0")),
                        _ => None,
                    };
                }
            }
            continue;
        }

        let num = val.parse::<f64>().unwrap_or(0.0);
        if cur.is_none() {
            if let Some(p) = legacy_polyline.as_mut() {
                match *code {
                    8 => p.layer = val.clone(),
                    70 => p.closed = (num as i64) & 1 == 1,
                    _ => {}
                }
            }
            continue;
        }
        let e = cur.as_mut().unwrap();
        if *code == 8 {
            e.layer = val.clone();
            continue;
        }

        match e.kind.as_str() {
            "LINE" => match *code {
                10 => e.points.push(DxfVertex { x: num, y: 0.0, z: 0.0 }),
                20 => {
                    if let Some(p) = e.points.last_mut() {
                        p.y = num;
                    }
                }
                30 => {
                    if let Some(p) = e.points.last_mut() {
                        p.z = num;
                    }
                }
                11 => e.points.push(DxfVertex { x: num, y: 0.0, z: 0.0 }),
                21 => {
                    if let Some(p) = e.points.last_mut() {
                        p.y = num;
                    }
                }
                31 => {
                    if let Some(p) = e.points.last_mut() {
                        p.z = num;
                    }
                }
                _ => {}
            },
            "POLYLINE" => match *code {
                70 => e.closed = (num as i64) & 1 == 1,
                10 => cur_x = Some(num),
                20 => {
                    if let Some(x) = cur_x.take() {
                        e.points.push(DxfVertex { x, y: num, z: 0.0 });
                    }
                }
                _ => {}
            },
            "VERTEX" => match *code {
                10 => cur_x = Some(num),
                20 => {
                    if let Some(x) = cur_x.take() {
                        e.points.push(DxfVertex { x, y: num, z: 0.0 });
                    }
                }
                30 => {
                    if let Some(p) = e.points.last_mut() {
                        p.z = num;
                    }
                }
                _ => {}
            },
            "ARC" | "CIRCLE" | "POINT" | "TEXT" => match *code {
                10 => e.points = vec![DxfVertex { x: num, y: 0.0, z: 0.0 }],
                20 => {
                    if let Some(p) = e.points.first_mut() {
                        p.y = num;
                    }
                }
                30 => {
                    if let Some(p) = e.points.first_mut() {
                        p.z = num;
                    }
                }
                40 => {
                    if e.kind == "TEXT" {
                        e.height = num;
                    } else {
                        e.radius = num;
                    }
                }
                50 => e.start_angle_deg = num,
                51 => e.end_angle_deg = num,
                1 => e.text = val.clone(),
                _ => {}
            },
            _ => {}
        }

        if let Some(c) = cur.as_ref() {
            if c.kind == "VERTEX" && !c.points.is_empty() {
                if let Some(p) = legacy_polyline.as_mut() {
                    if idx >= pairs.len() || pairs[idx].0 == 0 {
                        p.points.extend(c.points.clone());
                        cur = None;
                    }
                }
            }
        }
    }

    flush(&mut cur, &mut out);
    if let Some(p) = legacy_polyline.take() {
        out.push(p);
    }

    out.into_iter()
        .filter(|e| match e.kind.as_str() {
            "VERTEX" => false,
            "LINE" => e.points.len() == 2,
            "POLYLINE" => e.points.len() >= 2,
            "ARC" | "CIRCLE" => !e.points.is_empty() && e.radius > 0.0,
            "POINT" | "TEXT" => !e.points.is_empty(),
            _ => false,
        })
        .collect()
}

pub fn snap_points(e: &DxfEntityDto) -> Vec<DxfVertex> {
    match e.kind.as_str() {
        "LINE" | "POLYLINE" | "POINT" => e.points.clone(),
        "ARC" => {
            let c = &e.points[0];
            let a1 = e.start_angle_deg.to_radians();
            let a2 = e.end_angle_deg.to_radians();
            vec![
                DxfVertex { x: c.x + e.radius * a1.cos(), y: c.y + e.radius * a1.sin(), z: c.z },
                DxfVertex { x: c.x + e.radius * a2.cos(), y: c.y + e.radius * a2.sin(), z: c.z },
            ]
        }
        "CIRCLE" => vec![e.points[0].clone()],
        _ => Vec::new(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = "0\nSECTION\n2\nENTITIES\n\
0\nLINE\n8\nMURS\n10\n0.0\n20\n0.0\n30\n0.0\n11\n5.0\n21\n0.0\n31\n0.0\n\
0\nLWPOLYLINE\n8\nBATI\n90\n3\n70\n1\n10\n0.0\n20\n0.0\n10\n4.0\n20\n0.0\n10\n4.0\n20\n3.0\n\
0\nARC\n8\nCLOT\n10\n1.0\n20\n1.0\n30\n0.0\n40\n2.0\n50\n0.0\n51\n90.0\n\
0\nCIRCLE\n8\nREG\n10\n9.0\n20\n9.0\n30\n0.0\n40\n0.5\n\
0\nPOINT\n8\nPTS\n10\n7.0\n20\n8.0\n30\n12.5\n\
0\nTEXT\n8\nTXT\n10\n2.0\n20\n2.0\n30\n0.0\n40\n0.3\n1\nCour\n\
0\nPOLYLINE\n8\nOLD\n66\n1\n70\n0\n0\nVERTEX\n8\nOLD\n10\n0.0\n20\n0.0\n30\n0.0\n0\nVERTEX\n8\nOLD\n10\n2.0\n20\n2.0\n30\n0.0\n0\nSEQEND\n8\nOLD\n\
0\nENDSEC\n0\nEOF\n";

    #[test]
    fn test_parse_all_entity_kinds() {
        let ents = parse_dxf(SAMPLE);
        let kinds: Vec<&str> = ents.iter().map(|e| e.kind.as_str()).collect();
        assert_eq!(kinds, vec!["LINE", "POLYLINE", "ARC", "CIRCLE", "POINT", "TEXT", "POLYLINE"]);
        assert_eq!(ents[0].layer, "MURS");
        assert!((ents[0].points[1].x - 5.0).abs() < 1e-9);
        assert!(ents[1].closed);
        assert_eq!(ents[1].points.len(), 3);
        assert!((ents[2].radius - 2.0).abs() < 1e-9);
        assert!((ents[2].end_angle_deg - 90.0).abs() < 1e-9);
        assert!((ents[4].points[0].z - 12.5).abs() < 1e-9);
        assert_eq!(ents[5].text, "Cour");
        assert_eq!(ents[6].points.len(), 2);
    }

    #[test]
    fn test_snap_points_of_arc_and_line() {
        let ents = parse_dxf(SAMPLE);
        let line_snaps = snap_points(&ents[0]);
        assert_eq!(line_snaps.len(), 2);
        let arc_snaps = snap_points(&ents[2]);
        assert!((arc_snaps[0].x - 3.0).abs() < 1e-9);
        assert!((arc_snaps[1].y - 3.0).abs() < 1e-9);
    }
}
