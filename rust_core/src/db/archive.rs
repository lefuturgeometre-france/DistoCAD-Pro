use std::collections::HashMap;
use std::path::Path;

use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};

use crate::coding::parser::CodingRuleDto;
use crate::db::models::{
    ManualEntityDto, NewObservationInput, NewProjectInput, ProjectDto, ProjectNoteDto,
    ProjectPhotoDto, StationDto, SurveyDto,
};
use crate::db::sqlite::{
    add_observation_on, create_station_on, get_project_on, setup_schema, with_conn,
};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ExportedArchiveManifest {
    pub project_name: String,
    pub sqlite_path: String,
    pub photo_paths: Vec<String>,
    pub coding_rules_json: String,
}

/// Exports a single project into a standalone SQLite database file and returns its manifest
/// (sqlite path, photo file paths, and coding rules JSON) for ZIP packaging.
pub fn export_project_bundle(
    project_id: i64,
    out_sqlite_path: &str,
) -> Result<ExportedArchiveManifest, String> {
    if Path::new(out_sqlite_path).exists() {
        let _ = std::fs::remove_file(out_sqlite_path);
    }

    with_conn(|src| {
        let project = get_project_on(src, project_id)?;

        let mut dst = Connection::open(out_sqlite_path)
            .map_err(|e| format!("Failed to create export SQLite '{out_sqlite_path}': {e}"))?;
        setup_schema(&mut dst)?;

        dst.execute(
            "INSERT INTO projects (id, name, project_type, client_name, address, notes, reference_code, created_at, updated_at, coding_profile_id)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, 0)",
            params![
                project.id,
                project.name,
                project.project_type,
                project.client_name,
                project.address,
                project.notes,
                project.reference_code,
                project.created_at,
                project.updated_at
            ],
        )
        .map_err(|e| format!("Failed to copy project: {e}"))?;

        // Copy surveys
        let mut s_stmt = src
            .prepare("SELECT id, project_id, name, mode, created_at FROM surveys WHERE project_id = ?1")
            .map_err(|e| format!("Failed to query surveys: {e}"))?;
        let surveys: Vec<SurveyDto> = s_stmt
            .query_map(params![project_id], |r| {
                Ok(SurveyDto {
                    id: r.get(0)?,
                    project_id: r.get(1)?,
                    name: r.get(2)?,
                    mode: r.get(3)?,
                    created_at: r.get(4)?,
                    point_count: 0,
                })
            })
            .map_err(|e| format!("Failed to map surveys: {e}"))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to collect surveys: {e}"))?;
        drop(s_stmt);

        for s in &surveys {
            dst.execute(
                "INSERT INTO surveys (id, project_id, name, mode, created_at) VALUES (?1, ?2, ?3, ?4, ?5)",
                params![s.id, s.project_id, s.name, s.mode, s.created_at],
            )
            .map_err(|e| format!("Failed to copy survey: {e}"))?;

            // Stations
            let mut st_stmt = src
                .prepare("SELECT id, project_id, survey_id, name, x, y, z, g0_orientation, instrument_height, is_active FROM stations WHERE survey_id = ?1")
                .map_err(|e| format!("Failed to query stations: {e}"))?;
            let stations: Vec<(StationDto, i64)> = st_stmt
                .query_map(params![s.id], |r| {
                    let act: i64 = r.get(9)?;
                    Ok((
                        StationDto {
                            id: r.get(0)?,
                            project_id: r.get(1)?,
                            survey_id: r.get(2)?,
                            name: r.get(3)?,
                            x: r.get(4)?,
                            y: r.get(5)?,
                            z: r.get(6)?,
                            g0_orientation: r.get(7)?,
                            instrument_height: r.get(8)?,
                            is_active: act != 0,
                            calc_x: r.get(4)?,
                            calc_y: r.get(5)?,
                            calc_z: r.get(6)?,
                            calc_g0_orientation: r.get(7)?,
                            is_locked: false,
                        },
                        act,
                    ))
                })
                .map_err(|e| format!("Failed to map stations: {e}"))?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| format!("Failed to collect stations: {e}"))?;
            drop(st_stmt);

            for (st, act) in stations {
                dst.execute(
                    "INSERT INTO stations (id, project_id, survey_id, name, x, y, z, g0_orientation, instrument_height, is_active)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)",
                    params![st.id, st.project_id, st.survey_id, st.name, st.x, st.y, st.z, st.g0_orientation, st.instrument_height, act],
                )
                .map_err(|e| format!("Failed to copy station: {e}"))?;
            }

            // Observations + computed_points
            let mut o_stmt = src
                .prepare(
                    "SELECT o.id, o.project_id, o.survey_id, o.station_id, o.point_number, o.hz_rad, o.v_rad, o.slope_dist,
                            o.target_height, o.code, o.label, o.mode, o.timestamp, o.is_reference_point, c.x, c.y, c.z
                     FROM observations o INNER JOIN computed_points c ON c.observation_id = o.id
                     WHERE o.survey_id = ?1",
                )
                .map_err(|e| format!("Failed to query observations: {e}"))?;
            let obs_rows: Vec<(i64, i64, i64, i64, String, f64, f64, f64, f64, String, String, String, String, i64, f64, f64, f64)> = o_stmt
                .query_map(params![s.id], |r| {
                    Ok((
                        r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?, r.get(7)?,
                        r.get(8)?, r.get(9)?, r.get(10)?, r.get(11)?, r.get(12)?, r.get(13)?, r.get(14)?, r.get(15)?, r.get(16)?,
                    ))
                })
                .map_err(|e| format!("Failed to map observations: {e}"))?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| format!("Failed to collect observations: {e}"))?;
            drop(o_stmt);

            for o in obs_rows {
                dst.execute(
                    "INSERT INTO observations (id, project_id, survey_id, station_id, point_number, hz_rad, v_rad, slope_dist, target_height, code, label, mode, timestamp, is_reference_point)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)",
                    params![o.0, o.1, o.2, o.3, o.4, o.5, o.6, o.7, o.8, o.9, o.10, o.11, o.12, o.13],
                )
                .map_err(|e| format!("Failed to copy observation: {e}"))?;
                dst.execute(
                    "INSERT INTO computed_points (observation_id, x, y, z) VALUES (?1, ?2, ?3, ?4)",
                    params![o.0, o.14, o.15, o.16],
                )
                .map_err(|e| format!("Failed to copy computed_point: {e}"))?;
            }

            // Manual entities
            let mut m_stmt = src
                .prepare("SELECT id, survey_id, entity_type, point_ids_json, layer_name, text_content, color, x, y, z, angle_deg, font_size FROM manual_entities WHERE survey_id = ?1")
                .map_err(|e| format!("Failed to query manual_entities: {e}"))?;
            let manuals: Vec<ManualEntityDto> = m_stmt
                .query_map(params![s.id], |r| {
                    Ok(ManualEntityDto {
                        id: r.get(0)?,
                        survey_id: r.get(1)?,
                        entity_type: r.get(2)?,
                        point_ids_json: r.get(3)?,
                        layer_name: r.get(4)?,
                        text_content: r.get(5)?,
                        color: r.get(6)?,
                        x: r.get(7)?,
                        y: r.get(8)?,
                        z: r.get(9)?,
                        angle_deg: r.get(10)?,
                        font_size: r.get(11)?,
                    })
                })
                .map_err(|e| format!("Failed to map manual_entities: {e}"))?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| format!("Failed to collect manual_entities: {e}"))?;
            drop(m_stmt);

            for m in manuals {
                dst.execute(
                    "INSERT INTO manual_entities (id, survey_id, entity_type, point_ids_json, layer_name, text_content, color, x, y, z, angle_deg, font_size)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)",
                    params![m.id, m.survey_id, m.entity_type, m.point_ids_json, m.layer_name, m.text_content, m.color, m.x, m.y, m.z, m.angle_deg, m.font_size],
                )
                .map_err(|e| format!("Failed to copy manual_entity: {e}"))?;
            }

            // Underlays
            let mut u_stmt = src
                .prepare("SELECT id, survey_id, name, entities_json, created_at FROM underlays WHERE survey_id = ?1")
                .map_err(|e| format!("Failed to query underlays: {e}"))?;
            let underlays: Vec<(i64, i64, String, String, String)> = u_stmt
                .query_map(params![s.id], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)))
                .map_err(|e| format!("Failed to map underlays: {e}"))?
                .collect::<Result<Vec<_>, _>>()
                .map_err(|e| format!("Failed to collect underlays: {e}"))?;
            drop(u_stmt);

            for u in underlays {
                dst.execute(
                    "INSERT INTO underlays (id, survey_id, name, entities_json, created_at) VALUES (?1, ?2, ?3, ?4, ?5)",
                    params![u.0, u.1, u.2, u.3, u.4],
                )
                .map_err(|e| format!("Failed to copy underlay: {e}"))?;
            }
        }

        // Notes
        let mut n_stmt = src
            .prepare("SELECT id, project_id, title, content, created_at FROM project_notes WHERE project_id = ?1")
            .map_err(|e| format!("Failed to query notes: {e}"))?;
        let notes: Vec<ProjectNoteDto> = n_stmt
            .query_map(params![project_id], |r| {
                Ok(ProjectNoteDto {
                    id: r.get(0)?,
                    project_id: r.get(1)?,
                    title: r.get(2)?,
                    content: r.get(3)?,
                    created_at: r.get(4)?,
                })
            })
            .map_err(|e| format!("Failed to map notes: {e}"))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to collect notes: {e}"))?;
        drop(n_stmt);

        for n in notes {
            dst.execute(
                "INSERT INTO project_notes (id, project_id, title, content, created_at) VALUES (?1, ?2, ?3, ?4, ?5)",
                params![n.id, n.project_id, n.title, n.content, n.created_at],
            )
            .map_err(|e| format!("Failed to copy note: {e}"))?;
        }

        // Photos
        let mut p_stmt = src
            .prepare("SELECT id, project_id, survey_id, file_path, caption, taken_at FROM project_photos WHERE project_id = ?1")
            .map_err(|e| format!("Failed to query photos: {e}"))?;
        let photos: Vec<ProjectPhotoDto> = p_stmt
            .query_map(params![project_id], |r| {
                Ok(ProjectPhotoDto {
                    id: r.get(0)?,
                    project_id: r.get(1)?,
                    survey_id: r.get(2)?,
                    file_path: r.get(3)?,
                    caption: r.get(4)?,
                    taken_at: r.get(5)?,
                })
            })
            .map_err(|e| format!("Failed to map photos: {e}"))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to collect photos: {e}"))?;
        drop(p_stmt);

        let mut photo_paths = Vec::new();
        for ph in photos {
            let fname = Path::new(&ph.file_path)
                .file_name()
                .and_then(|s| s.to_str())
                .unwrap_or("photo.jpg")
                .to_string();
            dst.execute(
                "INSERT INTO project_photos (id, project_id, survey_id, file_path, caption, taken_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
                params![ph.id, ph.project_id, ph.survey_id, fname, ph.caption, ph.taken_at],
            )
            .map_err(|e| format!("Failed to copy photo: {e}"))?;
            photo_paths.push(ph.file_path);
        }

        // Coding rules
        let rules_json = serde_json::to_string(&crate::db::sqlite::profile_rules_on(src, 0)?)
            .map_err(|e| format!("JSON error: {e}"))?;

        Ok(ExportedArchiveManifest {
            project_name: project.name,
            sqlite_path: out_sqlite_path.to_string(),
            photo_paths,
            coding_rules_json: rules_json,
        })
    })
}

/// Imports a project from an extracted `.distocad` SQLite file, remapping all IDs to avoid conflicts.
pub fn import_project_bundle(
    src_sqlite_path: &str,
    photos_dest_dir: &str,
) -> Result<ProjectDto, String> {
    let src = Connection::open(src_sqlite_path)
        .map_err(|e| format!("Failed to open archive SQLite '{src_sqlite_path}': {e}"))?;

    with_conn(|dst| import_project_bundle_on(&src, dst, photos_dest_dir))
}

pub(crate) fn import_project_bundle_on(
    src: &Connection,
    dst: &mut Connection,
    photos_dest_dir: &str,
) -> Result<ProjectDto, String> {
    let input: NewProjectInput = src
        .query_row(
            "SELECT name, project_type, client_name, address, notes, reference_code FROM projects LIMIT 1",
            [],
            |r| {
                Ok(NewProjectInput {
                    name: r.get(0)?,
                    project_type: r.get(1)?,
                    client_name: r.get(2)?,
                    address: r.get(3)?,
                    notes: r.get(4)?,
                    reference_code: r.get(5)?,
                })
            },
        )
        .map_err(|e| format!("Archive contains no project: {e}"))?;

    let now = chrono::Utc::now().to_rfc3339();
    dst.execute(
        "INSERT INTO projects (name, project_type, client_name, address, notes, reference_code, created_at, updated_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
        params![
            input.name,
            input.project_type,
            input.client_name,
            input.address,
            input.notes,
            input.reference_code,
            now,
            now
        ],
    )
    .map_err(|e| format!("Failed to insert imported project: {e}"))?;
    let new_project_id = dst.last_insert_rowid();

    let mut survey_map: HashMap<i64, i64> = HashMap::new();
    let mut obs_map: HashMap<i64, i64> = HashMap::new();

    let mut s_stmt = src
        .prepare("SELECT id, name, mode, created_at FROM surveys ORDER BY id")
        .map_err(|e| format!("Failed to read archive surveys: {e}"))?;
    let surveys: Vec<(i64, String, String, String)> = s_stmt
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))
        .map_err(|e| format!("Failed to map archive surveys: {e}"))?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to collect archive surveys: {e}"))?;
    drop(s_stmt);

    for (old_sid, sname, smode, screated) in surveys {
        dst.execute(
            "INSERT INTO surveys (project_id, name, mode, created_at) VALUES (?1, ?2, ?3, ?4)",
            params![new_project_id, sname, smode, screated],
        )
        .map_err(|e| format!("Failed to insert imported survey: {e}"))?;
        let new_sid = dst.last_insert_rowid();
        survey_map.insert(old_sid, new_sid);

        let mut st_map: HashMap<i64, i64> = HashMap::new();
        let mut st_stmt = src
            .prepare("SELECT id, name, x, y, z, g0_orientation, instrument_height, is_active FROM stations WHERE survey_id = ?1")
            .map_err(|e| format!("Failed to read archive stations: {e}"))?;
        let stations: Vec<(i64, String, f64, f64, f64, f64, f64, i64)> = st_stmt
            .query_map(params![old_sid], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?, r.get(7)?))
            })
            .map_err(|e| format!("Failed to map archive stations: {e}"))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to collect archive stations: {e}"))?;
        drop(st_stmt);

        for (old_stid, stname, x, y, z, g0, hi, act) in stations {
            let created_st = create_station_on(
                dst,
                new_project_id,
                new_sid,
                &stname,
                x,
                y,
                z,
                g0,
                hi,
                act != 0,
            )?;
            st_map.insert(old_stid, created_st.id);
        }

        let mut o_stmt = src
            .prepare("SELECT id, station_id, point_number, hz_rad, v_rad, slope_dist, target_height, code, label, mode, is_reference_point FROM observations WHERE survey_id = ?1 ORDER BY id")
            .map_err(|e| format!("Failed to read archive observations: {e}"))?;
        let obs_list: Vec<(i64, i64, String, f64, f64, f64, f64, String, String, String, i64)> = o_stmt
            .query_map(params![old_sid], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?, r.get(7)?, r.get(8)?, r.get(9)?, r.get(10)?))
            })
            .map_err(|e| format!("Failed to map archive observations: {e}"))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to collect archive observations: {e}"))?;
        drop(o_stmt);

        for (old_oid, old_stid, pnum, hz, v, di, ht, code, label, mode, is_ref) in obs_list {
            if let Some(&new_stid) = st_map.get(&old_stid) {
                let pt = add_observation_on(
                    dst,
                    NewObservationInput {
                        project_id: new_project_id,
                        survey_id: new_sid,
                        station_id: new_stid,
                        point_number: pnum,
                        hz_rad: hz,
                        v_rad: v,
                        slope_dist: di,
                        target_height: ht,
                        code,
                        label,
                        mode,
                    },
                )?;
                if is_ref != 0 {
                    dst.execute(
                        "UPDATE observations SET is_reference_point = 1 WHERE id = ?1",
                        params![pt.observation_id],
                    )
                    .map_err(|e| format!("Failed to set reference flag: {e}"))?;
                }
                obs_map.insert(old_oid, pt.observation_id);
            }
        }

        // Manual entities with remapped point_ids_json
        let mut m_stmt = src
            .prepare("SELECT entity_type, point_ids_json, layer_name, text_content, color, x, y, z, angle_deg, font_size FROM manual_entities WHERE survey_id = ?1")
            .map_err(|e| format!("Failed to read archive manual_entities: {e}"))?;
        let manuals: Vec<(String, String, String, String, String, f64, f64, f64, f64, f64)> = m_stmt
            .query_map(params![old_sid], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?, r.get(6)?, r.get(7)?, r.get(8)?, r.get(9)?))
            })
            .map_err(|e| format!("Failed to map archive manual_entities: {e}"))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to collect archive manual_entities: {e}"))?;
        drop(m_stmt);

        for (etype, pids_json, layer, txt, col, x, y, z, ang, fsz) in manuals {
            let old_ids: Vec<i64> = serde_json::from_str(&pids_json).unwrap_or_default();
            let new_ids: Vec<i64> = old_ids.iter().filter_map(|id| obs_map.get(id).copied()).collect();
            let new_json = serde_json::to_string(&new_ids).unwrap_or_else(|_| "[]".to_string());
            dst.execute(
                "INSERT INTO manual_entities (survey_id, entity_type, point_ids_json, layer_name, text_content, color, x, y, z, angle_deg, font_size)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
                params![new_sid, etype, new_json, layer, txt, col, x, y, z, ang, fsz],
            )
            .map_err(|e| format!("Failed to insert imported manual_entity: {e}"))?;
        }

        // Underlays
        let mut u_stmt = src
            .prepare("SELECT name, entities_json, created_at FROM underlays WHERE survey_id = ?1")
            .map_err(|e| format!("Failed to read archive underlays: {e}"))?;
        let underlays: Vec<(String, String, String)> = u_stmt
            .query_map(params![old_sid], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
            .map_err(|e| format!("Failed to map archive underlays: {e}"))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to collect archive underlays: {e}"))?;
        drop(u_stmt);

        for (uname, ujson, ucreated) in underlays {
            dst.execute(
                "INSERT INTO underlays (survey_id, name, entities_json, created_at) VALUES (?1, ?2, ?3, ?4)",
                params![new_sid, uname, ujson, ucreated],
            )
            .map_err(|e| format!("Failed to insert imported underlay: {e}"))?;
        }
    }

    // Notes
    let mut n_stmt = src
        .prepare("SELECT title, content, created_at FROM project_notes")
        .map_err(|e| format!("Failed to read archive notes: {e}"))?;
    let notes: Vec<(String, String, String)> = n_stmt
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
        .map_err(|e| format!("Failed to map archive notes: {e}"))?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to collect archive notes: {e}"))?;
    drop(n_stmt);

    for (title, content, created_at) in notes {
        dst.execute(
            "INSERT INTO project_notes (project_id, title, content, created_at) VALUES (?1, ?2, ?3, ?4)",
            params![new_project_id, title, content, created_at],
        )
        .map_err(|e| format!("Failed to insert imported note: {e}"))?;
    }

    // Photos (rewrite path to photos_dest_dir/<new_project_id>/<filename>)
    let mut p_stmt = src
        .prepare("SELECT survey_id, file_path, caption, taken_at FROM project_photos")
        .map_err(|e| format!("Failed to read archive photos: {e}"))?;
    let photos: Vec<(Option<i64>, String, String, String)> = p_stmt
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))
        .map_err(|e| format!("Failed to map archive photos: {e}"))?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to collect archive photos: {e}"))?;
    drop(p_stmt);

    for (old_sid, fname, caption, taken_at) in photos {
        let mapped_sid = old_sid.and_then(|id| survey_map.get(&id).copied());
        let dest_path = Path::new(photos_dest_dir)
            .join(new_project_id.to_string())
            .join(Path::new(&fname).file_name().unwrap_or_default())
            .to_string_lossy()
            .to_string();
        dst.execute(
            "INSERT INTO project_photos (project_id, survey_id, file_path, caption, taken_at) VALUES (?1, ?2, ?3, ?4, ?5)",
            params![new_project_id, mapped_sid, dest_path, caption, taken_at],
        )
        .map_err(|e| format!("Failed to insert imported photo: {e}"))?;
    }

    get_project_on(dst, new_project_id)
}

pub fn export_coding_rules_json() -> Result<String, String> {
    with_conn(|conn| {
        let rules = crate::db::sqlite::profile_rules_on(conn, 0)?;
        serde_json::to_string_pretty(&rules).map_err(|e| format!("JSON error: {e}"))
    })
}

pub fn import_coding_rules_json(json: &str) -> Result<u32, String> {
    let rules: Vec<CodingRuleDto> =
        serde_json::from_str(json).map_err(|e| format!("Invalid coding rules JSON: {e}"))?;
    let mut count = 0_u32;
    for r in rules {
        crate::db::sqlite::upsert_coding_rule(r)?;
        count += 1;
    }
    Ok(count)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db::sqlite::create_project_on_for_test;

    #[test]
    fn test_archive_import_remaps_ids_without_conflict() {
        let mut src = Connection::open_in_memory().unwrap();
        setup_schema(&mut src).unwrap();
        let p = create_project_on_for_test(&mut src, "Chantier Source").unwrap();

        let mut dst = Connection::open_in_memory().unwrap();
        setup_schema(&mut dst).unwrap();
        let existing = create_project_on_for_test(&mut dst, "Chantier Existant").unwrap();
        assert_eq!(existing.id, 1);

        let imported = import_project_bundle_on(&src, &mut dst, "/tmp/photos").unwrap();
        assert_ne!(imported.id, p.id);
        assert_eq!(imported.name, "Chantier Source");
        assert_eq!(imported.survey_count, 1);
    }
}
