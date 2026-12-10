use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProjectDto {
    pub id: i64,
    pub name: String,
    pub created_at: String,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StationDto {
    pub id: i64,
    pub project_id: i64,
    pub name: String,
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub g0_orientation: f64,
    pub instrument_height: f64,
    pub is_active: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NewObservationInput {
    pub project_id: i64,
    pub station_id: i64,
    pub point_number: String,
    pub hz_rad: f64,
    pub v_rad: f64,
    pub slope_dist: f64,
    pub target_height: f64,
    pub code: String,
    pub label: String,
    pub mode: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MeasuredPointDto {
    pub observation_id: i64,
    pub project_id: i64,
    pub station_id: i64,
    pub point_number: String,
    pub hz_rad: f64,
    pub v_rad: f64,
    pub slope_dist: f64,
    pub target_height: f64,
    pub code: String,
    pub label: String,
    pub mode: String,
    pub timestamp: String,
    pub x: f64,
    pub y: f64,
    pub z: f64,
}
