//! Multithreaded bulk iteration: the same fused `pos += vel` loop through each
//! framework's own parallel API.
//!
//! This is a **different measurement protocol** from the single-core table and
//! is written to `results/parallel.txt`, not merged into `results/table.txt`:
//! the runner pins the process to 8 cores, and the reported speedup is against
//! the same framework's serial pass measured in the same process on the same
//! data. Comparing parallel numbers across frameworks directly would compare
//! thread-pool defaults, not ECS design; the speedup and the per-pass time are
//! both printed.
//!
//! Output, one line:
//!
//! ```text
//! framework|threads|entities|serial_ns|parallel_ns|speedup|checksum
//! ```
//!
//! `serial_ns` / `parallel_ns` are **total** nanoseconds for one pass, not
//! per-entity: at a fixed entity count the reader can divide once.

use super::common::*;
use std::time::Instant;

/// Passes per timed measurement; the minimum wins (SCENARIOS.md, best of N).
pub const PAR_RUNS: usize = 5;

fn threads() -> usize {
    std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(1)
}

fn best_ns<F: FnMut()>(mut f: F) -> f64 {
    let mut best = f64::INFINITY;
    for _ in 0..PAR_RUNS {
        let t = Instant::now();
        f();
        let ns = t.elapsed().as_secs_f64() * 1e9;
        if ns < best {
            best = ns;
        }
    }
    best
}

fn line(fw: &str, n: usize, serial: f64, parallel: f64, ck: f64) -> String {
    format!(
        "{}|{}|{}|{:.1}|{:.1}|{:.2}|{:.1}",
        fw,
        threads(),
        n,
        serial,
        parallel,
        serial / parallel,
        ck
    )
}

/// `ecs-benchmark-par <framework> <entities>`
pub fn run(fw: &str, n: usize) -> Option<String> {
    match fw {
        "baseline" => Some(baseline(n)),
        "bevy" => Some(bevy(n)),
        "shipyard" => Some(shipyard(n)),
        "specs" => Some(specs(n)),
        "legion" => Some(legion(n)),
        _ => None,
    }
}

// ---------------------------------------------------------------- baseline

/// Bare `Vec` floor, parallelised with rayon. Interleaved `[px, py]` so one
/// `zip` pairs both fields without a second splitter.
fn baseline(n: usize) -> String {
    use rayon::prelude::*;
    let mut px = vec![0.0f32; n];
    let mut py = vec![0.0f32; n];
    let vx = vec![1.0f32; n];
    let vy = vec![0.5f32; n];
    let serial = best_ns(|| {
        for i in 0..n {
            px[i] += vx[i];
            py[i] += vy[i];
        }
    });
    let parallel = best_ns(|| {
        px.par_iter_mut()
            .zip(vx.par_iter())
            .for_each(|(p, v)| *p += *v);
        py.par_iter_mut()
            .zip(vy.par_iter())
            .for_each(|(p, v)| *p += *v);
    });
    let ck = px.iter().map(|x| *x as f64).sum::<f64>()
        + py.iter().map(|x| *x as f64).sum::<f64>();
    line("rust baseline", n, serial, parallel, ck)
}

// -------------------------------------------------------------------- bevy

mod bevy_scen {
    use bevy_ecs::prelude::*;

    #[derive(Component)]
    pub struct Pos(pub f32, pub f32);
    #[derive(Component)]
    pub struct Vel(pub f32, pub f32);
}

fn bevy(n: usize) -> String {
    use bevy_ecs::prelude::*;
    use bevy_ecs::query::QueryState;
    use bevy_scen::{Pos, Vel};

    bevy_tasks::ComputeTaskPool::get_or_init(bevy_tasks::TaskPool::default);
    let mut w = World::new();
    for _ in 0..n {
        w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5)));
    }

    let serial = best_ns(|| {
        let mut q = w.query::<(&Vel, &mut Pos)>();
        for (v, mut p) in q.iter_mut(&mut w) {
            p.0 += v.0;
            p.1 += v.1;
        }
    });

    let mut state: QueryState<(&Vel, &mut Pos)> = w.query();
    let parallel = best_ns(|| {
        state.par_iter_mut(&mut w).for_each(|(v, mut p)| {
            p.0 += v.0;
            p.1 += v.1;
        });
    });

    let mut ck = 0.0;
    let mut q = w.query::<&Pos>();
    for p in q.iter(&w) {
        ck += p.0 as f64;
    }
    line("bevy_ecs 0.20", n, serial, parallel, ck)
}

// ---------------------------------------------------------------- shipyard

mod shipyard_scen {
    #[derive(shipyard::Component, Clone, Copy)]
    pub struct Pos(pub f32, pub f32);
    #[derive(shipyard::Component, Clone, Copy)]
    pub struct Vel(pub f32, pub f32);
}

fn shipyard(n: usize) -> String {
    use shipyard::*;
    use shipyard_scen::{Pos, Vel};

    let mut w = World::new();
    for _ in 0..n {
        w.add_entity((Pos(0.0, 0.0), Vel(1.0, 0.5)));
    }

    let serial = best_ns(|| {
        w.run(|mut pos: ViewMut<Pos>, vel: View<Vel>| {
            (&mut pos, &vel).iter().for_each(|(p, v)| {
                p.0 += v.0;
                p.1 += v.1;
            });
        });
    });

    let parallel = best_ns(|| {
        use rayon::iter::ParallelIterator;
        w.run(|mut pos: ViewMut<Pos>, vel: View<Vel>| {
            (&mut pos, &vel).par_iter().for_each(|(p, v)| {
                p.0 += v.0;
                p.1 += v.1;
            });
        });
    });

    let mut ck = 0.0;
    w.run(|pos: View<Pos>| {
        pos.iter().for_each(|p| ck += p.0 as f64);
    });
    line("shipyard 0.11", n, serial, parallel, ck)
}

// ------------------------------------------------------------------- specs

mod specs_scen {
    use specs::prelude::*;

    pub struct Pos(pub f32, pub f32);
    impl Component for Pos {
        type Storage = VecStorage<Pos>;
    }
    pub struct Vel(pub f32, pub f32);
    impl Component for Vel {
        type Storage = VecStorage<Vel>;
    }

    pub struct Serial;
    impl<'a> System<'a> for Serial {
        type SystemData = (ReadStorage<'a, Vel>, WriteStorage<'a, Pos>);
        fn run(&mut self, (vel, mut pos): Self::SystemData) {
            (&mut pos, &vel).join().for_each(|(p, v)| {
                p.0 += v.0;
                p.1 += v.1;
            });
        }
    }

    pub struct Parallel;
    impl<'a> System<'a> for Parallel {
        type SystemData = (ReadStorage<'a, Vel>, WriteStorage<'a, Pos>);
        fn run(&mut self, (vel, mut pos): Self::SystemData) {
            // `par_join` is specs' rayon-backed join; the prelude re-exports
            // `ParallelIterator`.
            (&mut pos, &vel).par_join().for_each(|(p, v)| {
                p.0 += v.0;
                p.1 += v.1;
            });
        }
    }
}

fn specs(n: usize) -> String {
    use specs::prelude::*;
    use specs_scen::{Parallel, Pos, Serial, Vel};

    let mut w = World::new();
    w.register::<Pos>();
    w.register::<Vel>();
    let ents: Vec<Entity> = w.entities().create_iter().take(n).collect();
    {
        let mut positions = w.write_storage::<Pos>();
        let mut velocities = w.write_storage::<Vel>();
        for e in &ents {
            positions.insert(*e, Pos(0.0, 0.0)).unwrap();
            velocities.insert(*e, Vel(1.0, 0.5)).unwrap();
        }
    }

    let mut d = DispatcherBuilder::new().with(Serial, "s", &[]).build();
    d.setup(&mut w);
    let serial = best_ns(|| d.dispatch(&w));

    let mut dp = DispatcherBuilder::new().with(Parallel, "p", &[]).build();
    dp.setup(&mut w);
    let parallel = best_ns(|| dp.dispatch(&w));

    let mut ck = 0.0;
    {
        let positions = w.read_storage::<Pos>();
        for p in (&positions).join() {
            ck += p.0 as f64;
        }
    }
    line("specs 0.20", n, serial, parallel, ck)
}

// ------------------------------------------------------------------ legion

mod legion_scen {
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Pos(pub f32, pub f32);
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct Vel(pub f32, pub f32);
}

fn legion(n: usize) -> String {
    use legion::*;
    use legion_scen::{Pos, Vel};

    let mut w = World::default();
    for _ in 0..n {
        w.push((Pos(0.0, 0.0), Vel(1.0, 0.5)));
    }

    let serial = best_ns(|| {
        let mut q = <(&mut Pos, &Vel)>::query();
        for (p, v) in q.iter_mut(&mut w) {
            p.0 += v.0;
            p.1 += v.1;
        }
    });

    let parallel = best_ns(|| {
        let mut q = <(&mut Pos, &Vel)>::query();
        q.par_for_each_mut(&mut w, |(p, v)| {
            p.0 += v.0;
            p.1 += v.1;
        });
    });

    let mut ck = 0.0;
    let mut q = <&Pos>::query();
    for p in q.iter(&w) {
        ck += p.0 as f64;
    }
    line("legion 0.4", n, serial, parallel, ck)
}