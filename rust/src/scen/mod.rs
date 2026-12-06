//! Multi-scenario benchmark drivers. One scenario per process; see SCENARIOS.md.

pub mod baseline_scen;
pub mod bevy_scen;
pub mod common;
pub mod hecs_scen;
pub mod legion_scen;
pub mod flecs_scen;
pub mod parallel_scen;
pub mod shipyard_scen;
pub mod specs_scen;

use common::Report;

/// `ecs-benchmark <framework> <scenario>`
pub fn run(framework: &str, scenario: &str) {
    let reps = common::update_reps();
    let r = dispatch(framework, scenario, reps);
    match r {
        Some(report) => println!("{}", report.line()),
        None => {
            eprintln!("n/a: {framework}/{scenario}");
            std::process::exit(3);
        }
    }
}

fn dispatch(fw: &str, sc: &str, reps: usize) -> Option<Report> {
    if sc == "structural" {
        return match fw {
            "hecs" => Some(hecs_scen::run_structural(reps)),
            "bevy" => Some(bevy_scen::run_structural(reps)),
            "shipyard" => Some(shipyard_scen::run_structural(reps)),
            "specs" => Some(specs_scen::run_structural(reps)),
            "legion" => Some(legion_scen::run_structural(reps)),
            "flecs" => Some(flecs_scen::run_structural(reps)),
            _ => None,
        };
    }

    if sc == "multi-query" {
        return match fw {
            "hecs" => Some(hecs_scen::run_multi(reps)),
            "bevy" => Some(bevy_scen::run_multi(reps)),
            "shipyard" => Some(shipyard_scen::run_multi(reps)),
            "specs" => Some(specs_scen::run_multi(reps)),
            "legion" => Some(legion_scen::run_multi(reps)),
            "flecs" => Some(flecs_scen::run_multi(reps)),
            "baseline" => Some(baseline_scen::run_multi(reps)),
            _ => None,
        };
    }

    // `three-components` is one workload per framework, but it does not fit the
    // per-framework `if let` chains below, so it is dispatched once here.
    if sc == "three-components" {
        return match fw {
            "hecs" => Some(hecs_scen::run_three(reps)),
            "bevy" => Some(bevy_scen::run_three(reps)),
            "shipyard" => Some(shipyard_scen::run_three(reps)),
            "specs" => Some(specs_scen::run_three(reps)),
            "legion" => Some(legion_scen::run_three(reps)),
            "flecs" => Some(flecs_scen::run_three(reps)),
            "baseline" => Some(baseline_scen::run_three(reps)),
            _ => None,
        };
    }

    // Build-only and single-entity scenarios are dispatched here, because they
    // are shared across the per-framework `if let` chains below.
    match sc {
        "spawn" => {
            return match fw {
                // The bare-array baseline has no entity layer, so there is
                // nothing to spawn.
                "baseline" => None,
                "hecs" => Some(hecs_scen::run_spawn(reps)),
                "bevy" => Some(bevy_scen::run_spawn(reps)),
                "shipyard" => Some(shipyard_scen::run_spawn(reps)),
                "specs" => Some(specs_scen::run_spawn(reps)),
                "legion" => Some(legion_scen::run_spawn(reps)),
                "flecs" => Some(flecs_scen::run_spawn(reps)),
                _ => None,
            };
        }
        "bulk-spawn" => {
            return match fw {
                "hecs" => Some(hecs_scen::run_bulk_spawn(reps)),
                "bevy" => Some(bevy_scen::run_bulk_spawn(reps)),
                "shipyard" => Some(shipyard_scen::run_bulk_spawn(reps)),
                "legion" => Some(legion_scen::run_bulk_spawn(reps)),
                // specs, flecs, olmecs and apecs have no batch spawn API above
                // the per-entity constructor. `apecs`/`olmecs` are filled in as
                // `n/a` by the Haskell side; the reasons are in SCENARIOS.md.
                _ => None,
            };
        }
        "random-write" => {
            return match fw {
                "specs" => None,
                "baseline" => Some(baseline_scen::run_random_write(reps)),
                "hecs" => Some(hecs_scen::run_random_write(reps)),
                "bevy" => Some(bevy_scen::run_random_write(reps)),
                "shipyard" => Some(shipyard_scen::run_random_write(reps)),
                "legion" => Some(legion_scen::run_random_write(reps)),
                "flecs" => Some(flecs_scen::run_random_write(reps)),
                _ => None,
            };
        }
        "fragmentation" => {
            return match fw {
                "baseline" => Some(baseline_scen::run_fragmentation(reps)),
                "hecs" => Some(hecs_scen::run_fragmentation(reps)),
                "bevy" => Some(bevy_scen::run_fragmentation(reps)),
                "shipyard" => Some(shipyard_scen::run_fragmentation(reps)),
                "specs" => Some(specs_scen::run_fragmentation(reps)),
                "legion" => Some(legion_scen::run_fragmentation(reps)),
                "flecs" => Some(flecs_scen::run_fragmentation(reps)),
                _ => None,
            };
        }
        _ => {}
    }

    let pct = |s: &str| -> Option<usize> { s.strip_prefix("sparse-")?.parse().ok() };

    match fw {
        "hecs" => {
            if let Some(p) = pct(sc) {
                Some(hecs_scen::run_sparse(p, reps))
            } else if let Some(n) = sc.strip_prefix("shapes-") {
                Some(hecs_scen::run_shape(n, reps))
            } else if sc == "random-access" {
                Some(hecs_scen::run_random(reps))
            } else if sc == "lifecycle" {
                Some(hecs_scen::run_lifecycle(reps))
            } else if sc == "many-archetypes" {
                Some(hecs_scen::run_many_archetypes(reps))
            } else if let Some(n) = sc.strip_prefix("scale-") {
                Some(hecs_scen::run_scale(n.parse().expect("scale-<n>")))
            } else {
                None
            }
        }
        "bevy" => {
            if let Some(p) = pct(sc) {
                Some(bevy_scen::run_sparse(p, reps))
            } else if let Some(n) = sc.strip_prefix("shapes-") {
                Some(bevy_scen::run_shape(n, reps))
            } else if sc == "random-access" {
                Some(bevy_scen::run_random(reps))
            } else if sc == "lifecycle" {
                Some(bevy_scen::run_lifecycle(reps))
            } else if sc == "many-archetypes" {
                Some(bevy_scen::run_many_archetypes(reps))
            } else if let Some(n) = sc.strip_prefix("scale-") {
                Some(bevy_scen::run_scale(n.parse().expect("scale-<n>")))
            } else {
                None
            }
        }
        "shipyard" => {
            if let Some(p) = pct(sc) {
                Some(shipyard_scen::run_sparse(p, reps))
            } else if let Some(n) = sc.strip_prefix("shapes-") {
                Some(shipyard_scen::run_shape(n, reps))
            } else if sc == "random-access" {
                Some(shipyard_scen::run_random(reps))
            } else if sc == "lifecycle" {
                Some(shipyard_scen::run_lifecycle(reps))
            } else if sc == "many-archetypes" {
                Some(shipyard_scen::run_many_archetypes(reps))
            } else if let Some(n) = sc.strip_prefix("scale-") {
                Some(shipyard_scen::run_scale(n.parse().expect("scale-<n>")))
            } else {
                None
            }
        }
        "parallel" => {
            match sc {
                "bevy" => Some(parallel_scen::run_bevy_parallel(reps)),
                "shipyard" => Some(parallel_scen::run_shipyard_parallel(reps)),
                "baseline" => Some(parallel_scen::run_baseline_parallel(reps)),
                _ => None,
            }
        }
        "legion" => {
            if let Some(p) = pct(sc) {
                Some(legion_scen::run_sparse(p, reps))
            } else if let Some(n) = sc.strip_prefix("shapes-") {
                Some(legion_scen::run_shape(n, reps))
            } else if sc == "random-access" {
                Some(legion_scen::run_random(reps))
            } else if sc == "lifecycle" {
                Some(legion_scen::run_lifecycle(reps))
            } else if sc == "many-archetypes" {
                Some(legion_scen::run_many_archetypes(reps))
            } else if let Some(n) = sc.strip_prefix("scale-") {
                Some(legion_scen::run_scale(n.parse().expect("scale-<n>")))
            } else {
                None
            }
        }
        "flecs" => {
            if let Some(p) = pct(sc) {
                Some(flecs_scen::run_sparse(p, reps))
            } else if let Some(n) = sc.strip_prefix("shapes-") {
                flecs_scen::run_shape(n, reps)
            } else if sc == "random-access" {
                Some(flecs_scen::run_random(reps))
            } else if sc == "lifecycle" {
                Some(flecs_scen::run_lifecycle(reps))
            } else if sc == "many-archetypes" {
                flecs_scen::run_many_archetypes(reps)
            } else if let Some(n) = sc.strip_prefix("scale-") {
                Some(flecs_scen::run_scale(n.parse().expect("scale-<n>")))
            } else {
                None
            }
        }
        "specs" => {
            if let Some(p) = pct(sc) {
                Some(specs_scen::run_sparse(p, reps))
            } else if let Some(n) = sc.strip_prefix("shapes-") {
                Some(specs_scen::run_shape(n, reps))
            } else if sc == "lifecycle" {
                Some(specs_scen::run_lifecycle(reps))
            } else if sc == "many-archetypes" {
                Some(specs_scen::run_many_archetypes(reps))
            } else if let Some(n) = sc.strip_prefix("scale-") {
                Some(specs_scen::run_scale(n.parse().expect("scale-<n>")))
            } else {
                // specs has no by-id random access through its public API
                None
            }
        }
        "baseline" => {
            if let Some(p) = pct(sc) {
                Some(baseline_scen::run_sparse(p, reps))
            } else if let Some(n) = sc.strip_prefix("shapes-") {
                Some(baseline_scen::run_shape(n, reps))
            } else if sc == "random-access" {
                Some(baseline_scen::run_random(reps))
            } else if sc == "lifecycle" {
                Some(baseline_scen::run_lifecycle(reps))
            } else if sc == "many-archetypes" {
                Some(baseline_scen::run_many_archetypes(reps))
            } else if let Some(n) = sc.strip_prefix("scale-") {
                Some(baseline_scen::run_scale(n.parse().expect("scale-<n>")))
            } else {
                None
            }
        }
        _ => None,
    }
}
