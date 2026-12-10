pub use crate::coding::{
    CadArcDto, CadLayerDto, CadPoint2D, CadPolylineDto, CadSceneDto, CadSymbolDto, CodingRuleDto,
};
pub use crate::db::models::{
    ManualEntityDto, MeasuredPointDto, NewObservationInput, NewProjectInput, ProjectDto,
    ProjectNoteDto, ProjectPhotoDto, StationDto, SurveyDto,
};
pub use crate::math::{
    AutoMatchCandidate, AutoMatchPair, AutoMatchResult, AutoMatchSighting, FacadePlaneDto,
    FacadeProjectedPointDto, HelmertReferenceInput, HelmertResidual, HelmertResult,
};
use crate::coding::parse_survey_coding;
use crate::db::sqlite;
use crate::exporters::dxf_exporter::generate_dxf_string;
use crate::exporters::text_exporters::{generate_csv_string, generate_landxml_string};
use crate::math::{
    auto_match_references, compute_helmert_resection as helmert_solve, fit_facade_plane,
    project_point_to_facade,
};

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

pub fn update_observation_coding(
    observation_id: i64,
    code: String,
    label: String,
    is_reference_point: bool,
) -> Result<(), String> {
    sqlite::update_observation_coding(observation_id, &code, &label, is_reference_point)
}

pub fn update_station_orientation(station_id: i64, g0_orientation: f64) -> Result<u64, String> {
    sqlite::update_station_orientation(station_id, g0_orientation)
}

pub fn list_manual_entities(survey_id: i64) -> Result<Vec<ManualEntityDto>, String> {
    sqlite::list_manual_entities(survey_id)
}

#[allow(clippy::too_many_arguments)]
pub fn add_manual_entity(
    survey_id: i64,
    entity_type: String,
    point_ids_json: String,
    layer_name: String,
    text_content: String,
    color: String,
    x: f64,
    y: f64,
    z: f64,
    angle_deg: f64,
    font_size: f64,
) -> Result<ManualEntityDto, String> {
    sqlite::add_manual_entity(
        survey_id,
        &entity_type,
        &point_ids_json,
        &layer_name,
        &text_content,
        &color,
        x,
        y,
        z,
        angle_deg,
        font_size,
    )
}

#[allow(clippy::too_many_arguments)]
pub fn add_manual_point(
    project_id: i64,
    survey_id: i64,
    station_id: i64,
    point_number: String,
    x: f64,
    y: f64,
    z: f64,
    code: String,
    label: String,
) -> Result<MeasuredPointDto, String> {
    sqlite::add_manual_point(
        project_id,
        survey_id,
        station_id,
        &point_number,
        x,
        y,
        z,
        &code,
        &label,
    )
}

pub fn delete_manual_entity(entity_id: i64) -> Result<(), String> {
    sqlite::delete_manual_entity(entity_id)
}

pub fn auto_match_survey_references(
    survey_id: i64,
    sightings: Vec<AutoMatchSighting>,
    instrument_height: f64,
    tolerance_m: f64,
) -> Result<AutoMatchResult, String> {
    let points = sqlite::list_survey_points(survey_id)?;
    let ref_points: Vec<&MeasuredPointDto> =
        points.iter().filter(|p| p.is_reference_point).collect();
    let pool: Vec<&MeasuredPointDto> = if ref_points.len() >= 3 {
        ref_points
    } else {
        points.iter().collect()
    };

    let candidates: Vec<AutoMatchCandidate> = pool
        .into_iter()
        .map(|p| AutoMatchCandidate {
            point_id: p.observation_id,
            point_number: p.point_number.clone(),
            x: p.x,
            y: p.y,
            z: p.z,
        })
        .collect();

    auto_match_references(&candidates, &sightings, instrument_height, tolerance_m)
}

pub fn fit_facade_plane_from_points(
    survey_id: i64,
    point_ids: Vec<i64>,
) -> Result<FacadePlaneDto, String> {
    let points = sqlite::list_survey_points(survey_id)?;
    let coords: Vec<(f64, f64)> = point_ids
        .iter()
        .filter_map(|id| points.iter().find(|p| p.observation_id == *id))
        .map(|p| (p.x, p.y))
        .collect();
    fit_facade_plane(&coords)
}

pub fn project_survey_to_facade(
    survey_id: i64,
    plane: FacadePlaneDto,
) -> Result<Vec<FacadeProjectedPointDto>, String> {
    let points = sqlite::list_survey_points(survey_id)?;
    Ok(points
        .into_iter()
        .map(|p| {
            let (u, v, w) = project_point_to_facade(&plane, p.x, p.y, p.z);
            FacadeProjectedPointDto {
                observation_id: p.observation_id,
                point_number: p.point_number,
                code: p.code,
                u,
                v,
                w,
            }
        })
        .collect())
}

pub fn export_survey_dxf(
    survey_id: i64,
    output_path: String,
    mode: String,
    decimals: u32,
    facade_plane: Option<FacadePlaneDto>,
) -> Result<String, String> {
    let stations = sqlite::list_survey_stations(survey_id)?;
    let points = sqlite::list_survey_points(survey_id)?;
    let manual = sqlite::list_manual_entities(survey_id)?;
    let rules = sqlite::list_coding_rules()?;
    let scene = parse_survey_coding(&points, &rules);
    let content = generate_dxf_string(
        &stations,
        &points,
        &manual,
        &scene,
        &mode,
        decimals as usize,
        facade_plane.as_ref(),
    );
    std::fs::write(&output_path, &content)
        .map_err(|e| format!("Failed to write DXF file '{output_path}': {e}"))?;
    Ok(output_path)
}

pub fn export_survey_csv(
    survey_id: i64,
    output_path: String,
    separator: String,
    columns: Vec<String>,
) -> Result<String, String> {
    let stations = sqlite::list_survey_stations(survey_id)?;
    let points = sqlite::list_survey_points(survey_id)?;
    let content = generate_csv_string(&stations, &points, &separator, &columns);
    std::fs::write(&output_path, &content)
        .map_err(|e| format!("Failed to write CSV/TXT file '{output_path}': {e}"))?;
    Ok(output_path)
}

pub fn export_survey_landxml(
    project_name: String,
    survey_id: i64,
    output_path: String,
) -> Result<String, String> {
    let points = sqlite::list_survey_points(survey_id)?;
    let rules = sqlite::list_coding_rules()?;
    let scene = parse_survey_coding(&points, &rules);
    let content = generate_landxml_string(&project_name, &points, &scene);
    std::fs::write(&output_path, &content)
        .map_err(|e| format!("Failed to write LandXML file '{output_path}': {e}"))?;
    Ok(output_path)
}
