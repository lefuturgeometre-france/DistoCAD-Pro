use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FacadePlaneDto {
    pub origin_x: f64,
    pub origin_y: f64,
    pub dir_x: f64,
    pub dir_y: f64,
    pub normal_x: f64,
    pub normal_y: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FacadeProjectedPointDto {
    pub observation_id: i64,
    pub point_number: String,
    pub code: String,
    pub u: f64,
    pub v: f64,
    pub w: f64,
}

/// Fits a vertical facade plane from >= 2 points (exact line for 2 points, least-squares PCA for N > 2).
pub fn fit_facade_plane(points_xy: &[(f64, f64)]) -> Result<FacadePlaneDto, String> {
    if points_xy.len() < 2 {
        return Err("Un plan de façade nécessite au moins 2 points.".to_string());
    }

    if points_xy.len() == 2 {
        let (x1, y1) = points_xy[0];
        let (x2, y2) = points_xy[1];
        let dx = x2 - x1;
        let dy = y2 - y1;
        let len = (dx * dx + dy * dy).sqrt();
        if len < 1e-6 {
            return Err("Les 2 points de façade sont confondus.".to_string());
        }
        let ux = dx / len;
        let uy = dy / len;
        return Ok(FacadePlaneDto {
            origin_x: x1,
            origin_y: y1,
            dir_x: ux,
            dir_y: uy,
            normal_x: -uy,
            normal_y: ux,
        });
    }

    let n = points_xy.len() as f64;
    let mx = points_xy.iter().map(|p| p.0).sum::<f64>() / n;
    let my = points_xy.iter().map(|p| p.1).sum::<f64>() / n;

    let mut sxx = 0.0;
    let mut syy = 0.0;
    let mut sxy = 0.0;
    for (x, y) in points_xy {
        let dx = x - mx;
        let dy = y - my;
        sxx += dx * dx;
        syy += dy * dy;
        sxy += dx * dy;
    }

    // Principal eigenvector angle: 0.5 * atan2(2*sxy, sxx - syy)
    let theta = 0.5 * (2.0 * sxy).atan2(sxx - syy);
    let mut ux = theta.cos();
    let mut uy = theta.sin();

    // Orient consistently from first point toward last point
    let (fx, fy) = points_xy.first().unwrap();
    let (lx, ly) = points_xy.last().unwrap();
    if (lx - fx) * ux + (ly - fy) * uy < 0.0 {
        ux = -ux;
        uy = -uy;
    }

    // Set origin at projection of first point onto the fitted line
    let proj0 = (fx - mx) * ux + (fy - my) * uy;
    let ox = mx + proj0 * ux;
    let oy = my + proj0 * uy;

    Ok(FacadePlaneDto {
        origin_x: ox,
        origin_y: oy,
        dir_x: ux,
        dir_y: uy,
        normal_x: -uy,
        normal_y: ux,
    })
}

/// Projects a 3D point (x, y, z) onto the facade plane -> (U, V=Z, W=depth).
pub fn project_point_to_facade(plane: &FacadePlaneDto, x: f64, y: f64, z: f64) -> (f64, f64, f64) {
    let dx = x - plane.origin_x;
    let dy = y - plane.origin_y;
    let u = dx * plane.dir_x + dy * plane.dir_y;
    let v = z;
    let w = dx * plane.normal_x + dy * plane.normal_y;
    (u, v, w)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_facade_2_points_and_projection() {
        let plane = fit_facade_plane(&[(10.0, 20.0), (16.0, 20.0)]).unwrap();
        let (u, v, w) = project_point_to_facade(&plane, 13.0, 22.5, 103.2);
        assert!((u - 3.0).abs() < 1e-6);
        assert!((v - 103.2).abs() < 1e-6);
        assert!((w - 2.5).abs() < 1e-6);
    }

    #[test]
    fn test_facade_least_squares_fit() {
        let pts = vec![(0.0, 0.01), (2.0, -0.01), (4.0, 0.0), (6.0, 0.0)];
        let plane = fit_facade_plane(&pts).unwrap();
        assert!(plane.dir_x.abs() > 0.999);
        assert!(plane.dir_y.abs() < 0.01);
    }
}
