/// Station coordinates and orientation parameters for polar-to-cartesian conversion.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct StationCoords {
    pub x: f64,
    pub y: f64,
    pub z: f64,
    /// G0 orientation constant in radians.
    pub g0_orientation: f64,
    /// Instrument height (hi) in meters.
    pub instrument_height: f64,
}

/// Raw polar observation from the total station / DISTO 3D.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PolarObservation {
    /// Horizontal angle (Hz) in radians, clockwise from station zero.
    pub hz_rad: f64,
    /// Vertical zenithal angle (V) in radians (PI/2 = horizontal, 0 = zenith).
    pub v_rad: f64,
    /// Slope distance (Di) in meters.
    pub slope_dist: f64,
    /// Target / prism height (ht) in meters.
    pub target_height: f64,
}

/// Computed 3D Cartesian coordinates and intermediate geometric values.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CartesianPoint {
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub horizontal_dist: f64,
    pub bearing_rad: f64,
}

/// Converts a 3D polar observation into Cartesian coordinates (X, Y, Z).
///
/// Formulas:
/// - Bearing: `G = G0 + Hz`
/// - Horizontal distance: `Dh = Di * sin(V)`
/// - `X = Xs + Dh * sin(G)`
/// - `Y = Ys + Dh * cos(G)`
/// - `Z = Zs + hi + Di * cos(V) - ht`
pub fn polar_to_cartesian(station: &StationCoords, obs: &PolarObservation) -> CartesianPoint {
    let g = station.g0_orientation + obs.hz_rad;
    let dh = obs.slope_dist * obs.v_rad.sin();
    let x = station.x + dh * g.sin();
    let y = station.y + dh * g.cos();
    let z = station.z + station.instrument_height + obs.slope_dist * obs.v_rad.cos() - obs.target_height;

    CartesianPoint {
        x,
        y,
        z,
        horizontal_dist: dh,
        bearing_rad: g,
    }
}

/// Normalizes a P2P tilt/inclination angle (degrees) so horizontal is centered at 0.0°
/// whether the device reports 0°-centered elevation or ±90°-centered zenithal/nadir frames.
pub fn normalize_tilt_axis_deg(angle_deg: f64) -> f64 {
    if !angle_deg.is_finite() {
        return 0.0;
    }
    let mut a = angle_deg % 360.0;
    if a > 180.0 {
        a -= 360.0;
    }
    if a < -180.0 {
        a += 360.0;
    }
    if (45.0..=135.0).contains(&a) {
        a - 90.0
    } else if (-135.0..=-45.0).contains(&a) {
        a + 90.0
    } else {
        a
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::f64::consts::{FRAC_PI_2, FRAC_PI_4, PI};

    fn approx_eq(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-6
    }

    fn default_station() -> StationCoords {
        StationCoords {
            x: 1000.0,
            y: 1000.0,
            z: 100.0,
            g0_orientation: 0.0,
            instrument_height: 1.50,
        }
    }

    #[test]
    fn test_horizontal_sighting_north() {
        let station = default_station();
        let obs = PolarObservation {
            hz_rad: 0.0,
            v_rad: FRAC_PI_2,
            slope_dist: 10.0,
            target_height: 1.50,
        };
        let pt = polar_to_cartesian(&station, &obs);
        assert!(approx_eq(pt.x, 1000.0), "expected X=1000, got {}", pt.x);
        assert!(approx_eq(pt.y, 1010.0), "expected Y=1010, got {}", pt.y);
        assert!(approx_eq(pt.z, 100.0), "expected Z=100, got {}", pt.z);
        assert!(approx_eq(pt.horizontal_dist, 10.0));
    }

    #[test]
    fn test_horizontal_sighting_east() {
        let station = default_station();
        let obs = PolarObservation {
            hz_rad: FRAC_PI_2,
            v_rad: FRAC_PI_2,
            slope_dist: 25.0,
            target_height: 1.50,
        };
        let pt = polar_to_cartesian(&station, &obs);
        assert!(approx_eq(pt.x, 1025.0), "expected X=1025, got {}", pt.x);
        assert!(approx_eq(pt.y, 1000.0), "expected Y=1000, got {}", pt.y);
        assert!(approx_eq(pt.z, 100.0), "expected Z=100, got {}", pt.z);
    }

    #[test]
    fn test_inclined_sighting_45_deg() {
        let station = StationCoords {
            x: 1000.0,
            y: 1000.0,
            z: 100.0,
            g0_orientation: 0.0,
            instrument_height: 1.60,
        };
        let obs = PolarObservation {
            hz_rad: 0.0,
            v_rad: FRAC_PI_4,
            slope_dist: 10.0,
            target_height: 1.20,
        };
        let pt = polar_to_cartesian(&station, &obs);
        let expected_dh = 10.0 * FRAC_PI_4.sin();
        let expected_z = 100.0 + 1.60 + 10.0 * FRAC_PI_4.cos() - 1.20;
        assert!(approx_eq(pt.x, 1000.0));
        assert!(approx_eq(pt.y, 1000.0 + expected_dh));
        assert!(approx_eq(pt.z, expected_z));
        assert!(approx_eq(pt.horizontal_dist, expected_dh));
    }

    #[test]
    fn test_station_g0_orientation_offset() {
        let mut station = default_station();
        station.g0_orientation = FRAC_PI_2; // 90 deg (East)
        let obs = PolarObservation {
            hz_rad: FRAC_PI_2, // +90 deg -> total bearing = 180 deg (South)
            v_rad: FRAC_PI_2,
            slope_dist: 15.0,
            target_height: 1.50,
        };
        let pt = polar_to_cartesian(&station, &obs);
        assert!(approx_eq(pt.bearing_rad, PI));
        assert!(approx_eq(pt.x, 1000.0));
        assert!(approx_eq(pt.y, 985.0));
        assert!(approx_eq(pt.z, 100.0));
    }

    #[test]
    fn test_normalize_tilt_axis_deg_handles_zero_and_90_offsets() {
        assert!(approx_eq(normalize_tilt_axis_deg(0.0), 0.0));
        assert!(approx_eq(normalize_tilt_axis_deg(1.25), 1.25));
        assert!(approx_eq(normalize_tilt_axis_deg(-2.4), -2.4));
        assert!(approx_eq(normalize_tilt_axis_deg(90.0), 0.0));
        assert!(approx_eq(normalize_tilt_axis_deg(91.5), 1.5));
        assert!(approx_eq(normalize_tilt_axis_deg(-90.0), 0.0));
        assert!(approx_eq(normalize_tilt_axis_deg(-88.75), 1.25));
        assert!(approx_eq(normalize_tilt_axis_deg(f64::NAN), 0.0));
    }
}
