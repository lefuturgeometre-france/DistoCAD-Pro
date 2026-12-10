use serde::{Deserialize, Serialize};

use crate::math::helmert::{compute_helmert_resection, HelmertReferenceInput, HelmertResult};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AutoMatchCandidate {
    pub point_id: i64,
    pub point_number: String,
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AutoMatchSighting {
    pub sighting_index: i64,
    pub hz_rad: f64,
    pub v_rad: f64,
    pub slope_dist: f64,
    pub target_height: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AutoMatchPair {
    pub sighting_index: i64,
    pub point_id: i64,
    pub point_number: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AutoMatchResult {
    pub matches: Vec<AutoMatchPair>,
    pub helmert: HelmertResult,
}

fn local_coords(s: &AutoMatchSighting, hi: f64) -> (f64, f64, f64) {
    let dh = s.slope_dist * s.v_rad.sin();
    let lx = dh * s.hz_rad.sin();
    let ly = dh * s.hz_rad.cos();
    let lz = hi + s.slope_dist * s.v_rad.cos() - s.target_height;
    (lx, ly, lz)
}

fn dist2d(ax: f64, ay: f64, bx: f64, by: f64) -> f64 {
    ((ax - bx).powi(2) + (ay - by).powi(2)).sqrt()
}

fn dist3d(ax: f64, ay: f64, az: f64, bx: f64, by: f64, bz: f64) -> f64 {
    ((ax - bx).powi(2) + (ay - by).powi(2) + (az - bz).powi(2)).sqrt()
}

fn cross2d(ax: f64, ay: f64, bx: f64, by: f64, cx: f64, cy: f64) -> f64 {
    (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
}

/// Automatically matches >= 3 sighted targets against known candidate points by triangle congruence,
/// then computes the Helmert 2D resection.
pub fn auto_match_references(
    candidates: &[AutoMatchCandidate],
    sightings: &[AutoMatchSighting],
    instrument_height: f64,
    tolerance_m: f64,
) -> Result<AutoMatchResult, String> {
    if sightings.len() < 3 {
        return Err("La détection automatique nécessite au moins 3 visées.".to_string());
    }
    if candidates.len() < 3 {
        return Err("Il faut au moins 3 points de repère connus dans le relevé.".to_string());
    }

    let locals: Vec<(f64, f64, f64)> = sightings
        .iter()
        .map(|s| local_coords(s, instrument_height))
        .collect();

    let (l0, l1, l2) = (locals[0], locals[1], locals[2]);
    let d01_2d = dist2d(l0.0, l0.1, l1.0, l1.1);
    let d12_2d = dist2d(l1.0, l1.1, l2.0, l2.1);
    let d02_2d = dist2d(l0.0, l0.1, l2.0, l2.1);

    let d01_3d = dist3d(l0.0, l0.1, l0.2, l1.0, l1.1, l1.2);
    let d12_3d = dist3d(l1.0, l1.1, l1.2, l2.0, l2.1, l2.2);
    let d02_3d = dist3d(l0.0, l0.1, l0.2, l2.0, l2.1, l2.2);

    let local_cross = cross2d(l0.0, l0.1, l1.0, l1.1, l2.0, l2.1);
    let tol_3d = tolerance_m * 1.5;

    let mut best: Option<(f64, AutoMatchResult)> = None;

    for (ia, a) in candidates.iter().enumerate() {
        for (ib, b) in candidates.iter().enumerate() {
            if ia == ib {
                continue;
            }
            if (dist2d(a.x, a.y, b.x, b.y) - d01_2d).abs() > tolerance_m {
                continue;
            }
            if (dist3d(a.x, a.y, a.z, b.x, b.y, b.z) - d01_3d).abs() > tol_3d {
                continue;
            }

            for (ic, c) in candidates.iter().enumerate() {
                if ic == ia || ic == ib {
                    continue;
                }
                if (dist2d(b.x, b.y, c.x, c.y) - d12_2d).abs() > tolerance_m {
                    continue;
                }
                if (dist2d(a.x, a.y, c.x, c.y) - d02_2d).abs() > tolerance_m {
                    continue;
                }
                if (dist3d(b.x, b.y, b.z, c.x, c.y, c.z) - d12_3d).abs() > tol_3d {
                    continue;
                }
                if (dist3d(a.x, a.y, a.z, c.x, c.y, c.z) - d02_3d).abs() > tol_3d {
                    continue;
                }

                // Preserve triangle orientation (chirality)
                let cand_cross = cross2d(a.x, a.y, b.x, b.y, c.x, c.y);
                if local_cross.abs() > 1e-4 && cand_cross * local_cross <= 0.0 {
                    continue;
                }

                let mut paired = vec![(0usize, a), (1usize, b), (2usize, c)];

                // Solve initial Helmert on the 3 points
                let init_refs: Vec<HelmertReferenceInput> = paired
                    .iter()
                    .map(|(si, cand)| {
                        let s = &sightings[*si];
                        HelmertReferenceInput {
                            label: cand.point_number.clone(),
                            known_x: cand.x,
                            known_y: cand.y,
                            known_z: cand.z,
                            hz_rad: s.hz_rad,
                            v_rad: s.v_rad,
                            slope_dist: s.slope_dist,
                            target_height: s.target_height,
                        }
                    })
                    .collect();

                let Ok(init_helmert) =
                    compute_helmert_resection(&init_refs, instrument_height, false)
                else {
                    continue;
                };

                if init_helmert.rms_xy > tolerance_m {
                    continue;
                }

                // If more than 3 sightings, match remaining sightings to closest candidate
                if sightings.len() > 3 {
                    let cos_g = init_helmert.g0_orientation_rad.cos();
                    let sin_g = init_helmert.g0_orientation_rad.sin();
                    let mut valid_extra = true;
                    for si in 3..sightings.len() {
                        let (lx, ly, _) = locals[si];
                        let px = init_helmert.station_x + lx * cos_g + ly * sin_g;
                        let py = init_helmert.station_y - lx * sin_g + ly * cos_g;

                        let mut closest: Option<(&AutoMatchCandidate, f64)> = None;
                        for cand in candidates {
                            if paired.iter().any(|(_, p)| p.point_id == cand.point_id) {
                                continue;
                            }
                            let d = dist2d(px, py, cand.x, cand.y);
                            if closest.is_none_or(|(_, best_d)| d < best_d) {
                                closest = Some((cand, d));
                            }
                        }
                        if let Some((cand, d)) = closest {
                            if d <= tolerance_m * 1.5 {
                                paired.push((si, cand));
                            } else {
                                valid_extra = false;
                                break;
                            }
                        } else {
                            valid_extra = false;
                            break;
                        }
                    }
                    if !valid_extra {
                        continue;
                    }
                }

                let final_refs: Vec<HelmertReferenceInput> = paired
                    .iter()
                    .map(|(si, cand)| {
                        let s = &sightings[*si];
                        HelmertReferenceInput {
                            label: cand.point_number.clone(),
                            known_x: cand.x,
                            known_y: cand.y,
                            known_z: cand.z,
                            hz_rad: s.hz_rad,
                            v_rad: s.v_rad,
                            slope_dist: s.slope_dist,
                            target_height: s.target_height,
                        }
                    })
                    .collect();

                if let Ok(final_helmert) =
                    compute_helmert_resection(&final_refs, instrument_height, false)
                {
                    if final_helmert.rms_xy <= tolerance_m {
                        let score = final_helmert.rms_xy + final_helmert.rms_z * 0.25;
                        if best.as_ref().is_none_or(|(b_score, _)| score < *b_score) {
                            let matches = paired
                                .iter()
                                .map(|(si, cand)| AutoMatchPair {
                                    sighting_index: sightings[*si].sighting_index,
                                    point_id: cand.point_id,
                                    point_number: cand.point_number.clone(),
                                })
                                .collect();
                            best = Some((
                                score,
                                AutoMatchResult {
                                    matches,
                                    helmert: final_helmert,
                                },
                            ));
                        }
                    }
                }
            }
        }
    }

    best.map(|(_, res)| res).ok_or_else(|| {
        format!(
            "Aucune correspondance trouvée dans la tolérance de ±{:.1} cm.",
            tolerance_m * 100.0
        )
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::math::StationCoords;
    use std::f64::consts::{FRAC_PI_2, PI};

    fn simulate_sighting(
        st: &StationCoords,
        idx: i64,
        cand: &AutoMatchCandidate,
        noise_m: f64,
    ) -> AutoMatchSighting {
        let dx = cand.x - st.x;
        let dy = cand.y - st.y;
        let dh = (dx * dx + dy * dy).sqrt();
        let ht = 1.50;
        let dz = cand.z - st.z - st.instrument_height + ht;
        let slope_dist = (dh * dh + dz * dz).sqrt() + noise_m;
        let bearing = dx.atan2(dy);
        let mut hz_rad = bearing - st.g0_orientation;
        while hz_rad < 0.0 {
            hz_rad += 2.0 * PI;
        }
        let v_rad = FRAC_PI_2 - dz.atan2(dh);
        AutoMatchSighting {
            sighting_index: idx,
            hz_rad,
            v_rad,
            slope_dist,
            target_height: ht,
        }
    }

    #[test]
    fn test_auto_match_10_points_3_noisy_sightings() {
        let candidates = vec![
            AutoMatchCandidate { point_id: 1, point_number: "REP_01".into(), x: 1000.0, y: 1000.0, z: 100.0 },
            AutoMatchCandidate { point_id: 2, point_number: "REP_02".into(), x: 1010.0, y: 1002.0, z: 100.5 },
            AutoMatchCandidate { point_id: 3, point_number: "REP_03".into(), x: 1022.0, y: 1008.0, z: 101.2 },
            AutoMatchCandidate { point_id: 4, point_number: "REP_04".into(), x: 1015.0, y: 1020.0, z: 100.8 },
            AutoMatchCandidate { point_id: 5, point_number: "REP_05".into(), x: 1003.0, y: 1018.0, z: 99.7 },
            AutoMatchCandidate { point_id: 6, point_number: "REP_06".into(), x: 992.0, y: 1012.0, z: 100.1 },
            AutoMatchCandidate { point_id: 7, point_number: "REP_07".into(), x: 1028.0, y: 995.0, z: 101.0 },
            AutoMatchCandidate { point_id: 8, point_number: "REP_08".into(), x: 1007.0, y: 985.0, z: 99.5 },
            AutoMatchCandidate { point_id: 9, point_number: "REP_09".into(), x: 990.0, y: 990.0, z: 100.3 },
            AutoMatchCandidate { point_id: 10, point_number: "REP_10".into(), x: 1019.0, y: 1013.0, z: 100.9 },
        ];

        let new_station = StationCoords {
            x: 1011.2,
            y: 1006.4,
            z: 100.4,
            g0_orientation: 1.23,
            instrument_height: 1.50,
        };

        // Sighting REP_04 (idx 3), REP_07 (idx 6), REP_01 (idx 0) with ~3mm noise
        let sightings = vec![
            simulate_sighting(&new_station, 1, &candidates[3], 0.003),
            simulate_sighting(&new_station, 2, &candidates[6], -0.002),
            simulate_sighting(&new_station, 3, &candidates[0], 0.0025),
        ];

        let res = auto_match_references(&candidates, &sightings, 1.50, 0.02).unwrap();
        assert_eq!(res.matches[0].point_number, "REP_04");
        assert_eq!(res.matches[1].point_number, "REP_07");
        assert_eq!(res.matches[2].point_number, "REP_01");
        assert!(res.helmert.rms_xy < 0.005);
        assert!((res.helmert.station_x - new_station.x).abs() < 0.005);
        assert!((res.helmert.station_y - new_station.y).abs() < 0.005);
    }
}
