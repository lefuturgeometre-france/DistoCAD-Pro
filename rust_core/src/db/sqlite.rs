use std::path::Path;
use std::sync::{Mutex, OnceLock};

use chrono::Utc;
use rusqlite::{params, Connection};

use crate::db::models::{MeasuredPointDto, NewObservationInput, ProjectDto, StationDto};
use crate::math::{polar_to_cartesian, PolarObservation, StationCoords};

static DB_CONN: OnceLock<Mutex<Option<Connection>>> = OnceLock::new();

fn conn_mutex() -> &'static Mutex<Option<Connection>> {
    DB_CONN.get_or_init(|| Mutex::new(None))
}

fn with_conn<F, R>(f: F) -> Result<R, String>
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

    let conn = Connection::open(db_path).map_err(|e| format!("Failed to open SQLite db: {e}"))?;
    setup_schema(&conn)?;

    let mut guard = conn_mutex()
        .lock()
        .map_err(|e| format!("Database mutex poisoned: {e}"))?;
    *guard = Some(conn);
    Ok(())
}

fn setup_schema(conn: &Connection) -> Result<(), String> {
    conn.execute_batch(
        "
        PRAGMA foreign_keys = ON;

        CREATE TABLE IF NOT EXISTS projects (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS stations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            x REAL NOT NULL,
            y REAL NOT NULL,
            z REAL NOT NULL,
            g0_orientation REAL NOT NULL DEFAULT 0.0,
            instrument_height REAL NOT NULL DEFAULT 1.50,
            is_active INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY (project_id) REFERENCES projects(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS observations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            project_id INTEGER NOT NULL,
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
        ",
    )
    .map_err(|e| format!("Failed to initialize SQLite schema: {e}"))
}

pub fn create_project(name: &str) -> Result<ProjectDto, String> {
    with_conn(|conn| create_project_on(conn, name))
}

fn create_project_on(conn: &mut Connection, name: &str) -> Result<ProjectDto, String> {
    let now = Utc::now().to_rfc3339();
    conn.execute(
        "INSERT INTO projects (name, created_at, updated_at) VALUES (?1, ?2, ?3)",
        params![name, now, now],
    )
    .map_err(|e| format!("Failed to insert project: {e}"))?;
    let project_id = conn.last_insert_rowid();

    // Create default active station S1 at (1000.00, 1000.00, 100.00)
    create_station_on(conn, project_id, "S1", 1000.0, 1000.0, 100.0, 0.0, 1.50, true)?;

    Ok(ProjectDto {
        id: project_id,
        name: name.to_string(),
        created_at: now.clone(),
        updated_at: now,
    })
}

pub fn list_projects() -> Result<Vec<ProjectDto>, String> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare("SELECT id, name, created_at, updated_at FROM projects ORDER BY id DESC")
            .map_err(|e| format!("Failed to prepare list_projects: {e}"))?;
        let rows = stmt
            .query_map([], |row| {
                Ok(ProjectDto {
                    id: row.get(0)?,
                    name: row.get(1)?,
                    created_at: row.get(2)?,
                    updated_at: row.get(3)?,
                })
            })
            .map_err(|e| format!("Failed to query projects: {e}"))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to read project row: {e}"))
    })
}

pub fn create_station(
    project_id: i64,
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
fn create_station_on(
    conn: &mut Connection,
    project_id: i64,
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
            "UPDATE stations SET is_active = 0 WHERE project_id = ?1",
            params![project_id],
        )
        .map_err(|e| format!("Failed to clear active station: {e}"))?;
    }

    conn.execute(
        "INSERT INTO stations (project_id, name, x, y, z, g0_orientation, instrument_height, is_active)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
        params![
            project_id,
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
        name: name.to_string(),
        x,
        y,
        z,
        g0_orientation,
        instrument_height,
        is_active: set_active,
    })
}

pub fn list_stations(project_id: i64) -> Result<Vec<StationDto>, String> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT id, project_id, name, x, y, z, g0_orientation, instrument_height, is_active
                 FROM stations WHERE project_id = ?1 ORDER BY id ASC",
            )
            .map_err(|e| format!("Failed to prepare list_stations: {e}"))?;
        let rows = stmt
            .query_map(params![project_id], |row| {
                let active_int: i64 = row.get(8)?;
                Ok(StationDto {
                    id: row.get(0)?,
                    project_id: row.get(1)?,
                    name: row.get(2)?,
                    x: row.get(3)?,
                    y: row.get(4)?,
                    z: row.get(5)?,
                    g0_orientation: row.get(6)?,
                    instrument_height: row.get(7)?,
                    is_active: active_int != 0,
                })
            })
            .map_err(|e| format!("Failed to query stations: {e}"))?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to read station row: {e}"))
    })
}

pub fn set_active_station(project_id: i64, station_id: i64) -> Result<(), String> {
    with_conn(|conn| {
        conn.execute(
            "UPDATE stations SET is_active = 0 WHERE project_id = ?1",
            params![project_id],
        )
        .map_err(|e| format!("Failed to deactivate stations: {e}"))?;
        conn.execute(
            "UPDATE stations SET is_active = 1 WHERE id = ?1 AND project_id = ?2",
            params![station_id, project_id],
        )
        .map_err(|e| format!("Failed to activate station: {e}"))?;
        Ok(())
    })
}

pub fn add_observation(input: NewObservationInput) -> Result<MeasuredPointDto, String> {
    with_conn(|conn| add_observation_on(conn, input))
}

fn add_observation_on(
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
            project_id, station_id, point_number, hz_rad, v_rad, slope_dist,
            target_height, code, label, mode, timestamp
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
        params![
            input.project_id,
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
    })
}

fn get_station_coords(conn: &Connection, station_id: i64) -> Result<StationCoords, String> {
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

pub fn list_project_points(project_id: i64) -> Result<Vec<MeasuredPointDto>, String> {
    with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT o.id, o.project_id, o.station_id, o.point_number,
                        o.hz_rad, o.v_rad, o.slope_dist, o.target_height,
                        o.code, o.label, o.mode, o.timestamp,
                        c.x, c.y, c.z
                 FROM observations o
                 INNER JOIN computed_points c ON c.observation_id = o.id
                 WHERE o.project_id = ?1
                 ORDER BY o.id ASC",
            )
            .map_err(|e| format!("Failed to prepare list_project_points: {e}"))?;

        let rows = stmt
            .query_map(params![project_id], |row| {
                Ok(MeasuredPointDto {
                    observation_id: row.get(0)?,
                    project_id: row.get(1)?,
                    station_id: row.get(2)?,
                    point_number: row.get(3)?,
                    hz_rad: row.get(4)?,
                    v_rad: row.get(5)?,
                    slope_dist: row.get(6)?,
                    target_height: row.get(7)?,
                    code: row.get(8)?,
                    label: row.get(9)?,
                    mode: row.get(10)?,
                    timestamp: row.get(11)?,
                    x: row.get(12)?,
                    y: row.get(13)?,
                    z: row.get(14)?,
                })
            })
            .map_err(|e| format!("Failed to query project points: {e}"))?;

        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| format!("Failed to read point row: {e}"))
    })
}

pub fn recompute_station_points(station_id: i64) -> Result<u64, String> {
    with_conn(|conn| {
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
    })
}

pub fn get_next_point_number(project_id: i64) -> Result<String, String> {
    with_conn(|conn| {
        let count: i64 = conn
            .query_row(
                "SELECT COUNT(*) FROM observations WHERE project_id = ?1",
                params![project_id],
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

#[cfg(test)]
mod tests {
    use super::*;
    use std::f64::consts::FRAC_PI_2;

    #[test]
    fn test_sqlite_workflow_and_recompute() {
        let mut conn = Connection::open_in_memory().unwrap();
        setup_schema(&conn).unwrap();

        let project = create_project_on(&mut conn, "Chantier Test").unwrap();
        assert_eq!(project.name, "Chantier Test");

        let obs = NewObservationInput {
            project_id: project.id,
            station_id: 1,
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
}
