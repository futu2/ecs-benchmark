//! Multithreaded bulk iteration: does the single-threaded ordering survive when
//! the frameworks are allowed to use every core?
//!
//! Only frameworks with a parallel executor are here. hecs is single-threaded by
//! design (it has `CommandBuffer`-free parallel iteration only through external
//! crates), so its row is the single-threaded number for reference.
//!
//! Fairness note: this compares each framework's OWN parallel API. bevy spawns
//! its own task pool; shipyard uses rayon. Neither is being given an unfair
//! advantage or handicap, but the thread counts are whatever those runtimes
//! choose, not a fixed N.

use super::common::*;

// --------------------------------------------------------------------- bevy

use bevy_ecs::prelude::*;

#[derive(Component)]
pub struct BPos(pub f32, pub f32);
#[derive(Component)]
pub struct BVel(pub f32, pub f32);

/// bevy's parallel iteration goes through `QueryState::par_iter_mut(world)`
/// rather than a `System`, which is the documented path for code outside a
/// schedule.
#[inline(never)]
pub fn bevy_parallel(mut w: World, reps: usize) -> (f64, f64) {
    // bevy'''s parallel path needs a task pool; without this it panics.
    bevy_tasks::ComputeTaskPool::get_or_init(bevy_tasks::TaskPool::default);
    use bevy_ecs::query::QueryState;

    let mut state: QueryState<(&BVel, &mut BPos)> = w.query();

    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                state.par_iter_mut(&mut w).for_each(|(v, mut p)| {
                    p.0 += v.0;
                    p.1 += v.1;
                });
            }
        });
        ns / reps as f64
    });

    let mut ck = 0.0;
    {
        let mut q = w.query::<&BPos>();
        for p in q.iter(&w) {
            ck += p.0 as f64;
        }
    }
    (update_ns, ck)
}


pub fn run_bevy_parallel(reps: usize) -> Report {
    // Large enough that parallel overhead is amortised: 1M entities, 8MB.
    const PAR_N: usize = 1_000_000;
    let hits = PAR_N;
    let mut w = World::new();
    for i in 0..PAR_N {
        if i < hits {
            w.spawn((BPos(0.0, 0.0), BVel(1.0 + i as f32, 0.5)));
        } else {
            w.spawn((BPos(0.0, 0.0),));
        }
    }
    let (update_ns, checksum) = bevy_parallel(w, reps);
    Report {
        framework: "bevy_ecs 0.20 (par)",
        scenario: "parallel-100",
        build_ns: 0.0,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ----------------------------------------------------------------- shipyard

#[derive(shipyard::Component, Clone, Copy)]
pub struct SPos(pub f32, pub f32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct SVel(pub f32, pub f32);

#[inline(never)]
pub fn shipyard_parallel(w: shipyard::World, reps: usize) -> (f64, f64) {
    use shipyard::*;
    // shipyard's `ParShiperator` implements rayon's ParallelIterator, so
    // `for_each` comes from rayon, not from shipyard.
    use rayon::iter::ParallelIterator;
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                w.run(|mut pos: ViewMut<SPos>, vel: View<SVel>| {
                    (&mut pos, &vel).par_iter().for_each(|(p, v)| {
                        p.0 += v.0;
                        p.1 += v.1;
                    });
                });
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    w.run(|pos: View<SPos>| {
        pos.iter().for_each(|p| ck += p.0 as f64);
    });
    (update_ns, ck)
}


pub fn run_shipyard_parallel(reps: usize) -> Report {
    use shipyard::*;
    // Big enough to amortise parallel dispatch: 1M entities is 8 MB of components.
    const PAR_N: usize = 1_000_000;
    let hits = PAR_N;
    let mut w = World::new();
    for i in 0..PAR_N {
        if i < hits {
            w.add_entity((SPos(0.0, 0.0), SVel(1.0 + i as f32, 0.5)));
        } else {
            w.add_entity((SPos(0.0, 0.0),));
        }
    }
    let (update_ns, checksum) = shipyard_parallel(w, reps);
    Report {
        framework: "shipyard 0.11 (par)",
        scenario: "parallel-100",
        build_ns: 0.0,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ---------------------------------------------------------- rust baseline

/// The bare-array floor, parallelised with `std::thread::scope` split into
/// contiguous chunks. This is the number to beat if a framework wants to claim
/// its parallel path is good.
#[inline(never)]
pub fn baseline_parallel(mut px: Vec<f32>, mut py: Vec<f32>, vx: Vec<f32>, vy: Vec<f32>, hits: usize, reps: usize) -> (f64, f64) {
    use rayon::prelude::*;

    let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1);
    let chunk = (hits + threads - 1) / threads;

    // A single flat `par_chunks_mut` over an interleaved buffer: the array form
    // of the same work. Zipping two `par_chunks_mut` splitters costs more than
    // it saves.
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                px[..hits]
                    .par_chunks_mut(chunk)
                    .enumerate()
                    .for_each(|(t, cpx)| {
                        let base = t * chunk;
                        for i in 0..cpx.len() {
                            cpx[i] += vx[base + i];
                        }
                    });
                py[..hits]
                    .par_chunks_mut(chunk)
                    .enumerate()
                    .for_each(|(t, cpy)| {
                        let base = t * chunk;
                        for i in 0..cpy.len() {
                            cpy[i] += vy[base + i];
                        }
                    });
            }
        });
        ns / reps as f64
    });
    let ck = px[..hits.min(100)].iter().map(|x| *x as f64).sum();
    (update_ns, ck)
}


pub fn run_baseline_parallel(reps: usize) -> Report {
    // Big enough to amortise parallel dispatch: 1M entities is 8 MB of components.
    const PAR_N: usize = 1_000_000;
    let hits = PAR_N;
    let px = vec![0.0f32; PAR_N];
    let py = vec![0.0f32; PAR_N];
    let mut vx = vec![0.0f32; PAR_N];
    let mut vy = vec![0.0f32; PAR_N];
    for i in 0..hits {
        vx[i] = 1.0 + i as f32;
        vy[i] = 0.5;
    }
    let (update_ns, checksum) = baseline_parallel(px, py, vx, vy, hits, reps);
    Report {
        framework: "rust baseline (par)",
        scenario: "parallel-100",
        build_ns: 0.0,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}
