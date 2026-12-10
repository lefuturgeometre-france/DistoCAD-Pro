pub use crate::db::models::{MeasuredPointDto, NewObservationInput, ProjectDto, StationDto};
use crate::db::sqlite;

pub fn init_database(db_path: String) -> Result<(), String> {
    sqlite::init_database(&db_path)
}

pub fn create_project(name: String) -> Result<ProjectDto, String> {
    sqlite::create_project(&name)
}

pub fn list_projects() -> Result<Vec<ProjectDto>, String> {
    sqlite::list_projects()
}

#[allow(clippy::too_many_arguments)]
pub fn create_station(
    project_id: i64,
    name: String,
    x: f64,
    y: f64,
    z: f64,
    g0_orientation: f64,
    instrument_height: f64,
    set_active: bool,
) -> Result<StationDto, String> {
    sqlite::create_station(
        project_id,
        &name,
        x,
        y,
        z,
        g0_orientation,
        instrument_height,
        set_active,
    )
}

pub fn list_stations(project_id: i64) -> Result<Vec<StationDto>, String> {
    sqlite::list_stations(project_id)
}

pub fn set_active_station(project_id: i64, station_id: i64) -> Result<(), String> {
    sqlite::set_active_station(project_id, station_id)
}

pub fn add_observation(input: NewObservationInput) -> Result<MeasuredPointDto, String> {
    sqlite::add_observation(input)
}

pub fn list_project_points(project_id: i64) -> Result<Vec<MeasuredPointDto>, String> {
    sqlite::list_project_points(project_id)
}

pub fn recompute_station_points(station_id: i64) -> Result<u64, String> {
    sqlite::recompute_station_points(station_id)
}

pub fn get_next_point_number(project_id: i64) -> Result<String, String> {
    sqlite::get_next_point_number(project_id)
}

pub fn delete_observation(observation_id: i64) -> Result<(), String> {
    sqlite::delete_observation(observation_id)
}
