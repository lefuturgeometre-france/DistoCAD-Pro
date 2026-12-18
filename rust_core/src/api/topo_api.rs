pub use crate::coding::{
    CadArcDto, CadLayerDto, CadPoint2D, CadPoint3D, CadPolylineDto, CadSceneDto, CadSymbolDto,
    CodingRuleDto,
};
pub use crate::db::archive::ExportedArchiveManifest;
pub use crate::db::sqlite::{
    FacadeRecordDto, StationDeviationReportDto, StationReportItemDto, StationResidualReportDto,
};
pub use crate::db::models::{
    CodingProfileDto, ManualEntityDto, MeasuredPointDto, NewObservationInput, NewProjectInput,
    ProjectDto, ProjectNoteDto, ProjectPhotoDto, StationDto, SurveyDto, UnderlayDto,
};
pub use crate::importers::dxf_importer::{DxfEntityDto, DxfVertex};
pub use crate::importers::points_importer::{ImportedPointDto, PointColumnMap};
pub use crate::math::{
    AutoMatchCandidate, AutoMatchPair, AutoMatchResult, AutoMatchSighting, FacadePlaneDto,
    FacadeProjectedPointDto, HelmertReferenceInput, HelmertResidual, HelmertResult,
    ProjectionResultDto, StakeoutResultDto,
};
use crate::coding::{default_menu_tree_json, parse_survey_coding, MenuNode};
use crate::db::{archive, sqlite};
use crate::exporters::dwg_converter::{convert_dxf_to_dwg, dwg_converter_status};
use crate::exporters::dxf_exporter::generate_dxf_string;
use crate::exporters::text_exporters::{generate_csv_string, generate_landxml_string};
use crate::importers::dxf_importer::parse_dxf;
use crate::importers::points_importer::{parse_points_text, split_rows};
use crate::math::{
    auto_match_references, compute_helmert_resection as helmert_solve,
    compute_stakeout as stakeout_solve, divide_segment, fit_facade_plane, line_intersection,
    offset_polyline, project_point_on_segment, project_point_to_facade, PolarObservation,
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

pub fn update_project_photo_caption(photo_id: i64, caption: String) -> Result<(), String> {
    sqlite::update_project_photo_caption(photo_id, &caption)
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

pub fn set_station_locked(station_id: i64, is_locked: bool) -> Result<(), String> {
    sqlite::set_station_locked(station_id, is_locked)
}

pub fn move_station_and_points(
    station_id: i64,
    new_x: f64,
    new_y: f64,
    new_z: f64,
    new_g0_orientation: f64,
) -> Result<u64, String> {
    sqlite::move_station_and_points(station_id, new_x, new_y, new_z, new_g0_orientation)
}

pub fn reset_station_to_calculated(station_id: i64) -> Result<u64, String> {
    sqlite::reset_station_to_calculated(station_id)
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
    let rules = sqlite::rules_for_survey(survey_id)?;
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
    let rules = sqlite::rules_for_survey(survey_id)?;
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
    let rules = sqlite::rules_for_survey(survey_id)?;
    let scene = parse_survey_coding(&points, &rules);
    let content = generate_landxml_string(&project_name, &points, &scene);
    std::fs::write(&output_path, &content)
        .map_err(|e| format!("Failed to write LandXML file '{output_path}': {e}"))?;
    Ok(output_path)
}

// --- Phase 5: Importers ---

pub fn parse_points_preview(text: String, separator: String) -> Vec<Vec<String>> {
    split_rows(&text, &separator)
}

#[allow(clippy::too_many_arguments)]
pub fn import_points_from_text(
    project_id: i64,
    survey_id: i64,
    station_id: i64,
    text: String,
    separator: String,
    has_header: bool,
    column_map: PointColumnMap,
    mark_reference: bool,
) -> Result<u32, String> {
    let pts = parse_points_text(&text, &separator, has_header, &column_map)?;
    sqlite::import_points(project_id, survey_id, station_id, &pts, mark_reference)
}

pub fn import_dxf_underlay(
    survey_id: i64,
    name: String,
    file_path: String,
) -> Result<UnderlayDto, String> {
    let content = std::fs::read_to_string(&file_path)
        .map_err(|e| format!("Failed to read DXF '{file_path}': {e}"))?;
    let entities = parse_dxf(&content);
    sqlite::add_underlay(survey_id, &name, &entities)
}

pub fn list_underlays(survey_id: i64) -> Result<Vec<UnderlayDto>, String> {
    sqlite::list_underlays(survey_id)
}

pub fn delete_underlay(underlay_id: i64) -> Result<(), String> {
    sqlite::delete_underlay(underlay_id)
}

pub fn mark_reference_point(observation_id: i64, is_reference: bool) -> Result<(), String> {
    sqlite::mark_reference_point(observation_id, is_reference)
}

// --- Phase 5: Stakeout & COGO ---

#[allow(clippy::too_many_arguments)]
pub fn compute_stakeout(
    station_id: i64,
    target_x: f64,
    target_y: f64,
    target_z: f64,
    hz_rad: f64,
    v_rad: f64,
    slope_dist: f64,
    target_height: f64,
    tolerance_m: f64,
) -> Result<StakeoutResultDto, String> {
    let station = sqlite::with_conn(|conn| sqlite::get_station_coords(conn, station_id))?;
    let obs = PolarObservation {
        hz_rad,
        v_rad,
        slope_dist,
        target_height,
    };
    Ok(stakeout_solve(&station, target_x, target_y, target_z, &obs, tolerance_m))
}

pub fn cogo_line_intersection(
    p1: CadPoint3D,
    p2: CadPoint3D,
    p3: CadPoint3D,
    p4: CadPoint3D,
) -> Result<CadPoint3D, String> {
    line_intersection(&p1, &p2, &p3, &p4)
        .ok_or_else(|| "Les deux droites sont parallèles.".to_string())
}

pub fn cogo_project_point(
    p: CadPoint3D,
    a: CadPoint3D,
    b: CadPoint3D,
) -> Result<ProjectionResultDto, String> {
    project_point_on_segment(&p, &a, &b)
        .ok_or_else(|| "Segment de longueur nulle.".to_string())
}

pub fn cogo_offset_polyline(
    points: Vec<CadPoint3D>,
    distance: f64,
    left: bool,
    closed: bool,
) -> Vec<CadPoint3D> {
    offset_polyline(&points, distance, left, closed)
}

pub fn cogo_divide_segment(a: CadPoint3D, b: CadPoint3D, parts: u32) -> Vec<CadPoint3D> {
    divide_segment(&a, &b, parts as usize)
}

// --- Phase 5: Coding Profiles & JSON ---

pub fn list_coding_profiles() -> Result<Vec<CodingProfileDto>, String> {
    sqlite::list_coding_profiles()
}

pub fn upsert_coding_profile(profile: CodingProfileDto) -> Result<CodingProfileDto, String> {
    sqlite::upsert_coding_profile(profile)
}

pub fn delete_coding_profile(profile_id: i64) -> Result<(), String> {
    sqlite::delete_coding_profile(profile_id)
}

pub fn set_project_coding_profile(project_id: i64, profile_id: i64) -> Result<(), String> {
    sqlite::set_project_coding_profile(project_id, profile_id)
}

pub fn get_project_coding_profile(project_id: i64) -> Result<i64, String> {
    sqlite::get_project_coding_profile(project_id)
}

pub fn export_coding_rules_json() -> Result<String, String> {
    archive::export_coding_rules_json()
}

pub fn import_coding_rules_json(json: String) -> Result<u32, String> {
    archive::import_coding_rules_json(&json)
}

// --- Phase 5: Portable Project Archive ---

pub fn export_project_bundle(
    project_id: i64,
    out_sqlite_path: String,
) -> Result<ExportedArchiveManifest, String> {
    archive::export_project_bundle(project_id, &out_sqlite_path)
}

pub fn import_project_bundle(
    src_sqlite_path: String,
    photos_dest_dir: String,
) -> Result<ProjectDto, String> {
    archive::import_project_bundle(&src_sqlite_path, &photos_dest_dir)
}

// --- Phase 6: Hierarchical Tachymeter Menu, Native DWG & Backups ---

pub fn get_tachymeter_menu_json() -> Result<String, String> {
    if let Some(saved) = sqlite::get_setting("tachymeter_menu_json")? {
        if !saved.trim().is_empty() {
            return Ok(saved);
        }
    }
    Ok(default_menu_tree_json())
}

pub fn save_tachymeter_menu_json(json: String) -> Result<(), String> {
    let parsed: Vec<MenuNode> = serde_json::from_str(&json)
        .map_err(|e| format!("JSON menu invalide : {e}"))?;
    let normalized = serde_json::to_string_pretty(&parsed)
        .map_err(|e| format!("Erreur sérialisation menu : {e}"))?;
    sqlite::set_setting("tachymeter_menu_json", &normalized)
}

pub struct DwgExportResultDto {
    pub output_path: String,
    pub engine_used: String,
    pub file_size_bytes: u64,
    pub header_version: String,
}

pub fn get_dwg_converter_status() -> String {
    dwg_converter_status()
}

pub fn export_survey_dwg(
    survey_id: i64,
    output_path: String,
    mode: String,
    decimals: u8,
    facade_plane: Option<FacadePlaneDto>,
    dwg_version: String,
    oda_override_path: Option<String>,
) -> Result<DwgExportResultDto, String> {
    let stations = sqlite::list_survey_stations(survey_id)?;
    let points = sqlite::list_survey_points(survey_id)?;
    let rules = sqlite::rules_for_survey(survey_id)?;
    let scene = parse_survey_coding(&points, &rules);
    let manual = sqlite::list_manual_entities(survey_id)?;
    let dxf = generate_dxf_string(
        &stations,
        &points,
        &manual,
        &scene,
        &mode,
        decimals as usize,
        facade_plane.as_ref(),
    );

    let temp_dir = std::env::temp_dir().join(format!("distocad_dwg_{}", std::process::id()));
    std::fs::create_dir_all(&temp_dir)
        .map_err(|e| format!("Erreur création dossier temporaire DWG : {e}"))?;
    let temp_dxf = temp_dir.join("scene.dxf");
    std::fs::write(&temp_dxf, dxf)
        .map_err(|e| format!("Erreur écriture DXF temporaire : {e}"))?;

    let conv = convert_dxf_to_dwg(
        temp_dxf.to_string_lossy().as_ref(),
        &output_path,
        &dwg_version,
        oda_override_path.as_deref(),
    );
    let _ = std::fs::remove_dir_all(&temp_dir);

    let res = conv?;
    Ok(DwgExportResultDto {
        output_path: res.output_path,
        engine_used: res.engine_used,
        file_size_bytes: res.file_size_bytes,
        header_version: res.header_version,
    })
}

pub fn backup_database_now(db_path: String) -> Result<String, String> {
    sqlite::create_rolling_backup(&db_path, 5)
}

#[allow(clippy::too_many_arguments)]
pub fn save_station_resection_report(
    survey_id: i64,
    station_id: i64,
    station_type: String,
    rms_xy_mm: f64,
    rms_z_mm: f64,
    max_dxy_mm: f64,
    scale_factor: f64,
    delta_g0_deg: f64,
    control_dist_diff_mm: f64,
    residuals: Vec<StationResidualReportDto>,
) -> Result<(), String> {
    sqlite::save_station_report(
        survey_id,
        station_id,
        &station_type,
        rms_xy_mm,
        rms_z_mm,
        max_dxy_mm,
        scale_factor,
        delta_g0_deg,
        control_dist_diff_mm,
        &residuals,
    )
}

pub fn get_station_deviation_report(
    survey_id: i64,
    warn_threshold_mm: f64,
    fail_threshold_mm: f64,
) -> Result<StationDeviationReportDto, String> {
    sqlite::get_station_deviation_report(survey_id, warn_threshold_mm, fail_threshold_mm)
}

pub fn export_station_report_csv(
    survey_id: i64,
    output_path: String,
    warn_threshold_mm: f64,
    fail_threshold_mm: f64,
) -> Result<String, String> {
    let report = sqlite::get_station_deviation_report(survey_id, warn_threshold_mm, fail_threshold_mm)?;
    let csv = sqlite::format_station_report_csv(&report);
    std::fs::write(&output_path, csv)
        .map_err(|e| format!("Failed to write station report CSV '{output_path}': {e}"))?;
    Ok(output_path)
}

// --- Multi-Facade API ---

pub fn list_survey_facades(survey_id: i64) -> Result<Vec<FacadeRecordDto>, String> {
    sqlite::list_survey_facades(survey_id)
}

pub fn create_survey_facade(
    survey_id: i64,
    name: String,
    point_ids: Vec<i64>,
    thickness_tolerance: f64,
) -> Result<FacadeRecordDto, String> {
    sqlite::create_facade_from_points(survey_id, name, point_ids, thickness_tolerance)
}

pub fn rename_survey_facade(facade_id: i64, name: String) -> Result<(), String> {
    sqlite::rename_facade(facade_id, name)
}

pub fn update_survey_facade_tolerance(
    facade_id: i64,
    thickness_tolerance: f64,
) -> Result<(), String> {
    sqlite::update_facade_tolerance(facade_id, thickness_tolerance)
}

pub fn delete_survey_facade(facade_id: i64) -> Result<(), String> {
    sqlite::delete_facade(facade_id)
}

pub fn project_survey_to_facade_by_id(
    survey_id: i64,
    facade_id: i64,
    apply_depth_filter: bool,
) -> Result<Vec<FacadeProjectedPointDto>, String> {
    sqlite::with_conn(|conn| {
        sqlite::project_survey_to_facade_by_id_on(conn, survey_id, facade_id, apply_depth_filter)
    })
}

// --- Smart Room & Plan Simple API ---

pub use crate::math::RoomMetricsDto;

pub fn compute_smart_room_metrics(room_json: String) -> Result<RoomMetricsDto, String> {
    let room: crate::math::SmartRoomDto =
        serde_json::from_str(&room_json).map_err(|e| format!("Invalid room JSON: {e}"))?;
    Ok(crate::math::compute_room_metrics(&room))
}

pub fn build_smart_room_from_shots(
    shots_json: String,
    origin_x: f64,
    origin_y: f64,
    orthogonalize: bool,
) -> Result<String, String> {
    let shots: Vec<(f64, f64)> =
        serde_json::from_str(&shots_json).map_err(|e| format!("Invalid shots JSON: {e}"))?;
    let (mut walls, closure_mm) = crate::math::build_room_from_wall_shots(&shots, origin_x, origin_y);
    if orthogonalize {
        walls = crate::math::orthogonalize_room_walls(&walls);
    }
    serde_json::to_string(&serde_json::json!({
        "walls": walls,
        "closure_error_mm": closure_mm,
    }))
    .map_err(|e| e.to_string())
}

pub fn rescale_smart_room_wall(
    walls_json: String,
    wall_index: usize,
    new_length_m: f64,
) -> Result<String, String> {
    let walls: Vec<crate::math::SmartRoomWall> =
        serde_json::from_str(&walls_json).map_err(|e| format!("Invalid walls JSON: {e}"))?;
    let rescaled = crate::math::rescale_sketch_wall(&walls, wall_index, new_length_m);
    serde_json::to_string(&rescaled).map_err(|e| e.to_string())
}

pub fn save_smart_room(
    room_id: String,
    survey_id: i64,
    name: String,
    json_data: String,
) -> Result<(), String> {
    sqlite::save_smart_room(room_id, survey_id, name, json_data)
}

pub fn list_smart_rooms(survey_id: i64) -> Result<Vec<String>, String> {
    sqlite::list_smart_rooms(survey_id)
}

pub fn delete_smart_room(room_id: String) -> Result<(), String> {
    sqlite::delete_smart_room(room_id)
}

// --- Photo Cotée Annotations API ---

pub fn save_photo_annotations(photo_id: i64, json_data: String) -> Result<(), String> {
    sqlite::save_photo_annotations(photo_id, json_data)
}

pub fn load_photo_annotations(photo_id: i64) -> Result<Option<String>, String> {
    sqlite::load_photo_annotations(photo_id)
}

// --- Partial Survey Import API ---

pub fn import_survey_points_subset(
    source_survey_id: i64,
    target_survey_id: i64,
    observation_ids: Vec<i64>,
    translate_x: f64,
    translate_y: f64,
    rotation_deg: f64,
) -> Result<i64, String> {
    sqlite::import_survey_points_subset(
        source_survey_id,
        target_survey_id,
        observation_ids,
        translate_x,
        translate_y,
        rotation_deg,
    )
}
