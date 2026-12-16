use std::path::{Path, PathBuf};
use std::process::Command;

use crate::exporters::dxf_exporter::validate_dxf_string;

#[derive(Debug, Clone)]
pub struct DwgConversionResult {
    pub output_path: String,
    pub engine_used: String,
    pub file_size_bytes: u64,
    pub header_version: String,
}

fn map_libredwg_version(version: &str) -> &'static str {
    let up = version.trim().to_uppercase();
    if up.contains("2000") || up == "R2000" || up == "AC1015" {
        "r2000"
    } else if up.contains("2004") || up == "R2004" || up == "AC1018" {
        "r2004"
    } else if up.contains("2007") || up == "R2007" || up == "AC1021" {
        "r2007"
    } else if up.contains("2010") || up == "R2010" || up == "AC1024" {
        "r2010"
    } else if up.contains("2013") || up == "R2013" || up == "AC1027" {
        "r2013"
    } else {
        "r2018"
    }
}

pub fn find_libredwg_dxf2dwg() -> Option<PathBuf> {
    let exe_name = if cfg!(windows) { "dxf2dwg.exe" } else { "dxf2dwg" };

    if let Ok(cur_exe) = std::env::current_exe() {
        if let Some(dir) = cur_exe.parent() {
            let candidates = [
                dir.join("libredwg").join(exe_name),
                dir.join(exe_name),
            ];
            for c in candidates {
                if c.is_file() {
                    return Some(c);
                }
            }
        }
    }

    if let Ok(cwd) = std::env::current_dir() {
        let candidates = [
            cwd.join("packaging/windows/bin/libredwg").join(exe_name),
            cwd.join("../packaging/windows/bin/libredwg").join(exe_name),
            cwd.join("libredwg").join(exe_name),
        ];
        for c in candidates {
            if c.is_file() {
                return Some(c);
            }
        }
    }

    // Check PATH
    if let Ok(path_var) = std::env::var("PATH") {
        for dir in std::env::split_paths(&path_var) {
            let c = dir.join(exe_name);
            if c.is_file() {
                return Some(c);
            }
        }
    }

    None
}

pub fn dwg_converter_status() -> String {
    match find_libredwg_dxf2dwg() {
        Some(p) => format!("LibreDWG intégré prêt ({})", p.display()),
        None => "LibreDWG intégré introuvable (utilisez ODA File Converter en secours)".to_string(),
    }
}

pub fn convert_dxf_to_dwg(
    dxf_path: &str,
    dwg_path: &str,
    dwg_version: &str,
    oda_override_path: Option<&str>,
) -> Result<DwgConversionResult, String> {
    let dxf = Path::new(dxf_path);
    if !dxf.is_file() {
        return Err(format!("Fichier DXF source introuvable : {dxf_path}"));
    }
    let dxf_content = std::fs::read_to_string(dxf)
        .map_err(|e| format!("Impossible de lire le DXF source '{dxf_path}': {e}"))?;
    validate_dxf_string(&dxf_content)?;

    if let Some(parent) = Path::new(dwg_path).parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("Impossible de créer le dossier de sortie DWG : {e}"))?;
        }
    }

    let engine_used: String;

    if let Some(oda) = oda_override_path.map(str::trim).filter(|s| !s.is_empty()) {
        let oda_path = Path::new(oda);
        if !oda_path.is_file() {
            return Err(format!("ODA File Converter introuvable à '{oda}'"));
        }
        let temp_in = std::env::temp_dir().join(format!(
            "distocad_oda_in_{}",
            std::process::id()
        ));
        std::fs::create_dir_all(&temp_in)
            .map_err(|e| format!("Erreur création dossier temporaire ODA : {e}"))?;
        let dxf_name = Path::new(dwg_path)
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("export");
        let staged_dxf = temp_in.join(format!("{dxf_name}.dxf"));
        std::fs::copy(dxf, &staged_dxf)
            .map_err(|e| format!("Erreur copie DXF vers ODA : {e}"))?;

        let out_dir = Path::new(dwg_path)
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
            .unwrap_or_else(|| Path::new("."));

        let output = Command::new(oda_path)
            .arg(&temp_in)
            .arg(out_dir)
            .arg(dwg_version)
            .arg("DWG")
            .arg("0")
            .arg("1")
            .output()
            .map_err(|e| format!("Échec exécution ODA File Converter : {e}"))?;

        let _ = std::fs::remove_dir_all(&temp_in);
        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            return Err(format!("Erreur ODA ({}) : {stderr}", output.status));
        }
        engine_used = "ODA File Converter".to_string();
    } else {
        let dxf2dwg = find_libredwg_dxf2dwg().ok_or_else(|| {
            "Convertisseur LibreDWG (dxf2dwg) introuvable dans les binaires de l'application."
                .to_string()
        })?;
        let ver_flag = map_libredwg_version(dwg_version);
        let output = Command::new(&dxf2dwg)
            .arg("-y")
            .arg("--as")
            .arg(ver_flag)
            .arg("-o")
            .arg(dwg_path)
            .arg(dxf_path)
            .output()
            .map_err(|e| format!("Échec exécution LibreDWG : {e}"))?;

        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            let stdout = String::from_utf8_lossy(&output.stdout);
            return Err(format!(
                "Erreur LibreDWG ({}) : {stderr} {stdout}",
                output.status
            ));
        }
        engine_used = format!("LibreDWG ({ver_flag})");
    }

    let bytes = std::fs::read(dwg_path)
        .map_err(|e| format!("Le fichier DWG '{dwg_path}' n'a pas été généré : {e}"))?;
    if bytes.len() < 16 {
        return Err(format!(
            "Le fichier DWG généré '{dwg_path}' est vide ou invalide ({} octets).",
            bytes.len()
        ));
    }

    let header = String::from_utf8_lossy(&bytes[0..6]).to_string();
    if !header.starts_with("AC10") {
        return Err(format!(
            "En-tête DWG invalide ('{header}') dans '{dwg_path}'."
        ));
    }

    Ok(DwgConversionResult {
        output_path: dwg_path.to_string(),
        engine_used,
        file_size_bytes: bytes.len() as u64,
        header_version: header,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::coding::parse_survey_coding;
    use crate::coding::parser::default_coding_rules;
    use crate::db::models::{MeasuredPointDto, StationDto};
    use crate::exporters::dxf_exporter::generate_dxf_string;

    #[test]
    fn test_dxf_to_dwg_integration() {
        if find_libredwg_dxf2dwg().is_none() {
            // Only skip if running on a CI environment without staged LibreDWG binary
            return;
        }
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
                is_reference_point: false,
                timestamp: "2026-01-01T00:00:00Z".to_string(),
                x: 1000.0,
                y: 1005.0,
                z: 100.0,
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
                is_reference_point: false,
                timestamp: "2026-01-01T00:00:00Z".to_string(),
                x: 1005.0,
                y: 1005.0,
                z: 100.0,
            },
        ];
        let rules = default_coding_rules();
        let scene = parse_survey_coding(&pts, &rules);
        let dxf = generate_dxf_string(&[station], &pts, &[], &scene, "PLAN", 3, None);

        let dir = std::env::temp_dir().join("distocad_dwg_test");
        std::fs::create_dir_all(&dir).unwrap();
        let dxf_path = dir.join("test_scene.dxf");
        let dwg_path = dir.join("test_scene.dwg");
        std::fs::write(&dxf_path, dxf).unwrap();

        let res = convert_dxf_to_dwg(
            dxf_path.to_str().unwrap(),
            dwg_path.to_str().unwrap(),
            "ACAD2018",
            None,
        )
        .expect("LibreDWG conversion should succeed");

        assert!(res.file_size_bytes > 100);
        assert!(res.header_version.starts_with("AC10"));
        let _ = std::fs::remove_dir_all(&dir);
    }
}
