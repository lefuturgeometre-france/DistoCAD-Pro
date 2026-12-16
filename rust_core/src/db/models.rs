use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProjectDto {
    pub id: i64,
    pub name: String,
    pub project_type: String,
    pub client_name: String,
    pub address: String,
    pub notes: String,
    pub reference_code: String,
    pub created_at: String,
    pub updated_at: String,
    pub survey_count: i64,
    pub photo_count: i64,
    pub point_count: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NewProjectInput {
    pub name: String,
    pub project_type: String,
    pub client_name: String,
    pub address: String,
    pub notes: String,
    pub reference_code: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SurveyDto {
    pub id: i64,
    pub project_id: i64,
    pub name: String,
    pub mode: String,
    pub created_at: String,
    pub point_count: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProjectPhotoDto {
    pub id: i64,
    pub project_id: i64,
    pub survey_id: Option<i64>,
    pub file_path: String,
    pub caption: String,
    pub taken_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProjectNoteDto {
    pub id: i64,
    pub project_id: i64,
    pub title: String,
    pub content: String,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StationDto {
    pub id: i64,
    pub project_id: i64,
    pub survey_id: i64,
    pub name: String,
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub g0_orientation: f64,
    pub instrument_height: f64,
    pub is_active: bool,
    pub calc_x: f64,
    pub calc_y: f64,
    pub calc_z: f64,
    pub calc_g0_orientation: f64,
    pub is_locked: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NewObservationInput {
    pub project_id: i64,
    pub survey_id: i64,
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
    pub survey_id: i64,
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
    pub is_reference_point: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ManualEntityDto {
    pub id: i64,
    pub survey_id: i64,
    pub entity_type: String,
    pub point_ids_json: String,
    pub layer_name: String,
    pub text_content: String,
    pub color: String,
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub angle_deg: f64,
    pub font_size: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UnderlayDto {
    pub id: i64,
    pub survey_id: i64,
    pub name: String,
    pub entities: Vec<crate::importers::dxf_importer::DxfEntityDto>,
}

/// id == 0 is the default (global) table; a negative id means "create a new profile".
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CodingProfileDto {
    pub id: i64,
    pub name: String,
    pub rules: Vec<crate::coding::parser::CodingRuleDto>,
}
