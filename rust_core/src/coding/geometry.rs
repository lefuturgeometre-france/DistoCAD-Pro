use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq)]
pub struct CadPoint3D {
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

/// Computes the 4 corners of a rectangle from 3 measured corners (P1, P2, P3).
/// P1->P2 defines the primary edge direction; P3 defines the perpendicular width.
pub fn rectangle_from_3_points(
    p1: &CadPoint3D,
    p2: &CadPoint3D,
    p3: &CadPoint3D,
) -> Option<[CadPoint3D; 4]> {
    let dx = p2.x - p1.x;
    let dy = p2.y - p1.y;
    let len = (dx * dx + dy * dy).sqrt();
    if len < 1e-6 {
        return None;
    }
    let ux = dx / len;
    let uy = dy / len;
    // Left-hand perpendicular unit vector
    let nx = -uy;
    let ny = ux;

    let v23x = p3.x - p2.x;
    let v23y = p3.y - p2.y;
    let width = v23x * nx + v23y * ny;
    if width.abs() < 1e-6 {
        return None;
    }

    let p3_ortho = CadPoint3D {
        x: p2.x + nx * width,
        y: p2.y + ny * width,
        z: p3.z,
    };
    let p4 = CadPoint3D {
        x: p1.x + nx * width,
        y: p1.y + ny * width,
        z: (p1.z + p3.z) * 0.5,
    };

    Some([*p1, *p2, p3_ortho, p4])
}

/// Computes the 4 corners of a rectangle from 2 points (P1, P2) and a perpendicular width.
pub fn rectangle_from_2_points(
    p1: &CadPoint3D,
    p2: &CadPoint3D,
    width: f64,
) -> Option<[CadPoint3D; 4]> {
    let dx = p2.x - p1.x;
    let dy = p2.y - p1.y;
    let len = (dx * dx + dy * dy).sqrt();
    if len < 1e-6 || width.abs() < 1e-6 {
        return None;
    }
    let nx = -dy / len;
    let ny = dx / len;

    let p3 = CadPoint3D {
        x: p2.x + nx * width,
        y: p2.y + ny * width,
        z: p2.z,
    };
    let p4 = CadPoint3D {
        x: p1.x + nx * width,
        y: p1.y + ny * width,
        z: p1.z,
    };

    Some([*p1, *p2, p3, p4])
}

/// Computes circle (cx, cy, radius) from center and a point on the circumference.
pub fn circle_from_2_points(center: &CadPoint3D, edge: &CadPoint3D) -> Option<(f64, f64, f64)> {
    let radius = ((edge.x - center.x).powi(2) + (edge.y - center.y).powi(2)).sqrt();
    if radius < 1e-6 {
        return None;
    }
    Some((center.x, center.y, radius))
}

/// Computes circle/arc (cx, cy, radius, start_angle, sweep_angle) passing through 3 points.
pub fn arc_from_3_points(
    p1: &CadPoint3D,
    p2: &CadPoint3D,
    p3: &CadPoint3D,
) -> Option<(f64, f64, f64, f64, f64)> {
    let d = 2.0 * (p1.x * (p2.y - p3.y) + p2.x * (p3.y - p1.y) + p3.x * (p1.y - p2.y));
    if d.abs() < 1e-9 {
        return None;
    }
    let p1_sq = p1.x * p1.x + p1.y * p1.y;
    let p2_sq = p2.x * p2.x + p2.y * p2.y;
    let p3_sq = p3.x * p3.x + p3.y * p3.y;

    let ux = (p1_sq * (p2.y - p3.y) + p2_sq * (p3.y - p1.y) + p3_sq * (p1.y - p2.y)) / d;
    let uy = (p1_sq * (p3.x - p2.x) + p2_sq * (p1.x - p3.x) + p3_sq * (p2.x - p1.x)) / d;
    let radius = ((p1.x - ux).powi(2) + (p1.y - uy).powi(2)).sqrt();

    let a1 = (p1.y - uy).atan2(p1.x - ux);
    let a2 = (p2.y - uy).atan2(p2.x - ux);
    let a3 = (p3.y - uy).atan2(p3.x - ux);

    let two_pi = std::f64::consts::TAU;
    let norm = |a: f64| -> f64 {
        let mut r = a % two_pi;
        if r < 0.0 {
            r += two_pi;
        }
        r
    };

    let ccw_12 = norm(a2 - a1);
    let ccw_13 = norm(a3 - a1);
    let sweep = if ccw_12 <= ccw_13 {
        ccw_13
    } else {
        ccw_13 - two_pi
    };

    Some((ux, uy, radius, a1, sweep))
}

/// Evaluates a smooth Catmull-Rom spline passing through all control points.
pub fn catmull_rom_spline(points: &[CadPoint3D], subdivisions: usize) -> Vec<CadPoint3D> {
    if points.len() < 3 || subdivisions == 0 {
        return points.to_vec();
    }

    let mut out = Vec::with_capacity((points.len() - 1) * subdivisions + 1);
    let n = points.len();

    for i in 0..(n - 1) {
        let p0 = if i == 0 { points[0] } else { points[i - 1] };
        let p1 = points[i];
        let p2 = points[i + 1];
        let p3 = if i + 2 >= n { points[n - 1] } else { points[i + 2] };

        for step in 0..subdivisions {
            let t = step as f64 / subdivisions as f64;
            let t2 = t * t;
            let t3 = t2 * t;

            let interp = |a: f64, b: f64, c: f64, d: f64| -> f64 {
                0.5 * ((2.0 * b)
                    + (-a + c) * t
                    + (2.0 * a - 5.0 * b + 4.0 * c - d) * t2
                    + (-a + 3.0 * b - 3.0 * c + d) * t3)
            };

            out.push(CadPoint3D {
                x: interp(p0.x, p1.x, p2.x, p3.x),
                y: interp(p0.y, p1.y, p2.y, p3.y),
                z: interp(p0.z, p1.z, p2.z, p3.z),
            });
        }
    }
    out.push(*points.last().unwrap());
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pt(x: f64, y: f64, z: f64) -> CadPoint3D {
        CadPoint3D { x, y, z }
    }

    #[test]
    fn test_rectangle_from_3_points() {
        let corners = rectangle_from_3_points(
            &pt(0.0, 0.0, 100.0),
            &pt(4.0, 0.0, 100.0),
            &pt(4.0, 2.0, 100.0),
        )
        .unwrap();
        assert!((corners[3].x - 0.0).abs() < 1e-6);
        assert!((corners[3].y - 2.0).abs() < 1e-6);
    }

    #[test]
    fn test_rectangle_from_2_points() {
        let corners = rectangle_from_2_points(&pt(0.0, 0.0, 100.0), &pt(2.0, 0.0, 100.0), 1.0)
            .unwrap();
        assert!((corners[2].x - 2.0).abs() < 1e-6);
        assert!((corners[2].y - 1.0).abs() < 1e-6);
        assert!((corners[3].x - 0.0).abs() < 1e-6);
        assert!((corners[3].y - 1.0).abs() < 1e-6);
    }

    #[test]
    fn test_circle_from_2_points() {
        let (cx, cy, r) =
            circle_from_2_points(&pt(10.0, 10.0, 100.0), &pt(10.5, 10.0, 100.0)).unwrap();
        assert!((cx - 10.0).abs() < 1e-6);
        assert!((cy - 10.0).abs() < 1e-6);
        assert!((r - 0.5).abs() < 1e-6);
    }

    #[test]
    fn test_arc_from_3_points() {
        let (cx, cy, r, _, _) =
            arc_from_3_points(&pt(0.0, 0.0, 0.0), &pt(1.0, 1.0, 0.0), &pt(2.0, 0.0, 0.0))
                .unwrap();
        assert!((cx - 1.0).abs() < 1e-6);
        assert!((cy - 0.0).abs() < 1e-6);
        assert!((r - 1.0).abs() < 1e-6);
    }

    #[test]
    fn test_catmull_rom_spline_passes_through_endpoints() {
        let ctrl = vec![
            pt(0.0, 0.0, 0.0),
            pt(1.0, 2.0, 0.0),
            pt(3.0, 1.0, 0.0),
            pt(4.0, 3.0, 0.0),
        ];
        let smooth = catmull_rom_spline(&ctrl, 6);
        assert_eq!(smooth.len(), 3 * 6 + 1);
        assert!((smooth.first().unwrap().x - 0.0).abs() < 1e-6);
        assert!((smooth.last().unwrap().x - 4.0).abs() < 1e-6);
    }
}
