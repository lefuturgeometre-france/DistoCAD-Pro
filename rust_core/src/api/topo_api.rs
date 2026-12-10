pub use crate::coding::{
    CadArcDto, CadLayerDto, CadPoint2D, CadPolylineDto, CadSceneDto, CadSymbolDto, CodingRuleDto,
};
pub use crate::db::models::{
    MeasuredPointDto, NewObservationInput, NewProjectInput, ProjectDto, ProjectNoteDto,
    ProjectPhotoDto, StationDto, SurveyDto,
};
pub use crate::math::{HelmertReferenceInput, HelmertResidual, HelmertResult};
use crate::coding::parse_survey_coding;
use crate::db::sqlite;
use crate::math::compute_helmert_resection as helmert_solve;

pub fn init_database(db_path: String) -> Result<(), String> {
    sqlite::init_database(&db_path)
}

pub fn create_project(input: NewProjectInput) -> Result<ProjectDto, String> {
    sqlite::create_project(input)
}

pub fn list_projects() -> Result<Vec<ProjectDto>, String> {
    sqlite::list_projects()
}

pub fn update_project_info(
    project_id: i64,
    name: String,
    project_type: String,
    client_name: String,
    address: String,
    notes: String,
    reference_code: String,
) -> Result<ProjectDto, String> {
    sqlite::update_project_info(
        project_id,
        &name,
        &project_type,
        &client_name,
        &address,
        &notes,
        &reference_code,
    )
}

pub fn duplicate_project(project_id: i64, new_name: String) -> Result<ProjectDto, String> {
    sqlite::duplicate_project(project_id, &new_name)
}

pub fn delete_project(project_id: i64) -> Result<(), String> {
    sqlite::delete_project(project_id)
}

pub fn create_survey(project_id: i64, name: String, mode: String) -> Result<SurveyDto, String> {
    sqlite::create_survey(project_id, &name, &mode)
}

pub fn list_surveys(project_id: i64) -> Result<Vec<SurveyDto>, String> {
    sqlite::list_surveys(project_id)
}

pub fn delete_survey(survey_id: i64) -> Result<(), String> {
    sqlite::delete_survey(survey_id)
}

pub fn list_project_photos(project_id: i64) -> Result<Vec<ProjectPhotoDto>, String> {
    sqlite::list_project_photos(project_id)
}

pub fn add_project_photo(
    project_id: i64,
    survey_id: Option<i64>,
    file_path: String,
    caption: String,
) -> Result<ProjectPhotoDto, String> {
    sqlite::add_project_photo(project_id, survey_id, &file_path, &caption)
}

pub fn delete_project_photo(photo_id: i64) -> Result<(), String> {
    sqlite::delete_project_photo(photo_id)
}

pub fn list_project_notes(project_id: i64) -> Result<Vec<ProjectNoteDto>, String> {
    sqlite::list_project_notes(project_id)
}

pub fn add_project_note(
    project_id: i64,
    title: String,
    content: String,
) -> Result<ProjectNoteDto, String> {
    sqlite::add_project_note(project_id, &title, &content)
}

pub fn update_project_note(
    note_id: i64,
    title: String,
    content: String,
) -> Result<ProjectNoteDto, String> {
    sqlite::update_project_note(note_id, &title, &content)
}

pub fn delete_project_note(note_id: i64) -> Result<(), String> {
    sqlite::delete_project_note(note_id)
}

#[allow(clippy::too_many_arguments)]
pub fn create_station(
    project_id: i64,
    survey_id: i64,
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
        survey_id,
        &name,
        x,
        y,
        z,
        g0_orientation,
        instrument_height,
        set_active,
    )
}

pub fn list_survey_stations(survey_id: i64) -> Result<Vec<StationDto>, String> {
    sqlite::list_survey_stations(survey_id)
}

pub fn set_active_station(survey_id: i64, station_id: i64) -> Result<(), String> {
    sqlite::set_active_station(survey_id, station_id)
}

pub fn add_observation(input: NewObservationInput) -> Result<MeasuredPointDto, String> {
    sqlite::add_observation(input)
}

pub fn list_survey_points(survey_id: i64) -> Result<Vec<MeasuredPointDto>, String> {
    sqlite::list_survey_points(survey_id)
}

pub fn recompute_station_points(station_id: i64) -> Result<u64, String> {
    sqlite::recompute_station_points(station_id)
}

pub fn get_next_point_number(survey_id: i64) -> Result<String, String> {
    sqlite::get_next_point_number(survey_id)
}

pub fn delete_observation(observation_id: i64) -> Result<(), String> {
    sqlite::delete_observation(observation_id)
}

pub fn compute_helmert_resection(
    references: Vec<HelmertReferenceInput>,
    instrument_height: f64,
    use_scale: bool,
) -> Result<HelmertResult, String> {
    helmert_solve(&references, instrument_height, use_scale)
}

pub fn list_coding_rules() -> Result<Vec<CodingRuleDto>, String> {
    sqlite::list_coding_rules()
}

pub fn upsert_coding_rule(rule: CodingRuleDto) -> Result<(), String> {
    sqlite::upsert_coding_rule(rule)
}

pub fn build_survey_cad_scene(survey_id: i64) -> Result<CadSceneDto, String> {
    let points = sqlite::list_survey_points(survey_id)?;
    let rules = sqlite::list_coding_rules()?;
    Ok(parse_survey_coding(&points, &rules))
}
