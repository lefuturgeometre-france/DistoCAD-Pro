use serde::{Deserialize, Serialize};
use std::f64::consts::{PI, TAU};

use crate::coding::geometry::CadPoint3D;
use crate::math::polar::{polar_to_cartesian, PolarObservation, StationCoords};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ProjectionResultDto {
    pub abscissa: f64,
    pub offset: f64,
    pub foot_x: f64,
    pub foot_y: f64,
    pub foot_z: f64,
    pub on_segment: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StakeoutResultDto {
    pub delta_hz_rad: f64,
    pub delta_hz_deg: f64,
    pub delta_hz_gon: f64,
    pub delta_dh: f64,
    pub delta_z: f64,
    pub delta_xy: f64,
    pub measured_x: f64,
    pub measured_y: f64,
    pub measured_z: f64,
    pub within_tolerance: bool,
}

pub fn normalize_pi(a: f64) -> f64 {
    let mut r = a % TAU;
    if r > PI {
        r -= TAU;
    } else if r <= -PI {
        r += TAU;
    }
    r
}

pub fn line_intersection(
    p1: &CadPoint3D,
    p2: &CadPoint3D,
    p3: &CadPoint3D,
    p4: &CadPoint3D,
) -> Option<CadPoint3D> {
    let d1x = p2.x - p1.x;
    let d1y = p2.y - p1.y;
    let d2x = p4.x - p3.x;
    let d2y = p4.y - p3.y;
    let den = d1x * d2y - d1y * d2x;
    if den.abs() < 1e-12 {
        return None;
    }
    let t = ((p3.x - p1.x) * d2y - (p3.y - p1.y) * d2x) / den;
    let u = ((p3.x - p1.x) * d1y - (p3.y - p1.y) * d1x) / den;
    let z1 = p1.z + (p2.z - p1.z) * t;
    let z2 = p3.z + (p4.z - p3.z) * u;
    Some(CadPoint3D {
        x: p1.x + d1x * t,
        y: p1.y + d1y * t,
        z: (z1 + z2) * 0.5,
    })
}

pub fn project_point_on_segment(
    p: &CadPoint3D,
    a: &CadPoint3D,
    b: &CadPoint3D,
) -> Option<ProjectionResultDto> {
    let dx = b.x - a.x;
    let dy = b.y - a.y;
    let len = (dx * dx + dy * dy).sqrt();
    if len < 1e-9 {
        return None;
    }
    let ux = dx / len;
    let uy = dy / len;
    let abscissa = (p.x - a.x) * ux + (p.y - a.y) * uy;
    let offset = (p.x - a.x) * (-uy) + (p.y - a.y) * ux;
    let t = abscissa / len;
    Some(ProjectionResultDto {
        abscissa,
        offset,
        foot_x: a.x + ux * abscissa,
        foot_y: a.y + uy * abscissa,
        foot_z: a.z + (b.z - a.z) * t,
        on_segment: (0.0..=len).contains(&abscissa),
    })
}

pub fn divide_segment(a: &CadPoint3D, b: &CadPoint3D, n: usize) -> Vec<CadPoint3D> {
    if n < 2 {
        return Vec::new();
    }
    (1..n)
        .map(|i| {
            let t = i as f64 / n as f64;
            CadPoint3D {
                x: a.x + (b.x - a.x) * t,
                y: a.y + (b.y - a.y) * t,
                z: a.z + (b.z - a.z) * t,
            }
        })
        .collect()
}

pub fn offset_polyline(
    points: &[CadPoint3D],
    distance: f64,
    left: bool,
    closed: bool,
) -> Vec<CadPoint3D> {
    let n = points.len();
    if n < 2 {
        return points.to_vec();
    }
    let d = if left { distance } else { -distance };
    let seg_count = if closed { n } else { n - 1 };
    let mut segs: Vec<(CadPoint3D, CadPoint3D)> = Vec::with_capacity(seg_count);
    for i in 0..seg_count {
        let a = &points[i];
        let b = &points[(i + 1) % n];
        let dx = b.x - a.x;
        let dy = b.y - a.y;
        let len = (dx * dx + dy * dy).sqrt();
        if len < 1e-12 {
            continue;
        }
        let nx = -dy / len * d;
        let ny = dx / len * d;
        segs.push((
            CadPoint3D { x: a.x + nx, y: a.y + ny, z: a.z },
            CadPoint3D { x: b.x + nx, y: b.y + ny, z: b.z },
        ));
    }
    if segs.is_empty() {
        return Vec::new();
    }

    let mut out = Vec::new();
    if !closed {
        out.push(segs[0].0);
    }
    let joins = if closed { segs.len() } else { segs.len() - 1 };
    for i in 0..joins {
        let s1 = &segs[i];
        let s2 = &segs[(i + 1) % segs.len()];
        match line_intersection(&s1.0, &s1.1, &s2.0, &s2.1) {
            Some(mut p) => {
                p.z = s1.1.z;
                out.push(p);
            }
            None => out.push(s1.1),
        }
    }
    if !closed {
        out.push(segs[segs.len() - 1].1);
    }
    out
}

pub fn compute_stakeout(
    station: &StationCoords,
    target_x: f64,
    target_y: f64,
    target_z: f64,
    measured: &PolarObservation,
    tolerance_m: f64,
) -> StakeoutResultDto {
    let m = polar_to_cartesian(station, measured);

    let tdx = target_x - station.x;
    let tdy = target_y - station.y;
    let design_dh = (tdx * tdx + tdy * tdy).sqrt();
    let design_bearing = tdx.atan2(tdy);
    let design_hz = design_bearing - station.g0_orientation;

    let delta_hz = normalize_pi(design_hz - measured.hz_rad);
    let delta_dh = design_dh - m.horizontal_dist;
    let delta_z = target_z - m.z;
    let delta_xy = ((m.x - target_x).powi(2) + (m.y - target_y).powi(2)).sqrt();

    StakeoutResultDto {
        delta_hz_rad: delta_hz,
        delta_hz_deg: delta_hz.to_degrees(),
        delta_hz_gon: delta_hz.to_degrees() * 400.0 / 360.0,
        delta_dh,
        delta_z,
        delta_xy,
        measured_x: m.x,
        measured_y: m.y,
        measured_z: m.z,
        within_tolerance: delta_xy <= tolerance_m && delta_z.abs() <= tolerance_m,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f64::consts::FRAC_PI_2;

    fn p(x: f64, y: f64, z: f64) -> CadPoint3D {
        CadPoint3D { x, y, z }
    }

    #[test]
    fn test_line_intersection_cross_and_parallel() {
        let i = line_intersection(&p(0.0, 0.0, 10.0), &p(4.0, 4.0, 10.0), &p(0.0, 4.0, 12.0), &p(4.0, 0.0, 12.0))
            .unwrap();
        assert!((i.x - 2.0).abs() < 1e-9 && (i.y - 2.0).abs() < 1e-9);
        assert!((i.z - 11.0).abs() < 1e-9);
        assert!(line_intersection(&p(0.0, 0.0, 0.0), &p(1.0, 0.0, 0.0), &p(0.0, 1.0, 0.0), &p(1.0, 1.0, 0.0)).is_none());
    }

    #[test]
    fn test_projection_abscissa_and_signed_offset() {
        let r = project_point_on_segment(&p(3.0, 2.0, 0.0), &p(0.0, 0.0, 0.0), &p(10.0, 0.0, 0.0)).unwrap();
        assert!((r.abscissa - 3.0).abs() < 1e-9);
        assert!((r.offset - 2.0).abs() < 1e-9);
        assert!(r.on_segment);
    }

    #[test]
    fn test_divide_segment_into_4() {
        let pts = divide_segment(&p(0.0, 0.0, 0.0), &p(8.0, 4.0, 2.0), 4);
        assert_eq!(pts.len(), 3);
        assert!((pts[0].x - 2.0).abs() < 1e-9 && (pts[2].y - 3.0).abs() < 1e-9);
    }

    #[test]
    fn test_offset_open_polyline_right_angle() {
        let line = vec![p(0.0, 0.0, 0.0), p(10.0, 0.0, 0.0), p(10.0, 10.0, 0.0)];
        let off = offset_polyline(&line, 1.0, true, false);
        assert_eq!(off.len(), 3);
        assert!((off[1].x - 9.0).abs() < 1e-9 && (off[1].y - 1.0).abs() < 1e-9);
    }

    #[test]
    fn test_stakeout_directions() {
        let st = StationCoords { x: 1000.0, y: 1000.0, z: 100.0, g0_orientation: 0.0, instrument_height: 1.5 };
        let obs = PolarObservation {
            hz_rad: 80f64.to_radians(),
            v_rad: FRAC_PI_2,
            slope_dist: 9.0,
            target_height: 1.53,
        };
        let r = compute_stakeout(&st, 1010.0, 1000.0, 100.0, &obs, 0.005);
        assert!((r.delta_hz_deg - 10.0).abs() < 1e-6);
        assert!((r.delta_dh - 1.0).abs() < 1e-6);
        assert!((r.delta_z - 0.03).abs() < 1e-6);
        assert!(!r.within_tolerance);
    }
}

