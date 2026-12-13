pub mod auto_match;
pub mod cogo;
pub mod facade;
pub mod helmert;
pub mod polar;
pub mod smart_room;

pub use auto_match::{
    auto_match_references, AutoMatchCandidate, AutoMatchPair, AutoMatchResult, AutoMatchSighting,
};
pub use cogo::{
    compute_stakeout, divide_segment, line_intersection, offset_polyline,
    project_point_on_segment, ProjectionResultDto, StakeoutResultDto,
};
pub use facade::{fit_facade_plane, project_point_to_facade, FacadePlaneDto, FacadeProjectedPointDto};
pub use helmert::{
    compute_helmert_resection, HelmertReferenceInput, HelmertResidual, HelmertResult,
};
pub use polar::{normalize_tilt_axis_deg, polar_to_cartesian, CartesianPoint, PolarObservation, StationCoords};
pub use smart_room::{
    build_room_from_wall_shots, compute_room_metrics, orthogonalize_room_walls,
    rescale_sketch_wall, RoomMetricsDto, SmartRoomCeilingZone, SmartRoomDto, SmartRoomOpening,
    SmartRoomWall,
};
