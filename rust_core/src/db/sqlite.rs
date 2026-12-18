use std::collections::HashSet;
use std::path::Path;
use std::sync::{Mutex, OnceLock};

use chrono::Utc;
use rusqlite::{params, Connection};

use crate::coding::parser::{default_coding_rules, CodingRuleDto};
use crate::db::models::{
    CodingProfileDto, ManualEntityDto, MeasuredPointDto, NewObservationInput, NewProjectInput,
    ProjectDto, ProjectNoteDto, ProjectPhotoDto, StationDto, SurveyDto, UnderlayDto,
};
use crate::importers::dxf_importer::DxfEntityDto;
use crate::importers::points_importer::ImportedPointDto;
use crate::math::{polar_to_cartesian, PolarObservation, StationCoords};

static DB_CONN: OnceLock<Mutex<Option<Connection>>> = OnceLock::new();

fn conn_mutex() -> &'static Mutex<Option<Connection>> {
    DB_CONN.get_or_init(|| Mutex::new(None))
}

pub(crate) fn with_conn<F, R>(f: F) -> Result<R, String>
where
    F: FnOnce(&mut Connection) -> Result<R, String>,
{
    let mut guard = conn_mutex()
        .lock()
        .map_err(|e| format!("Database mutex poisoned: {e}"))?;
    let conn = guard
        .as_mut()
        .ok_or_else(|| "Database not initialized. Call init_database first.".to_string())?;
    f(conn)
}

pub fn init_database(db_path: &str) -> Result<(), String> {
    if db_path != ":memory:" {
        if let Some(parent) = Path::new(db_path).parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)
                    .map_err(|e| format!("Failed to create db directory: {e}"))?;
            }
        }
    }

    let mut conn =
        Connection::open(db_path).map_err(|e| format!("Failed to open SQLite db: {e}"))?;
    if db_path != ":memory:" {
        conn.execute_batch("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;")
            .map_err(|e| format!("Failed to enable WAL mode: {e}"))?;
    }
    setup_schema(&mut conn)?;
    if db_path != ":memory:" {
        let _ = create_rolling_backup_on(&conn, db_path, 5);
    }

    let mut guard = conn_mutex()
        .lock()
        .map_err(|e| format!("Database mutex poisoned: {e}"))?;
    *guard = Some(conn);
    Ok(())
}

fn table_columns(conn: &Connection, table: &str) -> Result<HashSet<String>, String> {
    let mut stmt = conn
        .prepare(&format!("PRAGMA table_info({table})"))
        .map_err(|e| format!("Failed to inspect table {table}: {e}"))?;
    let cols = stmt
        .query_map([], |row| row.get::<_, String>(1))
        .map_err(|e| format!("Failed to read columns of {table}: {e}"))?
        .collect::<Result<HashSet<_>, _>>()
        .map_err(|e| format!("Failed to collect columns of {table}: {e}"))?;
    Ok(cols)
}

fn ensure_column(
    conn: &Connection,
    table: &str,
    cols: &HashSet<String>,
    col_name: &str,
    alter_sql: &str,
) -> Result<(), String> {
    if !cols.contains(col_name) {
        conn.execute(alter_sql, [])
            .map_err(|e| format!("Failed to add {col_name} to {table}: {e}"))?;
    }
    Ok(())
}

pub(crate) fn setup_schema(conn: &mut Connection) -> Result<(), String> {
    conn.execute_batch(
        "
        PRAGMA foreign_keys = ON;

        CREATE TABLE IF NOT EXISTS projects (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            project_type TEXT NOT NULL DEFAULT 'COMPLET',
            client_name TEXT NOT NULL DEFAULT '',
            address TEXT NOT NULL DEFAULT '',
            notes TEXT NOT NULL DEFAULT '',
            reference_code TEXT NOT NULL DEFAULT '',
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS surveys (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            mode TEXT NOT NULL DEFAULT 'PLAN',
            created_at TEXT NOT NULL,
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS stations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL,
            survey_id INTEGER NOT NULL DEFAULT 0,
            name TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            z REAL NOT NULL,
            g0_orientation REAL NOT NULL DEFAULT 0.0,
            instrument_height REAL NOT NULL DEFAULT 1.50,
            is_active INTEGER NOT NULL DEFAULT 0,
            calc_x REAL NOT NULL DEFAULT 0.0,
            calc_y REAL NOT NULL DEFAULT 0.0,
            calc_z REAL NOT NULL DEFAULT 0.0,
            calc_g0_orientation REAL NOT NULL DEFAULT 0.0,
            is_locked INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS observations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL,
            survey_id INTEGER NOT NULL DEFAULT 0,
            station_id INTEGER NOT NULL,
            point_number TEXT NOT NULL,
            hz_rad REAL NOT NULL,
            v_rad REAL NOT NULL,
            slope_dist REAL NOT NULL,
            target_height REAL NOT NULL DEFAULT 0.0,
            code TEXT NOT NULL DEFAULT '',
            label TEXT NOT NULL DEFAULT '',
            mode TEXT NOT NULL DEFAULT 'plan',
            timestamp TEXT NOT NULL,
            is_reference_point INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE,
            FOREIGN KEY (station_id) REFERENCES stations(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS computed_points (
            observation_id INTEGER PRIMARY KEY,
            x REAL NOT NULL,
            y REAL NOT NULL,
            z REAL NOT NULL,
            FOREIGN KEY (observation_id) REFERENCES observations(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS project_photos (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL,
            survey_id INTEGER,
            file_path TEXT NOT NULL,
            caption TEXT NOT NULL DEFAULT '',
            taken_at TEXT NOT NULL,
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE,
            FOREIGN KEY (survey_id) REFERENCES surveys(id) ON DELETE SET NULL
        );

        CREATE TABLE IF NOT EXISTS project_notes (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL,
            title TEXT NOT NULL,
            content TEXT NOT NULL DEFAULT '',
            created_at TEXT NOT NULL,
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS coding_rules (
            code TEXT PRIMARY KEY,
            numeric_code TEXT NOT NULL DEFAULT '',
            layer_name TEXT NOT NULL,
            color_hex TEXT NOT NULL,
            symbol_type TEXT NOT NULL DEFAULT 'none',
            default_size REAL NOT NULL DEFAULT 0.5,
            description TEXT NOT NULL DEFAULT '',
            line_type TEXT NOT NULL DEFAULT 'CONTINUOUS'
        );

        CREATE TABLE IF NOT EXISTS coding_profiles (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            rules_json TEXT NOT NULL DEFAULT '[]'
        );

        CREATE TABLE IF NOT EXISTS underlays (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            survey_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            entities_json TEXT NOT NULL DEFAULT '[]',
            created_at TEXT NOT NULL,
            FOREIGN KEY (survey_id) REFERENCES surveys(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS manual_entities (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            survey_id INTEGER NOT NULL,
            entity_type TEXT NOT NULL,
            point_ids_json TEXT NOT NULL DEFAULT '[]',
            layer_name TEXT NOT NULL DEFAULT 'MANUEL',
            text_content TEXT NOT NULL DEFAULT '',
            color TEXT NOT NULL DEFAULT '#FFB300',
            x REAL NOT NULL DEFAULT 0.0,
            y REAL NOT NULL DEFAULT 0.0,
            z REAL NOT NULL DEFAULT 0.0,
            angle_deg REAL NOT NULL DEFAULT 0.0,
            font_size REAL NOT NULL DEFAULT 12.0,
            FOREIGN KEY (survey_id) REFERENCES surveys(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS app_settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS station_reports (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            survey_id INTEGER NOT NULL,
            station_id INTEGER NOT NULL,
            station_type TEXT NOT NULL DEFAULT 'INITIALE',
            rms_xy_mm REAL NOT NULL DEFAULT 0.0,
            rms_z_mm REAL NOT NULL DEFAULT 0.0,
            max_dxy_mm REAL NOT NULL DEFAULT 0.0,
            scale_factor REAL NOT NULL DEFAULT 1.0,
            delta_g0_deg REAL NOT NULL DEFAULT 0.0,
            control_dist_diff_mm REAL NOT NULL DEFAULT 0.0,
            residuals_json TEXT NOT NULL DEFAULT '[]',
            created_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS facades (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            survey_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            origin_x REAL NOT NULL,
            origin_y REAL NOT NULL,
            origin_z REAL NOT NULL DEFAULT 0.0,
            axis_u_x REAL NOT NULL,
            axis_u_y REAL NOT NULL,
            thickness_tolerance REAL NOT NULL DEFAULT 1.5,
            created_at TEXT NOT NULL,
            FOREIGN KEY (survey_id) REFERENCES surveys(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS smart_rooms (
            id TEXT PRIMARY KEY,
            survey_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            json_data TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (survey_id) REFERENCES surveys(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS photo_annotations (
            photo_id INTEGER PRIMARY KEY,
            json_data TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (photo_id) REFERENCES project_photos(id) ON DELETE CASCADE
        );
        ",
    )
    .map_err(|e| format!("Failed to initialize SQLite schema: {e}"))?;

    migrate_existing_schema(conn)?;
    seed_coding_rules(conn)
}

fn insert_rule(conn: &Connection, r: &CodingRuleDto) -> Result<(), String> {
    conn.execute(
        "INSERT OR REPLACE INTO coding_rules (code, numeric_code, layer_name, color_hex, symbol_type, default_size, description, line_type)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
        params![
            r.code.trim().to_uppercase(),
            r.numeric_code.trim(),
            r.layer_name.trim(),
            r.color_hex.trim(),
            r.symbol_type.trim(),
            r.default_size,
            r.description.trim(),
            r.line_type.trim()
        ],
    )
    .map_err(|e| format!("Failed to write coding rule {}: {e}", r.code))?;
    Ok(())
}

fn seed_coding_rules(conn: &Connection) -> Result<(), String> {
    let count: i64 = conn
        .query_row("SELECT COUNT(*) FROM coding_rules", [], |row| row.get(0))
        .map_err(|e| format!("Failed to count coding_rules: {e}"))?;
    if count == 0 {
        for r in default_coding_rules() {
            insert_rule(conn, &r)?;
        }
    } else {
        for r in default_coding_rules() {
            conn.execute(
                "UPDATE coding_rules SET numeric_code = ?1 WHERE code = ?2 AND numeric_code = ''",
                params![r.numeric_code, r.code],
            )
            .map_err(|e| format!("Failed to update numeric_code {}: {e}", r.code))?;
        }
    }

    let profiles: i64 = conn
        .query_row("SELECT COUNT(*) FROM coding_profiles", [], |row| row.get(0))
        .map_err(|e| format!("Failed to count coding_profiles: {e}"))?;
    if profiles == 0 {
        let all = default_coding_rules();
        let presets: [(&str, &[char]); 3] = [
            ("VRD / Voirie", &['0', '1', '3']),
            ("Architecture / Bâtiment", &['0', '2']),
            ("Réseaux", &['0', '4']),
        ];
        for (name, firsts) in presets {
            let rules: Vec<&CodingRuleDto> = all
                .iter()
                .filter(|r| r.numeric_code.chars().next().map(|c| firsts.contains(&c)).unwrap_or(false))
                .collect();
            let json = serde_json::to_string(&rules).map_err(|e| format!("JSON error: {e}"))?;
            conn.execute(
                "INSERT INTO coding_profiles (name, rules_json) VALUES (?1, ?2)",
                params![name, json],
            )
            .map_err(|e| format!("Failed to seed coding profile {name}: {e}"))?;
        }
    }
    Ok(())
}

pub fn list_coding_rules() -> Result<Vec<CodingRuleDto>, String> {
    with_conn(|conn| read_default_rules(conn))
}

pub fn upsert_coding_rule(rule: CodingRuleDto) -> Result<(), String> {
    with_conn(|conn| insert_rule(conn, &rule))
}

fn migrate_existing_schema(conn: &mut Connection) -> Result<(), String> {
    let p_cols = table_columns(conn, "projects")?;
    ensure_column(
        conn,
        "projects",
        &p_cols,
        "project_type",
        "ALTER TABLE projects ADD COLUMN project_type TEXT NOT NULL DEFAULT 'COMPLET'",
    )?;
    ensure_column(
        conn,
        "projects",
        &p_cols,
        "client_name",
        "ALTER TABLE projects ADD COLUMN client_name TEXT NOT NULL DEFAULT ''",
    )?;
    ensure_column(
        conn,
        "projects",
        &p_cols,
        "address",
        "ALTER TABLE projects ADD COLUMN address TEXT NOT NULL DEFAULT ''",
    )?;
    ensure_column(
        conn,
        "projects",
        &p_cols,
        "notes",
        "ALTER TABLE projects ADD COLUMN notes TEXT NOT NULL DEFAULT ''",
    )?;
    ensure_column(
        conn,
        "projects",
        &p_cols,
        "reference_code",
        "ALTER TABLE projects ADD COLUMN reference_code TEXT NOT NULL DEFAULT ''",
    )?;

    ensure_column(
        conn,
        "projects",
        &p_cols,
        "coding_profile_id",
        "ALTER TABLE projects ADD COLUMN coding_profile_id INTEGER NOT NULL DEFAULT 0",
    )?;

    let s_cols = table_columns(conn, "stations")?;
    ensure_column(
        conn,
        "stations",
        &s_cols,
        "survey_id",
        "ALTER TABLE stations ADD COLUMN survey_id INTEGER NOT NULL DEFAULT 0",
    )?;

    let o_cols = table_columns(conn, "observations")?;
    ensure_column(
        conn,
        "observations",
        &o_cols,
        "survey_id",
        "ALTER TABLE observations ADD COLUMN survey_id INTEGER NOT NULL DEFAULT 0",
    )?;
    ensure_column(
        conn,
        "observations",
        &o_cols,
        "is_reference_point",
        "ALTER TABLE observations ADD COLUMN is_reference_point INTEGER NOT NULL DEFAULT 0",
    )?;

    let cr_cols = table_columns(conn, "coding_rules")?;
    ensure_column(
        conn,
        "coding_rules",
        &cr_cols,
        "numeric_code",
        "ALTER TABLE coding_rules ADD COLUMN numeric_code TEXT NOT NULL DEFAULT ''",
    )?;
    ensure_column(
        conn,
        "coding_rules",
        &cr_cols,
        "line_type",
        "ALTER TABLE coding_rules ADD COLUMN line_type TEXT NOT NULL DEFAULT 'CONTINUOUS'",
    )?;

    let st_cols = table_columns(conn, "stations")?;
    ensure_column(
        conn,
        "stations",
        &st_cols,
        "calc_x",
        "ALTER TABLE stations ADD COLUMN calc_x REAL NOT NULL DEFAULT 0.0",
    )?;
    ensure_column(
        conn,
        "stations",
        &st_cols,
        "calc_y",
        "ALTER TABLE stations ADD COLUMN calc_y REAL NOT NULL DEFAULT 0.0",
    )?;
    ensure_column(
        conn,
        "stations",
        &st_cols,
        "calc_z",
        "ALTER TABLE stations ADD COLUMN calc_z REAL NOT NULL DEFAULT 0.0",
    )?;
    ensure_column(
        conn,
        "stations",
        &st_cols,
        "calc_g0_orientation",
        "ALTER TABLE stations ADD COLUMN calc_g0_orientation REAL NOT NULL DEFAULT 0.0",
    )?;
    ensure_column(
        conn,
        "stations",
        &st_cols,
        "is_locked",
        "ALTER TABLE stations ADD COLUMN is_locked INTEGER NOT NULL DEFAULT 0",
    )?;
    // Backfill calc_* for legacy stations where calc_x/y/z were added as 0.0
    if !st_cols.iter().any(|c| c == "calc_x") {
        let _ = conn.execute(
            "UPDATE stations SET calc_x = x, calc_y = y, calc_z = z, calc_g0_orientation = g0_orientation",
            [],
        );
    }

    let me_cols = table_columns(conn, "manual_entities")?;
    ensure_column(
        conn,
        "manual_entities",
        &me_cols,
        "angle_deg",
        "ALTER TABLE manual_entities ADD COLUMN angle_deg REAL NOT NULL DEFAULT 0.0",
    )?;
    ensure_column(
        conn,
        "manual_entities",
        &me_cols,
        "font_size",
        "ALTER TABLE manual_entities ADD COLUMN font_size REAL NOT NULL DEFAULT 12.0",
    )?;

    // Backfill default surveys for any legacy projects that lack surveys
    let mut stmt = conn
        .prepare("SELECT id FROM projects WHERE id NOT IN (SELECT DISTINCT project_id FROM surveys)")
        .map_err(|e| format!("Failed to query legacy projects: {e}"))?;
    let legacy_project_ids: Vec<i64> = stmt
        .query_map([], |row| row.get(0))
        .map_err(|e| format!("Failed to read legacy project ids: {e}"))?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to collect legacy project ids: {e}"))?;
    drop(stmt);

    let now = Utc::now().to_rfc3339();
    for pid in legacy_project_ids {
        conn.execute(
            "INSERT INTO surveys (project_id, name, mode, created_at) VALUES (?1, 'Plan principal', 'PLAN', ?2)",
            params![pid, now],
        )
        .map_err(|e| format!("Failed to create default survey during migration: {e}"))?;
        let sid = conn.last_insert_rowid();
        conn.execute(
            "UPDATE stations SET survey_id = ?1 WHERE project_id = ?2 AND survey_id = 0",
            params![sid, pid],
        )
        .map_err(|e| format!("Failed to backfill station survey_id: {e}"))?;
        conn.execute(
            "UPDATE observations SET survey_id = ?1 WHERE project_id = ?2 AND survey_id = 0",
            params![sid, pid],
        )
        .map_err(|e| format!("Failed to backfill observation survey_id: {e}"))?;
    }

    Ok(())
}

fn default_survey_mode(project_type: &str) -> &'static str {
    match project_type {
        "FACADE" => "FACADE",
        "RELEVE_3D" => "3D",
        _ => "PLAN",
    }
}

pub fn create_project(input: NewProjectInput) -> Result<ProjectDto, String> {
    with_conn(|conn| create_project_on(conn, input))
}

fn create_project_on(conn: &mut Connection, input: NewProjectInput) -> Result<ProjectDto, String> {
    let now = Utc::now().to_rfc3339();
    let ptype = if input.project_type.trim().is_empty() {
        "COMPLET".to_string()
    } else {
        input.project_type.trim().to_string()
    };

    conn.execute(
        "INSERT INTO projects (name, project_type, client_name, address, notes, reference_code, created_at, updated_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
        params![
            input.name.trim(),
            ptype,
            input.client_name.trim(),
            input.address.trim(),
            input.notes.trim(),
            input.reference_code.trim(),
            now,
            now
        ],
    )
    .map_err(|e| format!("Failed to insert project: {e}"))?;
    let project_id = conn.last_insert_rowid();

    let mode = default_survey_mode(&ptype);
    create_survey_on(conn, project_id, "Relevé 1", mode)?;

    get_project_on(conn, project_id)
}

pub(crate) fn get_project_on(conn: &Connection, project_id: i64) -> Result<ProjectDto, String> {
    conn.query_row(
        "SELECT p.id, p.name, p.project_type, p.client_name, p.address, p.notes, p.reference_code,
                p.created_at, p.updated_at,
                (SELECT COUNT(*) FROM surveys s WHERE s.project_id = p.id),
                (SELECT COUNT(*) FROM project_photos ph WHERE ph.project_id = p.id),
                (SELECT COUNT(*) FROM observations o WHERE o.project_id = p.id)
         FROM projects p WHERE p.id = ?1",
        params![project_id],
        |row| {
            Ok(ProjectDto {
                id: row.get(0)?,
                name: row.get(1)?,
                project_type: row.get(2)?,
                client_name: row.get(3)?,
                address: row.get(4)?,
                notes: row.get(5)?,
                reference_code: row.get(6)?,
                created_at: row.get(7)?,
                updated_at: row.get(8)?,
                survey_count: row.get(9)?,
                photo_count: row.get(10)?,
                point_count: row.get(11)?,
            })
        },
    )
    .map_err(|e| format!("Project {project_id} not found: {e}"))
}

pub fn list_projects() -> Result<Vec<ProjectDto>, String> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT p.id, p.name, p.project_type, p.client_name, p.address, p.notes, p.reference_code,
                        p.created_at, p.updated_at,
                        (SELECT COUNT(*) FROM surveys s WHERE s.project_id = p.id),
                        (SELECT COUNT(*) FROM project_photos ph WHERE ph.project_id = p.id),
                        (SELECT COUNT(*) FROM observations o WHERE o.project_id = p.id)
                 FROM projects p ORDER BY p.updated_at DESC, p.id DESC",
            )
            .map_err(|e| format!("Failed to prepare list_projects: {e}"))?;
        let rows = stmt
            .query_map([], |row| {
                Ok(ProjectDto {
                    id: row.get(0)?,
                    name: row.get(1)?,
                    project_type: row.get(2)?,
                    client_name: row.get(3)?,
                    address: row.get(4)?,
                    notes: row.get(5)?,
                    reference_code: row.get(6)?,
                    created_at: row.get(7)?,
                    updated_at: row.get(8)?,
                    survey_count: row.get(9)?,
                    photo_count: row.get(10)?,
                    point_count: row.get(11)?,
                })
            })
            .map_err(|e| format!("Failed to query projects: {e}"))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to read project row: {e}"))
    })
}

pub fn update_project_info(
    project_id: i64,
    name: &str,
    project_type: &str,
    client_name: &str,
    address: &str,
    notes: &str,
    reference_code: &str,
) -> Result<ProjectDto, String> {
    with_conn(|conn| {
        let now = Utc::now().to_rfc3339();
        conn.execute(
            "UPDATE projects
             SET name = ?1, project_type = ?2, client_name = ?3, address = ?4,
                 notes = ?5, reference_code = ?6, updated_at = ?7
             WHERE id = ?8",
            params![
                name.trim(),
                project_type.trim(),
                client_name.trim(),
                address.trim(),
                notes.trim(),
                reference_code.trim(),
                now,
                project_id
            ],
        )
        .map_err(|e| format!("Failed to update project {project_id}: {e}"))?;
        get_project_on(conn, project_id)
    })
}

pub fn duplicate_project(project_id: i64, new_name: &str) -> Result<ProjectDto, String> {
    with_conn(|conn| {
        let src = get_project_on(conn, project_id)?;
        let now = Utc::now().to_rfc3339();
        let target_name = if new_name.trim().is_empty() {
            format!("{} (copie)", src.name)
        } else {
            new_name.trim().to_string()
        };

        conn.execute(
            "INSERT INTO projects (name, project_type, client_name, address, notes, reference_code, created_at, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
            params![
                target_name,
                src.project_type,
                src.client_name,
                src.address,
                src.notes,
                src.reference_code,
                now,
                now
            ],
        )
        .map_err(|e| format!("Failed to duplicate project: {e}"))?;
        let new_project_id = conn.last_insert_rowid();

        let surveys = list_surveys_on(conn, project_id)?;
        for s in surveys {
            conn.execute(
                "INSERT INTO surveys (project_id, name, mode, created_at) VALUES (?1, ?2, ?3, ?4)",
                params![new_project_id, s.name, s.mode, now],
            )
            .map_err(|e| format!("Failed to duplicate survey: {e}"))?;
            let new_survey_id = conn.last_insert_rowid();

            let stations = list_survey_stations_on(conn, s.id)?;
            let mut station_id_map = std::collections::HashMap::new();
            for st in stations {
                let new_st = create_station_on(
                    conn,
                    new_project_id,
                    new_survey_id,
                    &st.name,
                    st.x,
                    st.y,
                    st.z,
                    st.g0_orientation,
                    st.instrument_height,
                    st.is_active,
                )?;
                station_id_map.insert(st.id, new_st.id);
            }

            let points = list_survey_points_on(conn, s.id)?;
            for pt in points {
                if let Some(&new_st_id) = station_id_map.get(&pt.station_id) {
                    add_observation_on(
                        conn,
                        NewObservationInput {
                            project_id: new_project_id,
                            survey_id: new_survey_id,
                            station_id: new_st_id,
                            point_number: pt.point_number,
                            hz_rad: pt.hz_rad,
                            v_rad: pt.v_rad,
                            slope_dist: pt.slope_dist,
                            target_height: pt.target_height,
                            code: pt.code,
                            label: pt.label,
                            mode: pt.mode,
                        },
                    )?;
                }
            }
        }

        let notes = list_project_notes_on(conn, project_id)?;
        for n in notes {
            conn.execute(
                "INSERT INTO project_notes (project_id, title, content, created_at) VALUES (?1, ?2, ?3, ?4)",
                params![new_project_id, n.title, n.content, now],
            )
            .map_err(|e| format!("Failed to duplicate project note: {e}"))?;
        }

        get_project_on(conn, new_project_id)
    })
}

pub fn delete_project(project_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute("DELETE FROM projects WHERE id = ?1", params![project_id])
            .map_err(|e| format!("Failed to delete project {project_id}: {e}"))?;
        Ok(())
    })
}

pub fn create_survey(project_id: i64, name: &str, mode: &str) -> Result<SurveyDto, String> {
    with_conn(|conn| create_survey_on(conn, project_id, name, mode))
}

fn create_survey_on(
    conn: &mut Connection,
    project_id: i64,
    name: &str,
    mode: &str,
) -> Result<SurveyDto, String> {
    let now = Utc::now().to_rfc3339();
    let normalized_mode = if mode.trim().is_empty() {
        "PLAN"
    } else {
        mode.trim()
    };

    conn.execute(
        "INSERT INTO surveys (project_id, name, mode, created_at) VALUES (?1, ?2, ?3, ?4)",
        params![project_id, name.trim(), normalized_mode, now],
    )
    .map_err(|e| format!("Failed to insert survey: {e}"))?;
    let survey_id = conn.last_insert_rowid();

    create_station_on(
        conn,
        project_id,
        survey_id,
        "S1",
        1000.0,
        1000.0,
        100.0,
        0.0,
        1.50,
        true,
    )?;

    Ok(SurveyDto {
        id: survey_id,
        project_id,
        name: name.trim().to_string(),
        mode: normalized_mode.to_string(),
        created_at: now,
        point_count: 0,
    })
}

pub fn list_surveys(project_id: i64) -> Result<Vec<SurveyDto>, String> {
    with_conn(|conn| list_surveys_on(conn, project_id))
}

fn list_surveys_on(conn: &Connection, project_id: i64) -> Result<Vec<SurveyDto>, String> {
    let mut stmt = conn
        .prepare(
            "SELECT s.id, s.project_id, s.name, s.mode, s.created_at,
                    (SELECT COUNT(*) FROM observations o WHERE o.survey_id = s.id)
             FROM surveys s WHERE s.project_id = ?1 ORDER BY s.id ASC",
        )
        .map_err(|e| format!("Failed to prepare list_surveys: {e}"))?;
    let rows = stmt
        .query_map(params![project_id], |row| {
            Ok(SurveyDto {
                id: row.get(0)?,
                project_id: row.get(1)?,
                name: row.get(2)?,
                mode: row.get(3)?,
                created_at: row.get(4)?,
                point_count: row.get(5)?,
            })
        })
        .map_err(|e| format!("Failed to query surveys: {e}"))?;
    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to read survey row: {e}"))
}

pub fn delete_survey(survey_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute("DELETE FROM observations WHERE survey_id = ?1", params![survey_id])
            .map_err(|e| format!("Failed to delete survey observations: {e}"))?;
        conn.execute("DELETE FROM stations WHERE survey_id = ?1", params![survey_id])
            .map_err(|e| format!("Failed to delete survey stations: {e}"))?;
        conn.execute("DELETE FROM surveys WHERE id = ?1", params![survey_id])
            .map_err(|e| format!("Failed to delete survey {survey_id}: {e}"))?;
        Ok(())
    })
}

pub fn list_project_photos(project_id: i64) -> Result<Vec<ProjectPhotoDto>, String> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT id, project_id, survey_id, file_path, caption, taken_at
                 FROM project_photos WHERE project_id = ?1 ORDER BY id DESC",
            )
            .map_err(|e| format!("Failed to prepare list_project_photos: {e}"))?;
        let rows = stmt
            .query_map(params![project_id], |row| {
                Ok(ProjectPhotoDto {
                    id: row.get(0)?,
                    project_id: row.get(1)?,
                    survey_id: row.get(2)?,
                    file_path: row.get(3)?,
                    caption: row.get(4)?,
                    taken_at: row.get(5)?,
                })
            })
            .map_err(|e| format!("Failed to query photos: {e}"))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to read photo row: {e}"))
    })
}

pub fn add_project_photo(
    project_id: i64,
    survey_id: Option<i64>,
    file_path: &str,
    caption: &str,
) -> Result<ProjectPhotoDto, String> {
    with_conn(|conn| {
        let now = Utc::now().to_rfc3339();
        conn.execute(
            "INSERT INTO project_photos (project_id, survey_id, file_path, caption, taken_at)
             VALUES (?1, ?2, ?3, ?4, ?5)",
            params![project_id, survey_id, file_path, caption.trim(), now],
        )
        .map_err(|e| format!("Failed to insert photo: {e}"))?;
        let id = conn.last_insert_rowid();
        conn.execute(
            "UPDATE projects SET updated_at = ?1 WHERE id = ?2",
            params![now, project_id],
        )
        .map_err(|e| format!("Failed to update project timestamp: {e}"))?;
        Ok(ProjectPhotoDto {
            id,
            project_id,
            survey_id,
            file_path: file_path.to_string(),
            caption: caption.trim().to_string(),
            taken_at: now,
        })
    })
}

pub fn delete_project_photo(photo_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute("DELETE FROM project_photos WHERE id = ?1", params![photo_id])
            .map_err(|e| format!("Failed to delete photo {photo_id}: {e}"))?;
        Ok(())
    })
}

pub fn update_project_photo_caption(photo_id: i64, caption: &str) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE project_photos SET caption = ?1 WHERE id = ?2",
            params![caption, photo_id],
        )
        .map_err(|e| format!("Failed to rename photo {photo_id}: {e}"))?;
        Ok(())
    })
}

pub fn list_project_notes(project_id: i64) -> Result<Vec<ProjectNoteDto>, String> {
    with_conn(|conn| list_project_notes_on(conn, project_id))
}

fn list_project_notes_on(conn: &Connection, project_id: i64) -> Result<Vec<ProjectNoteDto>, String> {
    let mut stmt = conn
        .prepare(
            "SELECT id, project_id, title, content, created_at
             FROM project_notes WHERE project_id = ?1 ORDER BY id DESC",
        )
        .map_err(|e| format!("Failed to prepare list_project_notes: {e}"))?;
    let rows = stmt
        .query_map(params![project_id], |row| {
            Ok(ProjectNoteDto {
                id: row.get(0)?,
                project_id: row.get(1)?,
                title: row.get(2)?,
                content: row.get(3)?,
                created_at: row.get(4)?,
            })
        })
        .map_err(|e| format!("Failed to query notes: {e}"))?;
    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to read note row: {e}"))
}

pub fn add_project_note(
    project_id: i64,
    title: &str,
    content: &str,
) -> Result<ProjectNoteDto, String> {
    with_conn(|conn| {
        let now = Utc::now().to_rfc3339();
        conn.execute(
            "INSERT INTO project_notes (project_id, title, content, created_at)
             VALUES (?1, ?2, ?3, ?4)",
            params![project_id, title.trim(), content.trim(), now],
        )
        .map_err(|e| format!("Failed to insert note: {e}"))?;
        let id = conn.last_insert_rowid();
        conn.execute(
            "UPDATE projects SET updated_at = ?1 WHERE id = ?2",
            params![now, project_id],
        )
        .map_err(|e| format!("Failed to update project timestamp: {e}"))?;
        Ok(ProjectNoteDto {
            id,
            project_id,
            title: title.trim().to_string(),
            content: content.trim().to_string(),
            created_at: now,
        })
    })
}

pub fn update_project_note(note_id: i64, title: &str, content: &str) -> Result<ProjectNoteDto, String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE project_notes SET title = ?1, content = ?2 WHERE id = ?3",
            params![title.trim(), content.trim(), note_id],
        )
        .map_err(|e| format!("Failed to update note {note_id}: {e}"))?;
        conn.query_row(
            "SELECT id, project_id, title, content, created_at FROM project_notes WHERE id = ?1",
            params![note_id],
            |row| {
                Ok(ProjectNoteDto {
                    id: row.get(0)?,
                    project_id: row.get(1)?,
                    title: row.get(2)?,
                    content: row.get(3)?,
                    created_at: row.get(4)?,
                })
            },
        )
        .map_err(|e| format!("Note {note_id} not found: {e}"))
    })
}

pub fn delete_project_note(note_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute("DELETE FROM project_notes WHERE id = ?1", params![note_id])
            .map_err(|e| format!("Failed to delete note {note_id}: {e}"))?;
        Ok(())
    })
}

#[allow(clippy::too_many_arguments)]
pub fn create_station(
    project_id: i64,
    survey_id: i64,
    name: &str,
    x: f64,
    y: f64,
    z: f64,
    g0_orientation: f64,
    instrument_height: f64,
    set_active: bool,
) -> Result<StationDto, String> {
    with_conn(|conn| {
        create_station_on(
            conn,
            project_id,
            survey_id,
            name,
            x,
            y,
            z,
            g0_orientation,
            instrument_height,
            set_active,
        )
    })
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn create_station_on(
    conn: &mut Connection,
    project_id: i64,
    survey_id: i64,
    name: &str,
    x: f64,
    y: f64,
    z: f64,
    g0_orientation: f64,
    instrument_height: f64,
    set_active: bool,
) -> Result<StationDto, String> {
    if set_active {
        conn.execute(
            "UPDATE stations SET is_active = 0 WHERE survey_id = ?1",
            params![survey_id],
        )
        .map_err(|e| format!("Failed to clear active station: {e}"))?;
    }

    conn.execute(
        "INSERT INTO stations (project_id, survey_id, name, x, y, z, g0_orientation, instrument_height, is_active, calc_x, calc_y, calc_z, calc_g0_orientation, is_locked)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?4, ?5, ?6, ?7, 0)",
        params![
            project_id,
            survey_id,
            name,
            x,
            y,
            z,
            g0_orientation,
            instrument_height,
            if set_active { 1 } else { 0 }
        ],
    )
    .map_err(|e| format!("Failed to insert station: {e}"))?;

    let id = conn.last_insert_rowid();
    Ok(StationDto {
        id,
        project_id,
        survey_id,
        name: name.to_string(),
        x,
        y,
        z,
        g0_orientation,
        instrument_height,
        is_active: set_active,
        calc_x: x,
        calc_y: y,
        calc_z: z,
        calc_g0_orientation: g0_orientation,
        is_locked: false,
    })
}

pub fn list_survey_stations(survey_id: i64) -> Result<Vec<StationDto>, String> {
    with_conn(|conn| list_survey_stations_on(conn, survey_id))
}

fn list_survey_stations_on(conn: &Connection, survey_id: i64) -> Result<Vec<StationDto>, String> {
    let mut stmt = conn
        .prepare(
            "SELECT id, project_id, survey_id, name, x, y, z, g0_orientation, instrument_height, is_active,
                    calc_x, calc_y, calc_z, calc_g0_orientation, is_locked
             FROM stations WHERE survey_id = ?1 ORDER BY id ASC",
        )
        .map_err(|e| format!("Failed to prepare list_survey_stations: {e}"))?;
    let rows = stmt
        .query_map(params![survey_id], |row| {
            let active_int: i64 = row.get(9)?;
            let locked_int: i64 = row.get(14)?;
            Ok(StationDto {
                id: row.get(0)?,
                project_id: row.get(1)?,
                survey_id: row.get(2)?,
                name: row.get(3)?,
                x: row.get(4)?,
                y: row.get(5)?,
                z: row.get(6)?,
                g0_orientation: row.get(7)?,
                instrument_height: row.get(8)?,
                is_active: active_int != 0,
                calc_x: row.get(10)?,
                calc_y: row.get(11)?,
                calc_z: row.get(12)?,
                calc_g0_orientation: row.get(13)?,
                is_locked: locked_int != 0,
            })
        })
        .map_err(|e| format!("Failed to query stations: {e}"))?;
    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to read station row: {e}"))
}

pub fn set_station_locked(station_id: i64, is_locked: bool) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE stations SET is_locked = ?1 WHERE id = ?2",
            params![if is_locked { 1 } else { 0 }, station_id],
        )
        .map_err(|e| format!("Failed to update station lock: {e}"))?;
        Ok(())
    })
}

pub fn move_station_and_points(
    station_id: i64,
    new_x: f64,
    new_y: f64,
    new_z: f64,
    new_g0_orientation: f64,
) -> Result<u64, String> {
    with_conn(|conn| {
        let locked: i64 = conn
            .query_row(
                "SELECT is_locked FROM stations WHERE id = ?1",
                params![station_id],
                |r| r.get(0),
            )
            .map_err(|e| format!("Station introuvable: {e}"))?;
        if locked != 0 {
            return Err("Station verrouillée : déverrouillez-la avant de la déplacer.".to_string());
        }
        conn.execute(
            "UPDATE stations SET x = ?1, y = ?2, z = ?3, g0_orientation = ?4 WHERE id = ?5",
            params![new_x, new_y, new_z, new_g0_orientation, station_id],
        )
        .map_err(|e| format!("Failed to move station: {e}"))?;
        recompute_station_points_on(conn, station_id)
    })
}

pub fn reset_station_to_calculated(station_id: i64) -> Result<u64, String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE stations SET x = calc_x, y = calc_y, z = calc_z, g0_orientation = calc_g0_orientation WHERE id = ?1",
            params![station_id],
        )
        .map_err(|e| format!("Failed to reset station to calculated position: {e}"))?;
        recompute_station_points_on(conn, station_id)
    })
}

pub fn set_active_station(survey_id: i64, station_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE stations SET is_active = 0 WHERE survey_id = ?1",
            params![survey_id],
        )
        .map_err(|e| format!("Failed to deactivate stations: {e}"))?;
        conn.execute(
            "UPDATE stations SET is_active = 1 WHERE id = ?1 AND survey_id = ?2",
            params![station_id, survey_id],
        )
        .map_err(|e| format!("Failed to activate station: {e}"))?;
        Ok(())
    })
}

pub fn add_observation(input: NewObservationInput) -> Result<MeasuredPointDto, String> {
    with_conn(|conn| add_observation_on(conn, input))
}

pub(crate) fn add_observation_on(
    conn: &mut Connection,
    input: NewObservationInput,
) -> Result<MeasuredPointDto, String> {
    let station = get_station_coords(conn, input.station_id)?;
    let obs = PolarObservation {
        hz_rad: input.hz_rad,
        v_rad: input.v_rad,
        slope_dist: input.slope_dist,
        target_height: input.target_height,
    };
    let computed = polar_to_cartesian(&station, &obs);
    let now = Utc::now().to_rfc3339();

    let tx = conn
        .transaction()
        .map_err(|e| format!("Failed to start transaction: {e}"))?;

    tx.execute(
        "INSERT INTO observations (
            project_id, survey_id, station_id, point_number, hz_rad, v_rad, slope_dist,
            target_height, code, label, mode, timestamp
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)",
        params![
            input.project_id,
            input.survey_id,
            input.station_id,
            input.point_number,
            input.hz_rad,
            input.v_rad,
            input.slope_dist,
            input.target_height,
            input.code,
            input.label,
            input.mode,
            now
        ],
    )
    .map_err(|e| format!("Failed to insert observation: {e}"))?;

    let observation_id = tx.last_insert_rowid();

    tx.execute(
        "INSERT INTO computed_points (observation_id, x, y, z) VALUES (?1, ?2, ?3, ?4)",
        params![observation_id, computed.x, computed.y, computed.z],
    )
    .map_err(|e| format!("Failed to insert computed_point: {e}"))?;

    tx.execute(
        "UPDATE projects SET updated_at = ?1 WHERE id = ?2",
        params![now, input.project_id],
    )
    .map_err(|e| format!("Failed to update project timestamp: {e}"))?;

    tx.commit()
        .map_err(|e| format!("Failed to commit observation transaction: {e}"))?;

    Ok(MeasuredPointDto {
        observation_id,
        project_id: input.project_id,
        survey_id: input.survey_id,
        station_id: input.station_id,
        point_number: input.point_number,
        hz_rad: input.hz_rad,
        v_rad: input.v_rad,
        slope_dist: input.slope_dist,
        target_height: input.target_height,
        code: input.code,
        label: input.label,
        mode: input.mode,
        timestamp: now,
        x: computed.x,
        y: computed.y,
        z: computed.z,
        is_reference_point: false,
    })
}

pub(crate) fn get_station_coords(
    conn: &Connection,
    station_id: i64,
) -> Result<StationCoords, String> {
    conn.query_row(
        "SELECT x, y, z, g0_orientation, instrument_height FROM stations WHERE id = ?1",
        params![station_id],
        |row| {
            Ok(StationCoords {
                x: row.get(0)?,
                y: row.get(1)?,
                z: row.get(2)?,
                g0_orientation: row.get(3)?,
                instrument_height: row.get(4)?,
            })
        },
    )
    .map_err(|e| format!("Station {station_id} not found: {e}"))
}

pub fn list_survey_points(survey_id: i64) -> Result<Vec<MeasuredPointDto>, String> {
    with_conn(|conn| list_survey_points_on(conn, survey_id))
}

pub(crate) fn list_survey_points_on(
    conn: &Connection,
    survey_id: i64,
) -> Result<Vec<MeasuredPointDto>, String> {
    let mut stmt = conn
        .prepare(
            "SELECT o.id, o.project_id, o.survey_id, o.station_id, o.point_number,
                    o.hz_rad, o.v_rad, o.slope_dist, o.target_height,
                    o.code, o.label, o.mode, o.timestamp,
                    c.x, c.y, c.z, o.is_reference_point
             FROM observations o
             INNER JOIN computed_points c ON c.observation_id = o.id
             WHERE o.survey_id = ?1
             ORDER BY o.id ASC",
        )
        .map_err(|e| format!("Failed to prepare list_survey_points: {e}"))?;

    let rows = stmt
        .query_map(params![survey_id], |row| {
            let is_ref: i64 = row.get(16)?;
            Ok(MeasuredPointDto {
                observation_id: row.get(0)?,
                project_id: row.get(1)?,
                survey_id: row.get(2)?,
                station_id: row.get(3)?,
                point_number: row.get(4)?,
                hz_rad: row.get(5)?,
                v_rad: row.get(6)?,
                slope_dist: row.get(7)?,
                target_height: row.get(8)?,
                code: row.get(9)?,
                label: row.get(10)?,
                mode: row.get(11)?,
                timestamp: row.get(12)?,
                x: row.get(13)?,
                y: row.get(14)?,
                z: row.get(15)?,
                is_reference_point: is_ref != 0,
            })
        })
        .map_err(|e| format!("Failed to query survey points: {e}"))?;

    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to read point row: {e}"))
}

pub fn recompute_station_points(station_id: i64) -> Result<u64, String> {
    with_conn(|conn| recompute_station_points_on(conn, station_id))
}

pub(crate) fn recompute_station_points_on(
    conn: &mut Connection,
    station_id: i64,
) -> Result<u64, String> {
    let station = get_station_coords(conn, station_id)?;
    let mut stmt = conn
        .prepare(
            "SELECT id, hz_rad, v_rad, slope_dist, target_height
             FROM observations WHERE station_id = ?1",
        )
        .map_err(|e| format!("Failed to prepare recompute query: {e}"))?;

    let observations: Vec<(i64, PolarObservation)> = stmt
        .query_map(params![station_id], |row| {
            Ok((
                row.get(0)?,
                PolarObservation {
                    hz_rad: row.get(1)?,
                    v_rad: row.get(2)?,
                    slope_dist: row.get(3)?,
                    target_height: row.get(4)?,
                },
            ))
        })
        .map_err(|e| format!("Failed to read station observations: {e}"))?
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to collect station observations: {e}"))?;

    drop(stmt);

    let tx = conn
        .transaction()
        .map_err(|e| format!("Failed to start recompute transaction: {e}"))?;

    let mut count = 0_u64;
    for (obs_id, obs) in observations {
        let pt = polar_to_cartesian(&station, &obs);
        tx.execute(
            "INSERT OR REPLACE INTO computed_points (observation_id, x, y, z)
             VALUES (?1, ?2, ?3, ?4)",
            params![obs_id, pt.x, pt.y, pt.z],
        )
        .map_err(|e| format!("Failed to update computed point {obs_id}: {e}"))?;
        count += 1;
    }

    tx.commit()
        .map_err(|e| format!("Failed to commit recompute transaction: {e}"))?;
    Ok(count)
}

pub fn get_next_point_number(survey_id: i64) -> Result<String, String> {
    with_conn(|conn| {
        let count: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM observations WHERE survey_id = ?1",
                params![survey_id],
                |row| row.get(0),
            )
            .map_err(|e| format!("Failed to count observations: {e}"))?;
        Ok(format!("P{}", count + 1))
    })
}

pub fn delete_observation(observation_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "DELETE FROM observations WHERE id = ?1",
            params![observation_id],
        )
        .map_err(|e| format!("Failed to delete observation {observation_id}: {e}"))?;
        Ok(())
    })
}

pub fn update_observation_coding(
    observation_id: i64,
    code: &str,
    label: &str,
    is_reference_point: bool,
) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE observations SET code = ?1, label = ?2, is_reference_point = ?3 WHERE id = ?4",
            params![
                code.trim(),
                label.trim(),
                if is_reference_point { 1 } else { 0 },
                observation_id
            ],
        )
        .map_err(|e| format!("Failed to update observation {observation_id}: {e}"))?;
        Ok(())
    })
}

pub fn update_station_orientation(station_id: i64, g0_orientation: f64) -> Result<u64, String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE stations SET g0_orientation = ?1 WHERE id = ?2",
            params![g0_orientation, station_id],
        )
        .map_err(|e| format!("Failed to update station {station_id} G0: {e}"))?;
        recompute_station_points_on(conn, station_id)
    })
}

pub fn list_manual_entities(survey_id: i64) -> Result<Vec<ManualEntityDto>, String> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT id, survey_id, entity_type, point_ids_json, layer_name, text_content, color, x, y, z, angle_deg, font_size
                 FROM manual_entities WHERE survey_id = ?1 ORDER BY id ASC",
            )
            .map_err(|e| format!("Failed to prepare list_manual_entities: {e}"))?;
        let rows = stmt
            .query_map(params![survey_id], |row| {
                Ok(ManualEntityDto {
                    id: row.get(0)?,
                    survey_id: row.get(1)?,
                    entity_type: row.get(2)?,
                    point_ids_json: row.get(3)?,
                    layer_name: row.get(4)?,
                    text_content: row.get(5)?,
                    color: row.get(6)?,
                    x: row.get(7)?,
                    y: row.get(8)?,
                    z: row.get(9)?,
                    angle_deg: row.get(10)?,
                    font_size: row.get(11)?,
                })
            })
            .map_err(|e| format!("Failed to query manual_entities: {e}"))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to read manual_entity row: {e}"))
    })
}

#[allow(clippy::too_many_arguments)]
pub fn add_manual_entity(
    survey_id: i64,
    entity_type: &str,
    point_ids_json: &str,
    layer_name: &str,
    text_content: &str,
    color: &str,
    x: f64,
    y: f64,
    z: f64,
    angle_deg: f64,
    font_size: f64,
) -> Result<ManualEntityDto, String> {
    with_conn(|conn| {
        conn.execute(
            "INSERT INTO manual_entities (survey_id, entity_type, point_ids_json, layer_name, text_content, color, x, y, z, angle_deg, font_size)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            params![
                survey_id,
                entity_type.trim(),
                point_ids_json.trim(),
                layer_name.trim(),
                text_content.trim(),
                color.trim(),
                x,
                y,
                z,
                angle_deg,
                font_size
            ],
        )
        .map_err(|e| format!("Failed to insert manual_entity: {e}"))?;
        let id = conn.last_insert_rowid();
        Ok(ManualEntityDto {
            id,
            survey_id,
            entity_type: entity_type.trim().to_string(),
            point_ids_json: point_ids_json.trim().to_string(),
            layer_name: layer_name.trim().to_string(),
            text_content: text_content.trim().to_string(),
            color: color.trim().to_string(),
            x,
            y,
            z,
            angle_deg,
            font_size,
        })
    })
}

#[allow(clippy::too_many_arguments)]
pub fn add_manual_point(
    project_id: i64,
    survey_id: i64,
    station_id: i64,
    point_number: &str,
    x: f64,
    y: f64,
    z: f64,
    code: &str,
    label: &str,
) -> Result<MeasuredPointDto, String> {
    with_conn(|conn| {
        let station = get_station_coords(conn, station_id)?;
        let dx = x - station.x;
        let dy = y - station.y;
        let dh = (dx * dx + dy * dy).sqrt();
        let target_height = 1.50;
        let dz = z - station.z - station.instrument_height + target_height;
        let slope_dist = (dh * dh + dz * dz).sqrt().max(1e-4);
        let bearing = dx.atan2(dy);
        let mut hz_rad = bearing - station.g0_orientation;
        while hz_rad < 0.0 {
            hz_rad += std::f64::consts::TAU;
        }
        let v_rad = std::f64::consts::FRAC_PI_2 - dz.atan2(dh);

        add_observation_on(
            conn,
            NewObservationInput {
                project_id,
                survey_id,
                station_id,
                point_number: point_number.trim().to_string(),
                hz_rad,
                v_rad,
                slope_dist,
                target_height,
                code: code.trim().to_string(),
                label: label.trim().to_string(),
                mode: "plan".to_string(),
            },
        )
    })
}

pub fn delete_manual_entity(entity_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute("DELETE FROM manual_entities WHERE id = ?1", params![entity_id])
            .map_err(|e| format!("Failed to delete manual_entity {entity_id}: {e}"))?;
        Ok(())
    })
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn manual_point_on(
    conn: &mut Connection,
    project_id: i64,
    survey_id: i64,
    station_id: i64,
    point_number: &str,
    x: f64,
    y: f64,
    z: f64,
    code: &str,
    label: &str,
) -> Result<MeasuredPointDto, String> {
    let station = get_station_coords(conn, station_id)?;
    let dx = x - station.x;
    let dy = y - station.y;
    let dh = (dx * dx + dy * dy).sqrt();
    let target_height = 1.50;
    let dz = z - station.z - station.instrument_height + target_height;
    let slope_dist = (dh * dh + dz * dz).sqrt().max(1e-4);
    let bearing = dx.atan2(dy);
    let mut hz_rad = bearing - station.g0_orientation;
    while hz_rad < 0.0 {
        hz_rad += std::f64::consts::TAU;
    }
    let v_rad = std::f64::consts::FRAC_PI_2 - dz.atan2(dh);

    add_observation_on(
        conn,
        NewObservationInput {
            project_id,
            survey_id,
            station_id,
            point_number: point_number.trim().to_string(),
            hz_rad,
            v_rad,
            slope_dist,
            target_height,
            code: code.trim().to_string(),
            label: label.trim().to_string(),
            mode: "plan".to_string(),
        },
    )
}

pub fn import_points(
    project_id: i64,
    survey_id: i64,
    station_id: i64,
    points: &[ImportedPointDto],
    mark_reference: bool,
) -> Result<u32, String> {
    with_conn(|conn| {
        let mut count = 0_u32;
        for p in points {
            let pt = manual_point_on(
                conn,
                project_id,
                survey_id,
                station_id,
                &p.point_number,
                p.x,
                p.y,
                p.z,
                &p.code,
                "",
            )?;
            if mark_reference {
                conn.execute(
                    "UPDATE observations SET is_reference_point = 1 WHERE id = ?1",
                    params![pt.observation_id],
                )
                .map_err(|e| format!("Failed to flag reference point: {e}"))?;
            }
            count += 1;
        }
        Ok(count)
    })
}

pub fn mark_reference_point(observation_id: i64, flag: bool) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE observations SET is_reference_point = ?1 WHERE id = ?2",
            params![if flag { 1 } else { 0 }, observation_id],
        )
        .map_err(|e| format!("Failed to update reference flag: {e}"))?;
        Ok(())
    })
}

pub fn add_underlay(survey_id: i64, name: &str, entities: &[DxfEntityDto]) -> Result<UnderlayDto, String> {
    with_conn(|conn| {
        let json = serde_json::to_string(entities).map_err(|e| format!("JSON error: {e}"))?;
        let now = Utc::now().to_rfc3339();
        conn.execute(
            "INSERT INTO underlays (survey_id, name, entities_json, created_at) VALUES (?1, ?2, ?3, ?4)",
            params![survey_id, name, json, now],
        )
        .map_err(|e| format!("Failed to insert underlay: {e}"))?;
        Ok(UnderlayDto {
            id: conn.last_insert_rowid(),
            survey_id,
            name: name.to_string(),
            entities: entities.to_vec(),
        })
    })
}

pub fn list_underlays(survey_id: i64) -> Result<Vec<UnderlayDto>, String> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare("SELECT id, survey_id, name, entities_json FROM underlays WHERE survey_id = ?1 ORDER BY id")
            .map_err(|e| format!("Failed to prepare list_underlays: {e}"))?;
        let rows = stmt
            .query_map(params![survey_id], |row| {
                let json: String = row.get(3)?;
                Ok(UnderlayDto {
                    id: row.get(0)?,
                    survey_id: row.get(1)?,
                    name: row.get(2)?,
                    entities: serde_json::from_str(&json).unwrap_or_default(),
                })
            })
            .map_err(|e| format!("Failed to query underlays: {e}"))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to read underlay row: {e}"))
    })
}

pub fn delete_underlay(underlay_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute("DELETE FROM underlays WHERE id = ?1", params![underlay_id])
            .map_err(|e| format!("Failed to delete underlay: {e}"))?;
        Ok(())
    })
}

fn read_default_rules(conn: &Connection) -> Result<Vec<CodingRuleDto>, String> {
    let mut stmt = conn
        .prepare(
            "SELECT code, numeric_code, layer_name, color_hex, symbol_type, default_size, description, line_type
             FROM coding_rules ORDER BY numeric_code ASC, code ASC",
        )
        .map_err(|e| format!("Failed to prepare rules: {e}"))?;
    let rows = stmt
        .query_map([], |row| {
            Ok(CodingRuleDto {
                code: row.get(0)?,
                numeric_code: row.get(1)?,
                layer_name: row.get(2)?,
                color_hex: row.get(3)?,
                symbol_type: row.get(4)?,
                default_size: row.get(5)?,
                description: row.get(6)?,
                line_type: row.get(7)?,
            })
        })
        .map_err(|e| format!("Failed to query rules: {e}"))?;
    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to read rule row: {e}"))
}

pub(crate) fn profile_rules_on(conn: &Connection, profile_id: i64) -> Result<Vec<CodingRuleDto>, String> {
    if profile_id <= 0 {
        return read_default_rules(conn);
    }
    let json: Option<String> = conn
        .query_row(
            "SELECT rules_json FROM coding_profiles WHERE id = ?1",
            params![profile_id],
            |row| row.get(0),
        )
        .ok();
    match json {
        Some(j) => serde_json::from_str(&j).map_err(|e| format!("Invalid profile JSON: {e}")),
        None => read_default_rules(conn),
    }
}

pub fn list_coding_profiles() -> Result<Vec<CodingProfileDto>, String> {
    with_conn(|conn| {
        let mut out = vec![CodingProfileDto {
            id: 0,
            name: "Complet (défaut)".to_string(),
            rules: read_default_rules(conn)?,
        }];
        let mut stmt = conn
            .prepare("SELECT id, name FROM coding_profiles ORDER BY id")
            .map_err(|e| format!("Failed to prepare profiles: {e}"))?;
        let heads: Vec<(i64, String)> = stmt
            .query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
            .map_err(|e| format!("Failed to query profiles: {e}"))?
            .collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to read profile row: {e}"))?;
        drop(stmt);
        for (id, name) in heads {
            out.push(CodingProfileDto {
                id,
                name,
                rules: profile_rules_on(conn, id)?,
            });
        }
        Ok(out)
    })
}

pub fn upsert_coding_profile(profile: CodingProfileDto) -> Result<CodingProfileDto, String> {
    with_conn(|conn| {
        if profile.id == 0 {
            conn.execute("DELETE FROM coding_rules", [])
                .map_err(|e| format!("Failed to reset default rules: {e}"))?;
            for r in &profile.rules {
                insert_rule(conn, r)?;
            }
            return Ok(CodingProfileDto {
                id: 0,
                name: "Complet (défaut)".to_string(),
                rules: read_default_rules(conn)?,
            });
        }
        let json = serde_json::to_string(&profile.rules).map_err(|e| format!("JSON error: {e}"))?;
        let name = profile.name.trim();
        let id = if profile.id < 0 {
            conn.execute(
                "INSERT INTO coding_profiles (name, rules_json) VALUES (?1, ?2)",
                params![name, json],
            )
            .map_err(|e| format!("Failed to insert profile: {e}"))?;
            conn.last_insert_rowid()
        } else {
            conn.execute(
                "UPDATE coding_profiles SET name = ?1, rules_json = ?2 WHERE id = ?3",
                params![name, json, profile.id],
            )
            .map_err(|e| format!("Failed to update profile: {e}"))?;
            profile.id
        };
        Ok(CodingProfileDto {
            id,
            name: name.to_string(),
            rules: profile.rules,
        })
    })
}

pub fn delete_coding_profile(profile_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        if profile_id <= 0 {
            return Err("Le profil par défaut ne peut pas être supprimé.".to_string());
        }
        conn.execute(
            "UPDATE projects SET coding_profile_id = 0 WHERE coding_profile_id = ?1",
            params![profile_id],
        )
        .map_err(|e| format!("Failed to detach projects: {e}"))?;
        conn.execute("DELETE FROM coding_profiles WHERE id = ?1", params![profile_id])
            .map_err(|e| format!("Failed to delete profile: {e}"))?;
        Ok(())
    })
}

pub fn set_project_coding_profile(project_id: i64, profile_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE projects SET coding_profile_id = ?1 WHERE id = ?2",
            params![profile_id.max(0), project_id],
        )
        .map_err(|e| format!("Failed to set project profile: {e}"))?;
        Ok(())
    })
}

pub fn get_project_coding_profile(project_id: i64) -> Result<i64, String> {
    with_conn(|conn| {
        Ok(conn
            .query_row(
                "SELECT coding_profile_id FROM projects WHERE id = ?1",
                params![project_id],
                |row| row.get(0),
            )
            .unwrap_or(0))
    })
}

pub fn rules_for_survey(survey_id: i64) -> Result<Vec<CodingRuleDto>, String> {
    with_conn(|conn| {
        let profile_id: i64 = conn
            .query_row(
                "SELECT p.coding_profile_id FROM projects p JOIN surveys s ON s.project_id = p.id WHERE s.id = ?1",
                params![survey_id],
                |row| row.get(0),
            )
            .unwrap_or(0);
        profile_rules_on(conn, profile_id)
    })
}

#[cfg(test)]
pub(crate) fn create_project_on_for_test(conn: &mut Connection, name: &str) -> Result<ProjectDto, String> {
    create_project_on(
        conn,
        NewProjectInput {
            name: name.to_string(),
            project_type: "COMPLET".to_string(),
            client_name: String::new(),
            address: String::new(),
            notes: String::new(),
            reference_code: String::new(),
        },
    )
}

pub fn save_smart_room(
    room_id: String,
    survey_id: i64,
    name: String,
    json_data: String,
) -> Result<(), String> {
    with_conn(|conn| {
        let now = Utc::now().to_rfc3339();
        conn.execute(
            "INSERT INTO smart_rooms (id, survey_id, name, json_data, updated_at)
             VALUES (?1, ?2, ?3, ?4, ?5)
             ON CONFLICT(id) DO UPDATE SET
               survey_id = excluded.survey_id,
               name = excluded.name,
               json_data = excluded.json_data,
               updated_at = excluded.updated_at",
            params![room_id, survey_id, name, json_data, now],
        )
        .map_err(|e| format!("Failed to save smart room: {e}"))?;
        Ok(())
    })
}

pub fn list_smart_rooms(survey_id: i64) -> Result<Vec<String>, String> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT json_data FROM smart_rooms WHERE survey_id = ?1 ORDER BY updated_at ASC",
            )
            .map_err(|e| format!("Failed to prepare smart rooms query: {e}"))?;
        let rows = stmt
            .query_map([survey_id], |r| r.get::<_, String>(0))
            .map_err(|e| format!("Failed to query smart rooms: {e}"))?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row.map_err(|e| e.to_string())?);
        }
        Ok(out)
    })
}

pub fn delete_smart_room(room_id: String) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute("DELETE FROM smart_rooms WHERE id = ?1", [room_id])
            .map_err(|e| format!("Failed to delete smart room: {e}"))?;
        Ok(())
    })
}

pub fn save_photo_annotations(photo_id: i64, json_data: String) -> Result<(), String> {
    with_conn(|conn| {
        let now = Utc::now().to_rfc3339();
        conn.execute(
            "INSERT INTO photo_annotations (photo_id, json_data, updated_at)
             VALUES (?1, ?2, ?3)
             ON CONFLICT(photo_id) DO UPDATE SET
               json_data = excluded.json_data,
               updated_at = excluded.updated_at",
            params![photo_id, json_data, now],
        )
        .map_err(|e| format!("Failed to save photo annotations: {e}"))?;
        Ok(())
    })
}

pub fn load_photo_annotations(photo_id: i64) -> Result<Option<String>, String> {
    with_conn(|conn| {
        let res = conn.query_row(
            "SELECT json_data FROM photo_annotations WHERE photo_id = ?1",
            [photo_id],
            |r| r.get::<_, String>(0),
        );
        match res {
            Ok(s) => Ok(Some(s)),
            Err(rusqlite::Error::QueryReturnedNoRows) => Ok(None),
            Err(e) => Err(format!("Failed to load photo annotations: {e}")),
        }
    })
}

pub fn import_survey_points_subset(
    source_survey_id: i64,
    target_survey_id: i64,
    observation_ids: Vec<i64>,
    translate_x: f64,
    translate_y: f64,
    rotation_deg: f64,
) -> Result<i64, String> {
    with_conn(|conn| {
        let target_project_id: i64 = conn
            .query_row(
                "SELECT project_id FROM surveys WHERE id = ?1",
                [target_survey_id],
                |r| r.get(0),
            )
            .map_err(|e| format!("Target survey not found: {e}"))?;

        let stations = list_survey_stations_on(conn, target_survey_id)?;
        let active_station = stations
            .iter()
            .find(|s| s.is_active)
            .or_else(|| stations.first())
            .ok_or_else(|| "Target survey has no station".to_string())?
            .clone();

        let source_pts = list_survey_points_on(conn, source_survey_id)?;
        let rot = rotation_deg.to_radians();
        let cos_r = rot.cos();
        let sin_r = rot.sin();
        let mut imported = 0_i64;
        let now = Utc::now().to_rfc3339();

        for pt in source_pts {
            if !observation_ids.is_empty() && !observation_ids.contains(&pt.observation_id) {
                continue;
            }
            let rx = pt.x * cos_r - pt.y * sin_r + translate_x;
            let ry = pt.x * sin_r + pt.y * cos_r + translate_y;
            let rz = pt.z;

            let dx = rx - active_station.x;
            let dy = ry - active_station.y;
            let dh = (dx * dx + dy * dy).sqrt();
            let dz = rz + pt.target_height - active_station.z - active_station.instrument_height;
            let slope = (dh * dh + dz * dz).sqrt();
            let bearing = dx.atan2(dy);
            let hz_rad = bearing - active_station.g0_orientation;
            let v_rad = if slope > 1e-9 {
                (dz / slope).clamp(-1.0, 1.0).acos()
            } else {
                std::f64::consts::FRAC_PI_2
            };

            conn.execute(
                "INSERT INTO observations
                 (project_id, survey_id, station_id, point_number, hz_rad, v_rad, slope_dist, target_height, code, label, mode, timestamp, is_reference_point)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
                params![
                    target_project_id,
                    target_survey_id,
                    active_station.id,
                    format!("IMP_{}", pt.point_number),
                    hz_rad,
                    v_rad,
                    slope,
                    pt.target_height,
                    pt.code,
                    pt.label,
                    "plan",
                    now,
                    if pt.is_reference_point { 1 } else { 0 },
                ],
            )
            .map_err(|e| format!("Failed to insert imported observation: {e}"))?;
            let obs_id = conn.last_insert_rowid();
            conn.execute(
                "INSERT INTO computed_points (observation_id, x, y, z) VALUES (?1, ?2, ?3, ?4)",
                params![obs_id, rx, ry, rz],
            )
            .map_err(|e| format!("Failed to insert imported computed_point: {e}"))?;
            imported += 1;
        }
        Ok(imported)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f64::consts::FRAC_PI_2;

    #[test]
    fn test_sqlite_workflow_and_recompute() {
        let mut conn = Connection::open_in_memory().unwrap();
        setup_schema(&mut conn).unwrap();

        let project = create_project_on(
            &mut conn,
            NewProjectInput {
                name: "Chantier Test".to_string(),
                project_type: "COMPLET".to_string(),
                client_name: "M. Dupont".to_string(),
                address: "12 rue des Lilas".to_string(),
                notes: "Accès cour".to_string(),
                reference_code: "REF-001".to_string(),
            },
        )
        .unwrap();
        assert_eq!(project.name, "Chantier Test");
        assert_eq!(project.survey_count, 1);

        let surveys = list_surveys_on(&conn, project.id).unwrap();
        let survey_id = surveys[0].id;
        let stations = list_survey_stations_on(&conn, survey_id).unwrap();
        let station_id = stations[0].id;

        let obs = NewObservationInput {
            project_id: project.id,
            survey_id,
            station_id,
            point_number: "P1".to_string(),
            hz_rad: 0.0,
            v_rad: FRAC_PI_2,
            slope_dist: 10.0,
            target_height: 1.50,
            code: "MUR".to_string(),
            label: "Angle Nord".to_string(),
            mode: "plan".to_string(),
        };

        let pt = add_observation_on(&mut conn, obs).unwrap();
        assert!((pt.x - 1000.0).abs() < 1e-6);
        assert!((pt.y - 1010.0).abs() < 1e-6);
        assert!((pt.z - 100.0).abs() < 1e-6);
    }

    #[test]
    fn test_legacy_migration_backfills_surveys() {
        let mut conn = Connection::open_in_memory().unwrap();
        conn.execute_batch(
            "
            CREATE TABLE projects (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
            CREATE TABLE stations (id INTEGER PRIMARY KEY AUTOINCREMENT, project_id INTEGER NOT NULL, name TEXT NOT NULL, x REAL NOT NULL, y REAL NOT NULL, z REAL NOT NULL, g0_orientation REAL NOT NULL, instrument_height REAL NOT NULL, is_active INTEGER NOT NULL);
            CREATE TABLE observations (id INTEGER PRIMARY KEY AUTOINCREMENT, project_id INTEGER NOT NULL, station_id INTEGER NOT NULL, point_number TEXT NOT NULL, hz_rad REAL NOT NULL, v_rad REAL NOT NULL, slope_dist REAL NOT NULL, target_height REAL NOT NULL, code TEXT NOT NULL, label TEXT NOT NULL, mode TEXT NOT NULL, timestamp TEXT NOT NULL);
            CREATE TABLE computed_points (observation_id INTEGER PRIMARY KEY, x REAL NOT NULL, y REAL NOT NULL, z REAL NOT NULL);
            INSERT INTO projects (name, created_at, updated_at) VALUES ('Legacy', '2026-01-01', '2026-01-01');
            INSERT INTO stations (project_id, name, x, y, z, g0_orientation, instrument_height, is_active) VALUES (1, 'S1', 1000, 1000, 100, 0, 1.5, 1);
            ",
        ).unwrap();

        setup_schema(&mut conn).unwrap();
        let surveys = list_surveys_on(&conn, 1).unwrap();
        assert_eq!(surveys.len(), 1);
        let stations = list_survey_stations_on(&conn, surveys[0].id).unwrap();
        assert_eq!(stations.len(), 1);
        assert_eq!(stations[0].survey_id, surveys[0].id);
    }

    #[test]
    fn test_phase6_full_field_workflow() {
        use crate::coding::parse_survey_coding;
        use crate::coding::parser::default_coding_rules;
        use crate::exporters::dwg_converter::{convert_dxf_to_dwg, find_libredwg_dxf2dwg};
        use crate::exporters::dxf_exporter::generate_dxf_string;
        use crate::exporters::text_exporters::{generate_csv_string, generate_landxml_string};
        use crate::math::{auto_match_references, AutoMatchCandidate, AutoMatchSighting, StationCoords};

        let mut conn = Connection::open_in_memory().unwrap();
        setup_schema(&mut conn).unwrap();

        let proj = create_project_on(
            &mut conn,
            NewProjectInput {
                name: "Chantier Phase 6".to_string(),
                project_type: "COMPLET".to_string(),
                client_name: "Mairie".to_string(),
                address: "Place Centrale".to_string(),
                notes: "".to_string(),
                reference_code: "P6-01".to_string(),
            },
        )
        .unwrap();
        let survey = list_surveys_on(&conn, proj.id).unwrap().remove(0);
        let st1 = list_survey_stations_on(&conn, survey.id).unwrap().remove(0);

        // 20 coded points: closed wall (2102, 2112, 2132), 3-pt plaque (4204), 3-pt arc (0201/0211/0221), plus 13 points including 3 reference targets
        let sample_obs: Vec<(&str, f64, f64, &str, bool)> = vec![
            ("P1", 0.0, 5.0, "2102", false),
            ("P2", 0.5, 6.0, "2112", false),
            ("P3", 1.0, 7.0, "2112", false),
            ("P4", 1.5, 5.0, "2132", false),
            ("P5", 0.2, 10.0, "4204", false),
            ("P6", 0.3, 10.5, "4204", false),
            ("P7", 0.4, 9.8, "4204", false),
            ("P8", 2.0, 8.0, "0201", false),
            ("P9", 2.2, 8.5, "0211", false),
            ("P10", 2.4, 8.0, "0221", false),
            ("REF1", 0.1, 14.0, "1144", true),
            ("REF2", 1.2, 18.0, "1144", true),
            ("REF3", 2.6, 15.0, "1144", true),
            ("P14", 3.0, 4.0, "1102", false),
            ("P15", 3.2, 6.0, "1112", false),
            ("P16", 3.4, 8.0, "1122", false),
            ("P17", 3.6, 5.0, "1202", false),
            ("P18", 3.8, 7.0, "1222", false),
            ("P19", 4.0, 9.0, "3444 0.8", false),
            ("P20", 4.2, 11.0, "4544", false),
        ];

        for (num, hz, dist, code, is_ref) in sample_obs {
            let pt = add_observation_on(
                &mut conn,
                NewObservationInput {
                    project_id: proj.id,
                    survey_id: survey.id,
                    station_id: st1.id,
                    point_number: num.to_string(),
                    hz_rad: hz,
                    v_rad: FRAC_PI_2,
                    slope_dist: dist,
                    target_height: 1.5,
                    code: code.to_string(),
                    label: "".to_string(),
                    mode: "plan".to_string(),
                },
            )
            .unwrap();
            if is_ref {
                conn.execute(
                    "UPDATE observations SET is_reference_point = 1 WHERE id = ?1",
                    params![pt.observation_id],
                )
                .unwrap();
            }
        }

        let points = list_survey_points_on(&conn, survey.id).unwrap();
        assert_eq!(points.len(), 20);

        let rules = default_coding_rules();
        let scene = parse_survey_coding(&points, &rules);
        assert!(!scene.polylines.is_empty());
        assert!(!scene.arcs.is_empty());
        assert!(!scene.symbols.is_empty());

        // Simulate free station at (1012, 1004, 100.2) with G0 = 0.7 rad observing REF1, REF2, REF3
        let refs: Vec<AutoMatchCandidate> = points
            .iter()
            .filter(|p| p.is_reference_point)
            .map(|p| AutoMatchCandidate {
                point_id: p.observation_id,
                point_number: p.point_number.clone(),
                x: p.x,
                y: p.y,
                z: p.z,
            })
            .collect();
        assert_eq!(refs.len(), 3);

        let new_st = StationCoords {
            x: 1012.0,
            y: 1004.0,
            z: 100.2,
            g0_orientation: 0.7,
            instrument_height: 1.5,
        };
        let mut sightings = Vec::new();
        for (i, r) in refs.iter().enumerate() {
            let dx = r.x - new_st.x;
            let dy = r.y - new_st.y;
            let dz = r.z - new_st.z;
            let dh = dx.hypot(dy);
            let di = dh.hypot(dz);
            let g = dx.atan2(dy);
            let hz = (g - new_st.g0_orientation).rem_euclid(std::f64::consts::TAU);
            let v = dh.atan2(dz);
            sightings.push(AutoMatchSighting {
                sighting_index: i as i64,
                hz_rad: hz,
                v_rad: v,
                slope_dist: di,
                target_height: 1.5,
            });
        }
        let matched = auto_match_references(&refs, &sightings, 1.5, 0.03).unwrap();
        assert_eq!(matched.matches.len(), 3);
        assert!(matched.helmert.rms_xy < 0.005);

        let stations = list_survey_stations_on(&conn, survey.id).unwrap();
        let dxf = generate_dxf_string(&stations, &points, &[], &scene, "PLAN", 3, None);
        assert!(dxf.contains("LWPOLYLINE") || dxf.contains("POLYLINE"));

        let csv = generate_csv_string(
            &stations,
            &points,
            ";",
            &["Matricule".into(), "X".into(), "Y".into(), "Z".into(), "Code".into()],
        );
        assert!(csv.contains("REF1"));

        let xml = generate_landxml_string(&proj.name, &points, &scene);
        assert!(xml.contains("LandXML"));

        if find_libredwg_dxf2dwg().is_some() {
            let dir = std::env::temp_dir().join("distocad_phase6_e2e");
            std::fs::create_dir_all(&dir).unwrap();
            let dxf_p = dir.join("e2e.dxf");
            let dwg_p = dir.join("e2e.dwg");
            std::fs::write(&dxf_p, &dxf).unwrap();
            let res = convert_dxf_to_dwg(dxf_p.to_str().unwrap(), dwg_p.to_str().unwrap(), "ACAD2018", None).unwrap();
            assert!(res.file_size_bytes > 100);
            let _ = std::fs::remove_dir_all(&dir);
        }
    }
}

pub fn get_setting(key: &str) -> Result<Option<String>, String> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare("SELECT value FROM app_settings WHERE key = ?1")
            .map_err(|e| format!("Failed to prepare get_setting: {e}"))?;
        let mut rows = stmt
            .query(params![key])
            .map_err(|e| format!("Failed to query setting: {e}"))?;
        if let Some(row) = rows.next().map_err(|e| format!("Failed to read setting: {e}"))? {
            let val: String = row.get(0).map_err(|e| format!("Failed to get setting value: {e}"))?;
            Ok(Some(val))
        } else {
            Ok(None)
        }
    })
}

pub fn set_setting(key: &str, value: &str) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "INSERT INTO app_settings (key, value) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            params![key, value],
        )
        .map_err(|e| format!("Failed to save setting: {e}"))?;
        Ok(())
    })
}

pub(crate) fn create_rolling_backup_on(
    conn: &Connection,
    db_path: &str,
    max_backups: usize,
) -> Result<String, String> {
    if db_path == ":memory:" {
        return Err("Cannot backup in-memory database".to_string());
    }
    let db = Path::new(db_path);
    let backup_dir = db
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."))
        .join("backups");
    std::fs::create_dir_all(&backup_dir)
        .map_err(|e| format!("Failed to create backup dir: {e}"))?;

    let stamp = Utc::now().format("%Y%m%d_%H%M%S").to_string();
    let backup_file = backup_dir.join(format!("distocad_backup_{stamp}.sqlite"));
    let escaped = backup_file.to_string_lossy().replace('\'', "''");
    conn.execute_batch(&format!("VACUUM INTO '{escaped}';"))
        .map_err(|e| format!("Failed to create SQLite backup: {e}"))?;

    // Prune older backups beyond max_backups
    if let Ok(entries) = std::fs::read_dir(&backup_dir) {
        let mut files: Vec<_> = entries
            .filter_map(|e| e.ok())
            .map(|e| e.path())
            .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("sqlite"))
            .collect();
        files.sort();
        if files.len() > max_backups {
            let to_remove = files.len() - max_backups;
            for old in files.into_iter().take(to_remove) {
                let _ = std::fs::remove_file(old);
            }
        }
    }

    Ok(backup_file.to_string_lossy().to_string())
}

pub fn create_rolling_backup(db_path: &str, max_backups: usize) -> Result<String, String> {
    with_conn(|conn| create_rolling_backup_on(conn, db_path, max_backups))
}

// --- Station Deviation Report ---

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct StationResidualReportDto {
    pub label: String,
    pub known_x: f64,
    pub known_y: f64,
    pub known_z: f64,
    pub measured_x: f64,
    pub measured_y: f64,
    pub measured_z: f64,
    pub dx_mm: f64,
    pub dy_mm: f64,
    pub dxy_mm: f64,
    pub dz_mm: f64,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct StationReportItemDto {
    pub station_id: i64,
    pub station_name: String,
    pub station_type: String,
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub g0_deg: f64,
    pub instrument_height: f64,
    pub point_count: i64,
    pub rms_xy_mm: f64,
    pub rms_z_mm: f64,
    pub max_dxy_mm: f64,
    pub scale_factor: f64,
    pub delta_g0_deg: f64,
    pub control_dist_diff_mm: f64,
    pub status: String,
    pub residuals: Vec<StationResidualReportDto>,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct StationDeviationReportDto {
    pub survey_id: i64,
    pub warn_threshold_mm: f64,
    pub fail_threshold_mm: f64,
    pub global_rms_xy_mm: f64,
    pub global_rms_z_mm: f64,
    pub global_max_dxy_mm: f64,
    pub global_status: String,
    pub stations: Vec<StationReportItemDto>,
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn save_station_report_on(
    conn: &mut Connection,
    survey_id: i64,
    station_id: i64,
    station_type: &str,
    rms_xy_mm: f64,
    rms_z_mm: f64,
    max_dxy_mm: f64,
    scale_factor: f64,
    delta_g0_deg: f64,
    control_dist_diff_mm: f64,
    residuals: &[StationResidualReportDto],
) -> Result<(), String> {
    let json = serde_json::to_string(residuals)
        .map_err(|e| format!("Failed to serialize residuals: {e}"))?;
    let now = Utc::now().to_rfc3339();
    conn.execute(
        "DELETE FROM station_reports WHERE survey_id = ?1 AND station_id = ?2",
        params![survey_id, station_id],
    )
    .map_err(|e| format!("Failed to clear old station report: {e}"))?;
    conn.execute(
        "INSERT INTO station_reports (survey_id, station_id, station_type, rms_xy_mm, rms_z_mm, max_dxy_mm, scale_factor, delta_g0_deg, control_dist_diff_mm, residuals_json, created_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
        params![
            survey_id,
            station_id,
            station_type,
            rms_xy_mm,
            rms_z_mm,
            max_dxy_mm,
            scale_factor,
            delta_g0_deg,
            control_dist_diff_mm,
            json,
            now
        ],
    )
    .map_err(|e| format!("Failed to insert station report: {e}"))?;
    Ok(())
}

#[allow(clippy::too_many_arguments)]
pub fn save_station_report(
    survey_id: i64,
    station_id: i64,
    station_type: &str,
    rms_xy_mm: f64,
    rms_z_mm: f64,
    max_dxy_mm: f64,
    scale_factor: f64,
    delta_g0_deg: f64,
    control_dist_diff_mm: f64,
    residuals: &[StationResidualReportDto],
) -> Result<(), String> {
    with_conn(|conn| {
        save_station_report_on(
            conn,
            survey_id,
            station_id,
            station_type,
            rms_xy_mm,
            rms_z_mm,
            max_dxy_mm,
            scale_factor,
            delta_g0_deg,
            control_dist_diff_mm,
            residuals,
        )
    })
}

fn classify_deviation(val_mm: f64, warn_mm: f64, fail_mm: f64) -> &'static str {
    if val_mm > fail_mm {
        "HORS_TOLERANCE"
    } else if val_mm > warn_mm {
        "ALERTE"
    } else {
        "CONFORME"
    }
}

pub(crate) fn get_station_deviation_report_on(
    conn: &Connection,
    survey_id: i64,
    warn_threshold_mm: f64,
    fail_threshold_mm: f64,
) -> Result<StationDeviationReportDto, String> {
    let stations = list_survey_stations_on(conn, survey_id)?;
    let mut items = Vec::with_capacity(stations.len());

    let mut sum_sq_xy = 0.0;
    let mut sum_sq_z = 0.0;
    let mut resected_count = 0usize;
    let mut global_max = 0.0_f64;

    for st in stations {
        let pt_count: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM observations WHERE station_id = ?1",
                params![st.id],
                |r| r.get(0),
            )
            .unwrap_or(0);

        let mut stmt = conn
            .prepare(
                "SELECT station_type, rms_xy_mm, rms_z_mm, max_dxy_mm, scale_factor, delta_g0_deg, control_dist_diff_mm, residuals_json
                 FROM station_reports WHERE survey_id = ?1 AND station_id = ?2 ORDER BY id DESC LIMIT 1",
            )
            .map_err(|e| format!("Failed to prepare station_reports query: {e}"))?;

        let rep = stmt.query_row(params![survey_id, st.id], |row| {
            let st_type: String = row.get(0)?;
            let rms_xy: f64 = row.get(1)?;
            let rms_z: f64 = row.get(2)?;
            let max_dxy: f64 = row.get(3)?;
            let scale: f64 = row.get(4)?;
            let dg0: f64 = row.get(5)?;
            let ddist: f64 = row.get(6)?;
            let res_json: String = row.get(7)?;
            Ok((st_type, rms_xy, rms_z, max_dxy, scale, dg0, ddist, res_json))
        });

        let (station_type, rms_xy_mm, rms_z_mm, max_dxy_mm, scale_factor, delta_g0_deg, control_dist_diff_mm, residuals) =
            match rep {
                Ok((t, rxy, rz, mxy, sc, dg0, ddist, json)) => {
                    let parsed: Vec<StationResidualReportDto> =
                        serde_json::from_str(&json).unwrap_or_default();
                    (t, rxy, rz, mxy, sc, dg0, ddist, parsed)
                }
                Err(_) => ("INITIALE".to_string(), 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, Vec::new()),
            };

        let check_val = max_dxy_mm.max(control_dist_diff_mm.abs());
        if station_type != "INITIALE" {
            sum_sq_xy += rms_xy_mm * rms_xy_mm;
            sum_sq_z += rms_z_mm * rms_z_mm;
            resected_count += 1;
            global_max = global_max.max(check_val);
        }

        items.push(StationReportItemDto {
            station_id: st.id,
            station_name: st.name,
            station_type,
            x: st.x,
            y: st.y,
            z: st.z,
            g0_deg: st.g0_orientation.to_degrees(),
            instrument_height: st.instrument_height,
            point_count: pt_count,
            rms_xy_mm,
            rms_z_mm,
            max_dxy_mm,
            scale_factor,
            delta_g0_deg,
            control_dist_diff_mm,
            status: classify_deviation(check_val, warn_threshold_mm, fail_threshold_mm).to_string(),
            residuals,
        });
    }

    let global_rms_xy_mm = if resected_count > 0 {
        (sum_sq_xy / resected_count as f64).sqrt()
    } else {
        0.0
    };
    let global_rms_z_mm = if resected_count > 0 {
        (sum_sq_z / resected_count as f64).sqrt()
    } else {
        0.0
    };
    let global_status = classify_deviation(global_max, warn_threshold_mm, fail_threshold_mm).to_string();

    Ok(StationDeviationReportDto {
        survey_id,
        warn_threshold_mm,
        fail_threshold_mm,
        global_rms_xy_mm,
        global_rms_z_mm,
        global_max_dxy_mm: global_max,
        global_status,
        stations: items,
    })
}

pub fn get_station_deviation_report(
    survey_id: i64,
    warn_threshold_mm: f64,
    fail_threshold_mm: f64,
) -> Result<StationDeviationReportDto, String> {
    with_conn(|conn| {
        get_station_deviation_report_on(conn, survey_id, warn_threshold_mm, fail_threshold_mm)
    })
}

pub fn format_station_report_csv(report: &StationDeviationReportDto) -> String {
    let mut out = String::from("Station;Type;X(m);Y(m);Z(m);G0(deg);hi(m);Points;RMS_XY(mm);RMS_Z(mm);Max_dXY(mm);Echelle;DeltaG0(deg);CtrlDist(mm);Statut\n");
    for s in &report.stations {
        out.push_str(&format!(
            "{};{};{:.3};{:.3};{:.3};{:.4};{:.3};{};{:.2};{:.2};{:.2};{:.6};{:.4};{:.2};{}\n",
            s.station_name,
            s.station_type,
            s.x,
            s.y,
            s.z,
            s.g0_deg,
            s.instrument_height,
            s.point_count,
            s.rms_xy_mm,
            s.rms_z_mm,
            s.max_dxy_mm,
            s.scale_factor,
            s.delta_g0_deg,
            s.control_dist_diff_mm,
            s.status
        ));
        for r in &s.residuals {
            out.push_str(&format!(
                "  RESIDU {};{};{:.3};{:.3};{:.3};{:.3};{:.3};{:.3};dX={:.2};dY={:.2};dXY={:.2};dZ={:.2}\n",
                s.station_name,
                r.label,
                r.known_x,
                r.known_y,
                r.known_z,
                r.measured_x,
                r.measured_y,
                r.measured_z,
                r.dx_mm,
                r.dy_mm,
                r.dxy_mm,
                r.dz_mm
            ));
        }
    }
    out
}

#[cfg(test)]
mod station_report_tests {
    use super::*;

    #[test]
    fn test_station_deviation_report_and_csv() {
        let mut conn = Connection::open_in_memory().unwrap();
        setup_schema(&mut conn).unwrap();
        let proj = create_project_on(
            &mut conn,
            NewProjectInput {
                name: "Test Report".to_string(),
                project_type: "COMPLET".to_string(),
                client_name: "".to_string(),
                address: "".to_string(),
                notes: "".to_string(),
                reference_code: "".to_string(),
            },
        )
        .unwrap();
        let survey = list_surveys_on(&conn, proj.id).unwrap().remove(0);
        let st1 = list_survey_stations_on(&conn, survey.id).unwrap().remove(0);

        save_station_report_on(
            &mut conn,
            survey.id,
            st1.id,
            "LIBRE_HELMERT",
            2.1,
            1.4,
            3.2,
            1.0,
            0.0,
            0.0,
            &[StationResidualReportDto {
                label: "REP1".to_string(),
                known_x: 1005.0,
                known_y: 1000.0,
                known_z: 100.0,
                measured_x: 1005.002,
                measured_y: 1000.002,
                measured_z: 100.001,
                dx_mm: 2.0,
                dy_mm: 2.0,
                dxy_mm: 2.83,
                dz_mm: 1.0,
            }],
        )
        .unwrap();

        let rep = get_station_deviation_report_on(&conn, survey.id, 5.0, 10.0).unwrap();
        assert_eq!(rep.stations.len(), 1);
        assert_eq!(rep.global_status, "CONFORME");
        assert!((rep.global_max_dxy_mm - 3.2).abs() < 1e-6);

        let csv = format_station_report_csv(&rep);
        assert!(csv.contains("LIBRE_HELMERT"));
        assert!(csv.contains("RESIDU"));
        assert!(csv.contains("REP1"));
    }
}

// --- Multi-Facade Management ---

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct FacadeRecordDto {
    pub id: i64,
    pub survey_id: i64,
    pub name: String,
    pub origin_x: f64,
    pub origin_y: f64,
    pub origin_z: f64,
    pub axis_u_x: f64,
    pub axis_u_y: f64,
    pub normal_x: f64,
    pub normal_y: f64,
    pub thickness_tolerance: f64,
    pub created_at: String,
}

impl FacadeRecordDto {
    pub fn to_plane(&self) -> crate::math::FacadePlaneDto {
        crate::math::FacadePlaneDto {
            origin_x: self.origin_x,
            origin_y: self.origin_y,
            dir_x: self.axis_u_x,
            dir_y: self.axis_u_y,
            normal_x: self.normal_x,
            normal_y: self.normal_y,
        }
    }
}

pub(crate) fn list_survey_facades_on(
    conn: &Connection,
    survey_id: i64,
) -> Result<Vec<FacadeRecordDto>, String> {
    let mut stmt = conn
        .prepare(
            "SELECT id, survey_id, name, origin_x, origin_y, origin_z, axis_u_x, axis_u_y, thickness_tolerance, created_at
             FROM facades WHERE survey_id = ?1 ORDER BY id ASC",
        )
        .map_err(|e| format!("Failed to prepare list_survey_facades: {e}"))?;
    let rows = stmt
        .query_map(params![survey_id], |row| {
            let ux: f64 = row.get(6)?;
            let uy: f64 = row.get(7)?;
            Ok(FacadeRecordDto {
                id: row.get(0)?,
                survey_id: row.get(1)?,
                name: row.get(2)?,
                origin_x: row.get(3)?,
                origin_y: row.get(4)?,
                origin_z: row.get(5)?,
                axis_u_x: ux,
                axis_u_y: uy,
                normal_x: -uy,
                normal_y: ux,
                thickness_tolerance: row.get(8)?,
                created_at: row.get(9)?,
            })
        })
        .map_err(|e| format!("Failed to query facades: {e}"))?;
    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| format!("Failed to collect facades: {e}"))
}

pub fn list_survey_facades(survey_id: i64) -> Result<Vec<FacadeRecordDto>, String> {
    with_conn(|conn| list_survey_facades_on(conn, survey_id))
}

pub(crate) fn create_facade_from_points_on(
    conn: &mut Connection,
    survey_id: i64,
    name: &str,
    point_ids: &[i64],
    thickness_tolerance: f64,
) -> Result<FacadeRecordDto, String> {
    let all_pts = list_survey_points_on(conn, survey_id)?;
    let selected: Vec<&MeasuredPointDto> = point_ids
        .iter()
        .filter_map(|id| all_pts.iter().find(|p| p.observation_id == *id))
        .collect();
    let xy: Vec<(f64, f64)> = selected.iter().map(|p| (p.x, p.y)).collect();
    let plane = crate::math::fit_facade_plane(&xy)?;
    let origin_z = selected.first().map(|p| p.z).unwrap_or(0.0);
    let now = Utc::now().to_rfc3339();

    conn.execute(
        "INSERT INTO facades (survey_id, name, origin_x, origin_y, origin_z, axis_u_x, axis_u_y, thickness_tolerance, created_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
        params![
            survey_id,
            name.trim(),
            plane.origin_x,
            plane.origin_y,
            origin_z,
            plane.dir_x,
            plane.dir_y,
            thickness_tolerance.max(0.0),
            now
        ],
    )
    .map_err(|e| format!("Failed to insert facade: {e}"))?;

    let id = conn.last_insert_rowid();
    Ok(FacadeRecordDto {
        id,
        survey_id,
        name: name.trim().to_string(),
        origin_x: plane.origin_x,
        origin_y: plane.origin_y,
        origin_z,
        axis_u_x: plane.dir_x,
        axis_u_y: plane.dir_y,
        normal_x: plane.normal_x,
        normal_y: plane.normal_y,
        thickness_tolerance: thickness_tolerance.max(0.0),
        created_at: now,
    })
}

pub fn create_facade_from_points(
    survey_id: i64,
    name: String,
    point_ids: Vec<i64>,
    thickness_tolerance: f64,
) -> Result<FacadeRecordDto, String> {
    with_conn(|conn| {
        create_facade_from_points_on(conn, survey_id, &name, &point_ids, thickness_tolerance)
    })
}

pub fn rename_facade(facade_id: i64, name: String) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE facades SET name = ?1 WHERE id = ?2",
            params![name.trim(), facade_id],
        )
        .map_err(|e| format!("Failed to rename facade: {e}"))?;
        Ok(())
    })
}

pub fn update_facade_tolerance(facade_id: i64, thickness_tolerance: f64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE facades SET thickness_tolerance = ?1 WHERE id = ?2",
            params![thickness_tolerance.max(0.0), facade_id],
        )
        .map_err(|e| format!("Failed to update facade tolerance: {e}"))?;
        Ok(())
    })
}

pub fn delete_facade(facade_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute("DELETE FROM facades WHERE id = ?1", params![facade_id])
            .map_err(|e| format!("Failed to delete facade: {e}"))?;
        Ok(())
    })
}

pub fn project_survey_to_facade_by_id_on(
    conn: &Connection,
    survey_id: i64,
    facade_id: i64,
    apply_depth_filter: bool,
) -> Result<Vec<crate::math::FacadeProjectedPointDto>, String> {
    let facades = list_survey_facades_on(conn, survey_id)?;
    let fac = facades
        .into_iter()
        .find(|f| f.id == facade_id)
        .ok_or_else(|| format!("Façade #{facade_id} introuvable."))?;
    let plane = fac.to_plane();
    let pts = list_survey_points_on(conn, survey_id)?;
    let mut out = Vec::new();
    for p in pts {
        let (u, v, w) = crate::math::project_point_to_facade(&plane, p.x, p.y, p.z);
        if apply_depth_filter && fac.thickness_tolerance > 0.0 && w.abs() > fac.thickness_tolerance
        {
            continue;
        }
        out.push(crate::math::FacadeProjectedPointDto {
            observation_id: p.observation_id,
            point_number: p.point_number,
            code: p.code,
            u,
            v,
            w,
        });
    }
    Ok(out)
}

#[cfg(test)]
mod multi_facade_tests {
    use super::*;
    use std::f64::consts::FRAC_PI_2;

    #[test]
    fn test_multi_facade_and_depth_filter() {
        let mut conn = Connection::open_in_memory().unwrap();
        setup_schema(&mut conn).unwrap();
        let proj = create_project_on(
            &mut conn,
            NewProjectInput {
                name: "Multi Facade".to_string(),
                project_type: "FACADE".to_string(),
                client_name: "".to_string(),
                address: "".to_string(),
                notes: "".to_string(),
                reference_code: "".to_string(),
            },
        )
        .unwrap();
        let survey = list_surveys_on(&conn, proj.id).unwrap().remove(0);
        let st1 = list_survey_stations_on(&conn, survey.id).unwrap().remove(0);

        // North facade at Y=1010 (P1: X=1000, P2: X=1006), South facade at Y=1002 (P3: X=1000, P4: X=1006)
        let pts_data = [
            ("N1", 0.0, 10.0),
            ("N2", 0.5404195, 11.66190379),
            ("S1", 0.0, 2.0),
            ("S2", 1.24904577, 6.32455532),
        ];
        let mut ids = Vec::new();
        for (name, hz, dist) in pts_data {
            let p = add_observation_on(
                &mut conn,
                NewObservationInput {
                    project_id: proj.id,
                    survey_id: survey.id,
                    station_id: st1.id,
                    point_number: name.to_string(),
                    hz_rad: hz,
                    v_rad: FRAC_PI_2,
                    slope_dist: dist,
                    target_height: 1.5,
                    code: "2202".to_string(),
                    label: "".to_string(),
                    mode: "facade".to_string(),
                },
            )
            .unwrap();
            ids.push(p.observation_id);
        }

        let fnord = create_facade_from_points_on(
            &mut conn,
            survey.id,
            "Façade Nord",
            &[ids[0], ids[1]],
            1.5,
        )
        .unwrap();
        let fsud = create_facade_from_points_on(
            &mut conn,
            survey.id,
            "Façade Sud",
            &[ids[2], ids[3]],
            1.5,
        )
        .unwrap();

        let list = list_survey_facades_on(&conn, survey.id).unwrap();
        assert_eq!(list.len(), 2);

        // With 1.5m depth filter, Façade Nord only contains N1 & N2 (not S1/S2 which are 8m away)
        let proj_nord = project_survey_to_facade_by_id_on(&conn, survey.id, fnord.id, true).unwrap();
        assert_eq!(proj_nord.len(), 2);
        assert!(proj_nord.iter().all(|p| p.point_number.starts_with('N')));

        // Without depth filter, all 4 points are projected
        let proj_nord_all = project_survey_to_facade_by_id_on(&conn, survey.id, fnord.id, false).unwrap();
        assert_eq!(proj_nord_all.len(), 4);

        let proj_sud = project_survey_to_facade_by_id_on(&conn, survey.id, fsud.id, true).unwrap();
        assert_eq!(proj_sud.len(), 2);
        assert!(proj_sud.iter().all(|p| p.point_number.starts_with('S')));
    }

    #[test]
    fn test_station_lock_move_and_reset_to_calculated() {
        let mut conn = Connection::open_in_memory().unwrap();
        setup_schema(&mut conn).unwrap();
        let proj = create_project_on(
            &mut conn,
            NewProjectInput {
                name: "MoveStation".to_string(),
                project_type: "PLAN_2D".to_string(),
                client_name: "".to_string(),
                address: "".to_string(),
                notes: "".to_string(),
                reference_code: "".to_string(),
            },
        )
        .unwrap();
        let survey = create_survey_on(&mut conn, proj.id, "RDC", "PLAN").unwrap();
        let st = create_station_on(&mut conn, proj.id, survey.id, "S1", 100.0, 200.0, 10.0, 0.0, 1.5, true).unwrap();
        assert!(!st.is_locked);
        assert!((st.calc_x - 100.0).abs() < 1e-6);

        let pt = add_observation_on(
            &mut conn,
            NewObservationInput {
                project_id: proj.id,
                survey_id: survey.id,
                station_id: st.id,
                point_number: "P1".to_string(),
                hz_rad: 0.0,
                v_rad: FRAC_PI_2,
                slope_dist: 10.0,
                target_height: 1.5,
                code: "2102".to_string(),
                label: "".to_string(),
                mode: "plan".to_string(),
            },
        )
        .unwrap();
        assert!((pt.x - 100.0).abs() < 1e-6);
        assert!((pt.y - 210.0).abs() < 1e-6);

        // Move unlocked station -> linked point moves too
        conn.execute(
            "UPDATE stations SET x = 150.0, y = 260.0 WHERE id = ?1",
            params![st.id],
        )
        .unwrap();
        let count = recompute_station_points_on(&mut conn, st.id).unwrap();
        assert_eq!(count, 1);
        let pts = list_survey_points_on(&conn, survey.id).unwrap();
        assert!((pts[0].x - 150.0).abs() < 1e-6);
        assert!((pts[0].y - 270.0).abs() < 1e-6);

        // Reset to calculated -> returns to (100, 210)
        conn.execute(
            "UPDATE stations SET x = calc_x, y = calc_y, z = calc_z, g0_orientation = calc_g0_orientation WHERE id = ?1",
            params![st.id],
        )
        .unwrap();
        recompute_station_points_on(&mut conn, st.id).unwrap();
        let pts2 = list_survey_points_on(&conn, survey.id).unwrap();
        assert!((pts2[0].x - 100.0).abs() < 1e-6);
        assert!((pts2[0].y - 210.0).abs() < 1e-6);
    }
}
