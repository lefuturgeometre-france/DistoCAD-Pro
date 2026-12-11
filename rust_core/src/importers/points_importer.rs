use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ImportedPointDto {
    pub point_number: String,
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub code: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PointColumnMap {
    pub matricule: i32,
    pub x: i32,
    pub y: i32,
    pub z: i32,
    pub code: i32,
}

pub fn split_rows(text: &str, separator: &str) -> Vec<Vec<String>> {
    let sep = if separator.is_empty() { ";" } else { separator };
    text.lines()
        .map(|l| l.trim_end_matches('\r'))
        .filter(|l| !l.trim().is_empty())
        .map(|l| l.split(sep).map(|c| c.trim().to_string()).collect())
        .collect()
}

fn parse_f(s: &str) -> Option<f64> {
    s.trim().replace(',', ".").parse::<f64>().ok()
}

pub fn parse_points_text(
    text: &str,
    separator: &str,
    has_header: bool,
    map: &PointColumnMap,
) -> Result<Vec<ImportedPointDto>, String> {
    if map.x < 0 || map.y < 0 {
        return Err("Les colonnes X et Y doivent être associées.".to_string());
    }
    let rows = split_rows(text, separator);
    let mut out = Vec::new();
    for (i, row) in rows.iter().enumerate() {
        if has_header && i == 0 {
            continue;
        }
        let cell = |idx: i32| -> Option<&String> {
            if idx < 0 {
                None
            } else {
                row.get(idx as usize)
            }
        };
        let (Some(xs), Some(ys)) = (cell(map.x), cell(map.y)) else {
            continue;
        };
        let (Some(x), Some(y)) = (parse_f(xs), parse_f(ys)) else {
            continue;
        };
        let z = cell(map.z).and_then(|s| parse_f(s)).unwrap_or(0.0);
        let number = cell(map.matricule)
            .cloned()
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| format!("I{}", out.len() + 1));
        let code = cell(map.code).cloned().unwrap_or_default();
        out.push(ImportedPointDto {
            point_number: number,
            x,
            y,
            z,
            code,
        });
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_points_with_header_and_decimal_comma() {
        let text = "Matricule;X;Y;Z;Code\nREP_01;1000,500;2000.250;99,9;2102\nREP_02;1010;2005;100;\nbad;abc;1;1;\n";
        let map = PointColumnMap { matricule: 0, x: 1, y: 2, z: 3, code: 4 };
        let pts = parse_points_text(text, ";", true, &map).unwrap();
        assert_eq!(pts.len(), 2);
        assert_eq!(pts[0].point_number, "REP_01");
        assert!((pts[0].x - 1000.5).abs() < 1e-9);
        assert!((pts[0].z - 99.9).abs() < 1e-9);
        assert_eq!(pts[0].code, "2102");
    }
}
