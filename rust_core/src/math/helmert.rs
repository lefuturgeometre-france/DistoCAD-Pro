use serde::{Deserialize, Serialize};
use std::f64::consts::PI;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HelmertReferenceInput {
    pub label: String,
    pub known_x: f64,
    pub known_y: f64,
    pub known_z: f64,
    pub hz_rad: f64,
    pub v_rad: f64,
    pub slope_dist: f64,
    pub target_height: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HelmertResidual {
    pub label: String,
    pub dx: f64,
    pub dy: f64,
    pub dxy: f64,
    pub dz: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HelmertResult {
    pub station_x: f64,
    pub station_y: f64,
    pub station_z: f64,
    pub g0_orientation_rad: f64,
    pub scale_factor: f64,
    pub rms_xy: f64,
    pub rms_z: f64,
    pub residuals: Vec<HelmertResidual>,
}

/// Computes a 2D rigid (or scaled) Helmert free-station resection from N >= 2 known points.
pub fn compute_helmert_resection(
    references: &[HelmertReferenceInput],
    instrument_height: f64,
    use_scale: bool,
) -> Result<HelmertResult, String> {
    let n = references.len();
    if n < 2 {
        return Err("Un relèvement libre nécessite au moins 2 points de référence.".to_string());
    }

    let mut local_xy = Vec::with_capacity(n);
    let mut zs_estimates = Vec::with_capacity(n);
    let mut weights = Vec::with_capacity(n);

    let mut sum_kx = 0.0;
    let mut sum_ky = 0.0;
    let mut sum_lx = 0.0;
    let mut sum_ly = 0.0;

    for r in references {
        if r.slope_dist <= 0.0 {
            return Err(format!("Distance invalide pour la référence '{}'.", r.label));
        }
        let dh = r.slope_dist * r.v_rad.sin();
        let lx = dh * r.hz_rad.sin();
        let ly = dh * r.hz_rad.cos();
        let dz_local = instrument_height + r.slope_dist * r.v_rad.cos() - r.target_height;

        local_xy.push((lx, ly));
        zs_estimates.push(r.known_z - dz_local);
        weights.push(1.0 / (dh * dh + 1.0));

        sum_kx += r.known_x;
        sum_ky += r.known_y;
        sum_lx += lx;
        sum_ly += ly;
    }

    let nf = n as f64;
    let mean_kx = sum_kx / nf;
    let mean_ky = sum_ky / nf;
    let mean_lx = sum_lx / nf;
    let mean_ly = sum_ly / nf;

    let mut num_b = 0.0;
    let mut den_a = 0.0;
    let mut denom_local = 0.0;

    for (i, r) in references.iter().enumerate() {
        let dkx = r.known_x - mean_kx;
        let dky = r.known_y - mean_ky;
        let dlx = local_xy[i].0 - mean_lx;
        let dly = local_xy[i].1 - mean_ly;

        den_a += dkx * dlx + dky * dly;
        num_b += dkx * dly - dky * dlx;
        denom_local += dlx * dlx + dly * dly;
    }

    if denom_local < 1e-12 {
        return Err("Points de référence confondus : géométrie dégénérée.".to_string());
    }

    let mut g0 = num_b.atan2(den_a);
    if g0 < 0.0 {
        g0 += 2.0 * PI;
    }

    let scale = if use_scale {
        (den_a * den_a + num_b * num_b).sqrt() / denom_local
    } else {
        1.0
    };

    let cos_g = g0.cos();
    let sin_g = g0.sin();

    let station_x = mean_kx - scale * (mean_lx * cos_g + mean_ly * sin_g);
    let station_y = mean_ky - scale * (-mean_lx * sin_g + mean_ly * cos_g);

    let sum_w: f64 = weights.iter().sum();
    let station_z: f64 = zs_estimates
        .iter()
        .zip(weights.iter())
        .map(|(z, w)| z * w)
        .sum::<f64>()
        / sum_w;

    let mut residuals = Vec::with_capacity(n);
    let mut sum_sq_xy = 0.0;
    let mut sum_sq_z = 0.0;

    for (i, r) in references.iter().enumerate() {
        let (lx, ly) = local_xy[i];
        let calc_x = station_x + scale * (lx * cos_g + ly * sin_g);
        let calc_y = station_y + scale * (-lx * sin_g + ly * cos_g);
        let calc_z = station_z + instrument_height + r.slope_dist * r.v_rad.cos() - r.target_height;

        let dx = calc_x - r.known_x;
        let dy = calc_y - r.known_y;
        let dxy = (dx * dx + dy * dy).sqrt();
        let dz = calc_z - r.known_z;

        sum_sq_xy += dxy * dxy;
        sum_sq_z += dz * dz;

        residuals.push(HelmertResidual {
            label: r.label.clone(),
            dx,
            dy,
            dxy,
            dz,
        });
    }

    Ok(HelmertResult {
        station_x,
        station_y,
        station_z,
        g0_orientation_rad: g0,
        scale_factor: scale,
        rms_xy: (sum_sq_xy / nf).sqrt(),
        rms_z: (sum_sq_z / nf).sqrt(),
        residuals,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::math::{polar_to_cartesian, PolarObservation, StationCoords};
    use std::f64::consts::FRAC_PI_2;

    fn make_obs_from_station(
        st: &StationCoords,
        label: &str,
        tx: f64,
        ty: f64,
        tz: f64,
        ht: f64,
    ) -> HelmertReferenceInput {
        let dx = tx - st.x;
        let dy = ty - st.y;
        let dh = (dx * dx + dy * dy).sqrt();
        let dz = tz - st.z - st.instrument_height + ht;
        let slope_dist = (dh * dh + dz * dz).sqrt();
        let bearing = dx.atan2(dy);
        let mut hz_rad = bearing - st.g0_orientation;
        while hz_rad < 0.0 {
            hz_rad += 2.0 * PI;
        }
        let v_rad = dz.atan2(dh);
        // Convert elevation angle to zenithal angle: V = PI/2 - elev
        let v_zenith = FRAC_PI_2 - v_rad;
        HelmertReferenceInput {
            label: label.to_string(),
            known_x: tx,
            known_y: ty,
            known_z: tz,
            hz_rad,
            v_rad: v_zenith,
            slope_dist,
            target_height: ht,
        }
    }

    #[test]
    fn test_helmert_perfect_resection() {
        let true_station = StationCoords {
            x: 1012.345,
            y: 987.654,
            z: 102.500,
            g0_orientation: 0.7853981633974483, // 45 deg
            instrument_height: 1.55,
        };

        let refs = vec![
            make_obs_from_station(&true_station, "P1", 1020.0, 1005.0, 103.0, 1.50),
            make_obs_from_station(&true_station, "P2", 1005.0, 975.0, 101.8, 1.50),
            make_obs_from_station(&true_station, "P3", 1030.0, 980.0, 102.2, 1.50),
        ];

        let res = compute_helmert_resection(&refs, 1.55, false).unwrap();
        assert!((res.station_x - true_station.x).abs() < 1e-6);
        assert!((res.station_y - true_station.y).abs() < 1e-6);
        assert!((res.station_z - true_station.z).abs() < 1e-6);
        assert!((res.g0_orientation_rad - true_station.g0_orientation).abs() < 1e-6);
        assert!(res.rms_xy < 1e-6);
        assert!(res.rms_z < 1e-6);
        for r in &res.residuals {
            assert!(r.dxy < 1e-6);
            assert!(r.dz.abs() < 1e-6);
        }
    }

    #[test]
    fn test_helmert_with_2mm_noise_on_3_points() {
        let true_station = StationCoords {
            x: 1005.0,
            y: 1005.0,
            z: 100.0,
            g0_orientation: 0.5,
            instrument_height: 1.50,
        };

        let mut refs = vec![
            make_obs_from_station(&true_station, "P1", 1015.0, 1010.0, 100.5, 1.50),
            make_obs_from_station(&true_station, "P2", 1000.0, 1020.0, 101.0, 1.50),
            make_obs_from_station(&true_station, "P3", 995.0, 995.0, 99.8, 1.50),
        ];

        // Inject 2 mm noise on slope distances
        refs[0].slope_dist += 0.002;
        refs[1].slope_dist -= 0.002;
        refs[2].slope_dist += 0.0015;

        let res = compute_helmert_resection(&refs, 1.50, false).unwrap();
        assert!(res.rms_xy < 0.005, "RMS XY too high: {}", res.rms_xy);
        assert!((res.station_x - true_station.x).abs() < 0.005);
        assert!((res.station_y - true_station.y).abs() < 0.005);

        // Verify polar_to_cartesian consistency with solved station
        let solved_st = StationCoords {
            x: res.station_x,
            y: res.station_y,
            z: res.station_z,
            g0_orientation: res.g0_orientation_rad,
            instrument_height: 1.50,
        };
        let p0 = polar_to_cartesian(
            &solved_st,
            &PolarObservation {
                hz_rad: refs[0].hz_rad,
                v_rad: refs[0].v_rad,
                slope_dist: refs[0].slope_dist,
                target_height: refs[0].target_height,
            },
        );
        assert!((p0.x - refs[0].known_x - res.residuals[0].dx).abs() < 1e-6);
    }
}
