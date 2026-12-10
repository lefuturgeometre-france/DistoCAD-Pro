use std::collections::HashMap;
use std::fmt::Write as _;

use crate::coding::CadSceneDto;
use crate::db::models::{MeasuredPointDto, StationDto};

pub fn generate_csv_string(
    stations: &[StationDto],
    points: &[MeasuredPointDto],
    separator: &str,
    columns: &[String],
) -> String {
    let st_map: HashMap<i64, &str> = stations
        .iter()
        .map(|s| (s.id, s.name.as_str()))
        .collect();

    let sep = if separator.is_empty() { ";" } else { separator };
    let cols: Vec<&str> = if columns.is_empty() {
        vec!["Matricule", "X", "Y", "Z", "Code", "Libelle"]
    } else {
        columns.iter().map(|s| s.as_str()).collect()
    };

    let mut out = String::new();
    let _ = writeln!(out, "{}", cols.join(sep));

    for pt in points {
        let mut row = Vec::with_capacity(cols.len());
        for col in &cols {
            let val = match col.to_lowercase().as_str() {
                "matricule" => pt.point_number.clone(),
                "x" => format!("{:.4}", pt.x),
                "y" => format!("{:.4}", pt.y),
                "z" => format!("{:.4}", pt.z),
                "code" => pt.code.clone(),
                "libelle" | "libellé" => pt.label.clone(),
                "station" => st_map
                    .get(&pt.station_id)
                    .copied()
                    .unwrap_or("")
                    .to_string(),
                "hz" => format!("{:.4}", pt.hz_rad.to_degrees()),
                "v" => format!("{:.4}", pt.v_rad.to_degrees()),
                "di" => format!("{:.4}", pt.slope_dist),
                _ => String::new(),
            };
            row.push(val);
        }
        let _ = writeln!(out, "{}", row.join(sep));
    }
    out
}

pub fn generate_landxml_string(
    project_name: &str,
    points: &[MeasuredPointDto],
    cad_scene: &CadSceneDto,
) -> String {
    let mut out = String::with_capacity(8192);
    let _ = writeln!(out, r#"<?xml version="1.0" encoding="UTF-8"?>"#);
    let _ = writeln!(
        out,
        r#"<LandXML xmlns="http://www.landxml.org/schema/LandXML-1.2" version="1.2">"#
    );
    let _ = writeln!(out, r#"  <Project name="{}" />"#, escape_xml(project_name));
    let _ = writeln!(
        out,
        r#"  <Units><Metric areaUnit="squareMeter" linearUnit="meter" volumeUnit="cubicMeter" /></Units>"#
    );
    let _ = writeln!(out, "  <CgPoints>");
    for pt in points {
        let _ = writeln!(
            out,
            r#"    <CgPoint name="{}" code="{}">{:.4} {:.4} {:.4}</CgPoint>"#,
            escape_xml(&pt.point_number),
            escape_xml(&pt.code),
            pt.y,
            pt.x,
            pt.z
        );
    }
    let _ = writeln!(out, "  </CgPoints>");

    if !cad_scene.polylines.is_empty() {
        let _ = writeln!(out, "  <PlanFeatures>");
        for (i, poly) in cad_scene.polylines.iter().enumerate() {
            let _ = writeln!(
                out,
                r#"    <PlanFeature name="Feature_{}" desc="{}">"#,
                i + 1,
                escape_xml(&poly.layer_name)
            );
            let _ = writeln!(out, "      <CoordGeom>");
            for w in poly.points.windows(2) {
                let _ = writeln!(out, "        <Line>");
                let _ = writeln!(out, "          <Start>{:.4} {:.4} {:.4}</Start>", w[0].y, w[0].x, w[0].z);
                let _ = writeln!(out, "          <End>{:.4} {:.4} {:.4}</End>", w[1].y, w[1].x, w[1].z);
                let _ = writeln!(out, "        </Line>");
            }
            let _ = writeln!(out, "      </CoordGeom>");
            let _ = writeln!(out, "    </PlanFeature>");
        }
        let _ = writeln!(out, "  </PlanFeatures>");
    }

    let _ = writeln!(out, "</LandXML>");
    out
}

fn escape_xml(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::coding::parser::{default_coding_rules, parse_survey_coding};

    #[test]
    fn test_csv_and_landxml_exports() {
        let pt = MeasuredPointDto {
            observation_id: 1,
            project_id: 1,
            survey_id: 1,
            station_id: 1,
            point_number: "P1".into(),
            hz_rad: 0.0,
            v_rad: 1.57,
            slope_dist: 10.0,
            target_height: 1.5,
            code: "2102".into(),
            label: "Coin".into(),
            mode: "plan".into(),
            timestamp: String::new(),
            x: 1000.0,
            y: 1010.0,
            z: 100.5,
            is_reference_point: false,
        };
        let csv = generate_csv_string(
            &[],
            std::slice::from_ref(&pt),
            ";",
            &["Matricule".into(), "X".into(), "Y".into(), "Z".into()],
        );
        assert!(csv.contains("Matricule;X;Y;Z"));
        assert!(csv.contains("P1;1000.0000;1010.0000;100.5000"));

        let scene = parse_survey_coding(std::slice::from_ref(&pt), &default_coding_rules());
        let xml = generate_landxml_string("Chantier", &[pt], &scene);
        assert!(xml.contains("<LandXML"));
        assert!(xml.contains(r#"<CgPoint name="P1" code="2102">"#));
    }
}
