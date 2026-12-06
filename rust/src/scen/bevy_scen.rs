//! bevy_ecs 0.20 across the scenarios.

use super::common::*;
use bevy_ecs::prelude::*;

#[derive(Component)]
pub struct Pos(pub f32, pub f32);
#[derive(Component)]
pub struct Vel(pub f32, pub f32);
#[derive(Component)]
pub struct P4(pub f32, pub f32, pub f32, pub f32);
#[derive(Component)]
pub struct V4(pub f32, pub f32, pub f32, pub f32);
#[derive(Component)]
pub struct P8(pub f32, pub (f32, f32, f32, f32, f32, f32, f32));
#[derive(Component)]
pub struct V8(pub f32, pub (f32, f32, f32, f32, f32, f32, f32));

fn build_pairs(n: usize, hits: usize) -> World {
    let mut w = World::new();
    for i in 0..n {
        let mut e = w.spawn(Pos(0.0, 0.0));
        if i < hits {
            e.insert(Vel(1.0 + i as f32, 0.5));
        }
    }
    w
}

#[inline(never)]
pub fn sparse(mut w: World, reps: usize) -> (f64, f64) {
    // warm up
    {
        let mut q = w.query::<(&Vel, &mut Pos)>();
        for (v, mut p) in q.iter_mut(&mut w) {
            p.0 += v.0;
            p.1 += v.1;
        }
    }
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut q = w.query::<(&Vel, &mut Pos)>();
                for (v, mut p) in q.iter_mut(&mut w) {
                    p.0 += v.0;
                    p.1 += v.1;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    let mut q = w.query::<&Pos>();
    for p in q.iter(&w) {
        ck += p.0 as f64;
    }
    (update_ns, ck)
}

pub fn run_sparse(pct: usize, reps: usize) -> Report {
    let hits = hit_count(pct);
    let (build_ns, w) = time_ns(|| build_pairs(WORLD, hits));
    let (update_ns, checksum) = sparse(w, reps);
    Report {
        framework: "bevy_ecs 0.20",
        scenario: Box::leak(format!("sparse-{pct}").into_boxed_str()),
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

#[inline(never)]
pub fn shape2(mut w: World, reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut q = w.query::<(&Vel, &mut Pos)>();
                for (v, mut p) in q.iter_mut(&mut w) {
                    p.0 += v.0;
                    p.1 += v.1;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    let mut q = w.query::<&Pos>();
    for p in q.iter(&w) {
        ck += p.0 as f64;
    }
    (update_ns, ck)
}

#[inline(never)]
pub fn shape4(mut w: World, reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut q = w.query::<(&V4, &mut P4)>();
                for (v, mut p) in q.iter_mut(&mut w) {
                    p.0 += v.0;
                    p.1 += v.1;
                    p.2 += v.2;
                    p.3 += v.3;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    let mut q = w.query::<&P4>();
    for p in q.iter(&w) {
        ck += p.0 as f64;
    }
    (update_ns, ck)
}

#[inline(never)]
pub fn shape8(mut w: World, reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut q = w.query::<(&V8, &mut P8)>();
                for (v, mut p) in q.iter_mut(&mut w) {
                    p.0 += v.0;
                    let (a, b, c, d, e, f, g) = p.1;
                    let (va, vb, vc, vd, ve, vf, vg) = v.1;
                    p.1 = (a + va, b + vb, c + vc, d + vd, e + ve, f + vf, g + vg);
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    let mut q = w.query::<&P8>();
    for p in q.iter(&w) {
        ck += p.0 as f64;
    }
    (update_ns, ck)
}

pub fn run_shape(name: &str, reps: usize) -> Report {
    let hits = hit_count(10);
    let (w, f): (World, fn(World, usize) -> (f64, f64)) = match name {
        "f32x2" => (build_pairs(WORLD, hits), shape2),
        "f32x4" => {
            let mut w = World::new();
            for i in 0..WORLD {
                let mut e = w.spawn(P4(0.0, 0.0, 0.0, 0.0));
                if i < hits {
                    e.insert(V4(1.0 + i as f32, 0.5, 0.25, 0.125));
                }
            }
            (w, shape4)
        }
        _ => {
            let mut w = World::new();
            for i in 0..WORLD {
                let mut e = w.spawn(P8(0.0, (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)));
                if i < hits {
                    e.insert(V8(
                        1.0 + i as f32,
                        (0.5, 0.25, 0.125, 0.0625, 0.5, 0.5, 0.5),
                    ));
                }
            }
            (w, shape8)
        }
    };
    let (update_ns, checksum) = f(w, reps);
    Report {
        framework: "bevy_ecs 0.20",
        scenario: Box::leak(format!("shapes-{name}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

#[derive(Component)]
pub struct OnlyPos(pub f32, pub f32);

#[inline(never)]
pub fn random_access(w: &World, order: &[usize], entities: &[Entity], reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut acc = 0.0f32;
                for &i in order {
                    if let Some(p) = w.get::<OnlyPos>(entities[i]) {
                        acc += p.0;
                    }
                }
                std::hint::black_box(acc);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for &i in order.iter().take(100) {
        if let Some(p) = w.get::<OnlyPos>(entities[i]) {
            ck += p.0 as f64;
        }
    }
    (update_ns, ck)
}

pub fn run_random(reps: usize) -> Report {
    let mut w = World::new();
    // spawn returns an EntityWorldMut in bevy 0.20; take the id out of it.
    let mut ents = Vec::with_capacity(RA_WORLD);
    for i in 0..RA_WORLD {
        let e = w.spawn(OnlyPos(i as f32, 0.0)).id();
        ents.push(e);
    }
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let (update_ns, checksum) = random_access(&w, &order, &ents, reps);
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "random-access",
        build_ns: 0.0,
        update_ns,
        visited: RA_WORLD as f64,
        checksum,
    }
}

// Extra component types for many-archetypes, mirroring hecs_scen.
#[derive(Component)]
pub struct Tag(pub i32);
#[derive(Component)]
pub struct Exact;

// ---------------------------------------------------------------- lifecycle

/// Spawn / despawn / respawn churn, matching hecs_scen::lifecycle.
///
/// bevy's `World` keeps a free-list of entity slots and its queries are cached,
/// so this measures how well that bookkeeping amortises under churn.
#[inline(never)]
pub fn lifecycle(reps: usize) -> (f64, f64) {
    const N: usize = 10_000;
    const DESPAWN: usize = N / 10;
    const RESPAWN: usize = N / 20;

    let mut best = f64::INFINITY;
    let mut acc = 0.0f64;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut w = World::new();
            let mut ids = Vec::with_capacity(N);
            for i in 0..N {
                // bevy 0.20 returns an EntityWorldMut from spawn; the id is what
                // despawn needs.
                let id = if i < N / 2 {
                    w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5))).id()
                } else {
                    w.spawn(Pos(0.0, 0.0)).id()
                };
                ids.push(id);
            }
            for &e in ids.iter().take(DESPAWN) {
                let _ = w.despawn(e);
            }
            for _ in 0..RESPAWN {
                w.spawn((Pos(0.0, 0.0), Vel(2.0, 0.25)));
            }
            let mut q = w.query::<(&Vel, &mut Pos)>();
            for (v, mut p) in q.iter_mut(&mut w) {
                p.0 += v.0;
            }
            acc += w.entities().len() as f64;
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    // Read the accumulator after the loop, not inside the best-of branch: it is
    // a pure function of reps, and reading it on the winning sample only made
    // the value depend on which run was fastest.
    let ck = acc;
    (best, ck)
}

pub fn run_lifecycle(reps: usize) -> Report {
    let (update_ns, checksum) = lifecycle(reps);
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "lifecycle",
        build_ns: 0.0,
        update_ns,
        visited: WORLD as f64,
        checksum,
    }
}

// ------------------------------------------------------------ many-archetypes

/// Eight component-set combinations, one query over all of them.
///
/// Same layout as hecs_scen::many_archetypes. bevy's archetype graph is the
/// thing under test: with eight combinations it has eight archetypes to walk.
#[inline(never)]
pub fn many_archetypes(reps: usize) -> (f64, f64) {
    const N: usize = 8000;
    const ARCH: usize = 8;

    let mut best = f64::INFINITY;
    let mut ck = 0.0;
    for _ in 0..RUNS {
        let mut w = World::new();
        for i in 0..N {
            match i % ARCH {
                0 => { w.spawn(Pos(0.0, 0.0)); }
                1 => { w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5))); }
                2 => { w.spawn((Pos(0.0, 0.0), Tag(1))); }
                3 => { w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5), Tag(1))); }
                4 => { w.spawn((Pos(0.0, 0.0), Exact)); }
                5 => { w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5), Exact)); }
                6 => { w.spawn((Pos(0.0, 0.0), Tag(1), Exact)); }
                _ => { w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5), Tag(1), Exact)); }
            }
        }
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q = w.query::<&mut Pos>();
            for mut p in q.iter_mut(&mut w) {
                p.0 += 1.0;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
            let mut c = 0.0;
            let mut q = w.query::<&Pos>();
            for p in q.iter(&w) { c += p.0 as f64; }
            ck = c;
        }
    }
    (best, ck)
}

pub fn run_many_archetypes(reps: usize) -> Report {
    let (update_ns, checksum) = many_archetypes(reps);
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "many-archetypes",
        build_ns: 0.0,
        update_ns,
        visited: 8000.0,
        checksum,
    }
}

// -------------------------------------------------------------------- scale

/// Entity-count scaling.
///
/// Same shape as hecs_scen::run_scale: half the entities carry `Vel`, and the
/// query touches only the matching half. `reps` is scaled so every size does
/// about the same total work.
#[inline(never)]
pub fn scale(mut w: World, half: usize, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q = w.query::<(&Vel, &mut Pos)>();
            for (v, mut p) in q.iter_mut(&mut w) {
                p.0 += v.0;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    let mut q = w.query::<&Pos>();
    for p in q.iter(&w) {
        ck += p.0 as f64;
        break;
    }
    let _ = half;
    (best, ck)
}

pub fn run_scale(n: usize) -> Report {
    let half = n / 2;
    let mut w = World::new();
    for i in 0..n {
        if i < half {
            w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5)));
        } else {
            w.spawn(Pos(0.0, 0.0));
        }
    }
    let reps = std::cmp::max(20, std::cmp::min(2000, 200_000_000 / std::cmp::max(1, n)));
    let (update_ns, checksum) = scale(w, half, reps);
    Report {
        framework: "bevy_ecs 0.20",
        scenario: Box::leak(format!("scale-{n}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: half as f64,
        checksum,
    }
}

// ------------------------------------------------------- three components

#[derive(Component)]
pub struct Health(pub f32);

fn build_three(n: usize, hits: usize) -> World {
    let mut w = World::new();
    for i in 0..n {
        let mut e = w.spawn(Pos(0.0, 0.0));
        if i < hits {
            e.insert((Vel(1.0, 0.5), Health(1.0)));
        }
    }
    w
}

#[inline(never)]
pub fn three(mut w: World, hits: usize, reps: usize) -> (f64, f64) {
    {
        let mut q = w.query::<(&Vel, &mut Pos, &Health)>();
        for (v, mut p, h) in q.iter_mut(&mut w) {
            p.0 += v.0;
            p.1 += v.1 + h.0 * 0.5;
        }
    }
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut q = w.query::<(&Vel, &mut Pos, &Health)>();
                for (v, mut p, h) in q.iter_mut(&mut w) {
                    p.0 += v.0;
                    p.1 += v.1 + h.0 * 0.5;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    let mut q = w.query::<(&Pos, &Vel, &Health)>();
    for (p, v, h) in q.iter(&w) {
        ck += p.0 as f64 + v.0 as f64 + h.0 as f64;
    }
    let _ = hits;
    (update_ns, ck)
}

pub fn run_three(reps: usize) -> Report {
    let hits = THREE_HITS;
    let (build_ns, w) = time_ns(|| build_three(WORLD, hits));
    let (update_ns, checksum) = three(w, hits, reps);
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "three-components",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------- multi-query

#[derive(Component)]
pub struct Qa(pub f32, pub f32);
#[derive(Component)]
pub struct Qb(pub f32, pub f32);
#[derive(Component)]
pub struct Qc(pub f32, pub f32);
#[derive(Component)]
pub struct Qd(pub f32, pub f32);

fn build_multi(n: usize) -> World {
    let mut w = World::new();
    for _ in 0..n {
        w.spawn((Qa(0.0, 0.0), Qb(1.0, 0.5), Qc(2.0, 0.25), Qd(3.0, 0.125)));
    }
    w
}

#[inline(never)]
pub fn multi(mut w: World, reps: usize) -> (f64, f64) {
    let pass = |w: &mut World| {
        {
            let mut q = w.query::<(&mut Qa, &Qb)>();
            for (mut a, b) in q.iter_mut(w) {
                a.0 = b.0 + 1.0;
                a.1 = b.1 + 0.5;
            }
        }
        {
            let mut q = w.query::<(&mut Qb, &Qc)>();
            for (mut b, c) in q.iter_mut(w) {
                b.0 = c.0 + 1.0;
                b.1 = c.1 + 0.5;
            }
        }
        {
            let mut q = w.query::<(&mut Qc, &Qd)>();
            for (mut c, d) in q.iter_mut(w) {
                c.0 = d.0 + 1.0;
                c.1 = d.1 + 0.5;
            }
        }
        {
            let mut q = w.query::<(&mut Qd, &Qa)>();
            for (mut d, a) in q.iter_mut(w) {
                d.0 = a.0 + 1.0;
                d.1 = a.1 + 0.5;
            }
        }
    };
    pass(&mut w);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                pass(&mut w);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    let mut q = w.query::<(&Qa, &Qb, &Qc, &Qd)>();
    for (a, b, c, d) in q.iter(&w) {
        ck += (a.0 + b.0 + c.0 + d.0) as f64;
    }
    (update_ns, ck)
}

pub fn run_multi(reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| build_multi(WORLD));
    let (update_ns, checksum) = multi(w, reps);
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "multi-query",
        build_ns,
        update_ns,
        visited: (4 * WORLD) as f64,
        checksum,
    }
}

// -------------------------------------------------------------- structural

#[inline(never)]
pub fn run_structural(reps: usize) -> Report {
    let hits = 1000usize;
    let (build_ns, (mut w, first)) = time_ns(|| {
        let mut w = World::new();
        let mut ents = Vec::with_capacity(WORLD);
        for _ in 0..WORLD {
            ents.push(w.spawn(Pos(0.0, 0.0)).id());
        }
        let first = ents[..hits].to_vec();
        (w, first)
    });
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for e in &first {
                    w.entity_mut(*e).insert(Vel(1.0, 0.5));
                }
                for e in &first {
                    w.entity_mut(*e).remove::<Vel>();
                }
            }
        });
        ns / reps as f64
    });
    for e in &first {
        w.entity_mut(*e).insert(Vel(1.0, 0.5));
    }
    let ck = w.query::<&Vel>().iter(&w).count() as f64;
    for e in &first {
        w.entity_mut(*e).remove::<Vel>();
    }
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "structural",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------------- spawn

pub fn run_spawn(_reps: usize) -> Report {
    let (build_ns, mut w) = time_ns(|| build_pairs(WORLD, WORLD));
    let ck = {
        let mut q = w.query::<&Pos>();
        q.iter(&w).count() as f64
    };
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

/// Build 10000 entities through `spawn_batch`, bevy's bulk path.
pub fn run_bulk_spawn(_reps: usize) -> Report {
    let (build_ns, mut w) = time_ns(|| {
        let mut w = World::new();
        w.spawn_batch(
            (0..WORLD).map(|i| (Pos(0.0, 0.0), Vel(1.0 + i as f32, 0.5))),
        )
        .count();
        w
    });
    let ck = {
        let mut q = w.query::<&Pos>();
        q.iter(&w).count() as f64
    };
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "bulk-spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------- random-write

pub fn run_random_write(reps: usize) -> Report {
    let mut w = World::new();
    let mut ents = Vec::with_capacity(RA_WORLD);
    for i in 0..RA_WORLD {
        ents.push(w.spawn(OnlyPos(i as f32, 0.0)).id());
    }
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for &i in &order {
                    if let Some(mut p) = w.get_mut::<OnlyPos>(ents[i]) {
                        p.0 += 1.0;
                    }
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for &i in order.iter().take(100) {
        if let Some(p) = w.get::<OnlyPos>(ents[i]) {
            ck += p.0 as f64;
        }
    }
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "random-write",
        build_ns: 0.0,
        update_ns,
        visited: RA_WORLD as f64,
        checksum: ck,
    }
}

// ----------------------------------------------------------- fragmentation

#[derive(Component)]
pub struct T0(pub i32);
#[derive(Component)]
pub struct T1(pub i32);
#[derive(Component)]
pub struct T2(pub i32);
#[derive(Component)]
pub struct T3(pub i32);
#[derive(Component)]
pub struct T4(pub i32);
#[derive(Component)]
pub struct T5(pub i32);
#[derive(Component)]
pub struct T6(pub i32);

fn build_frag() -> World {
    let mut w = World::new();
    for i in 0..FRAG_WORLD {
        let a = i % FRAG_ARCH;
        let mut e = w.spawn(Pos(0.0, 0.0));
        e.insert(Vel(1.0, 0.5));
        if (a & 1) != 0 { e.insert(T0(0)); }
        if (a & 2) != 0 { e.insert(T1(0)); }
        if (a & 4) != 0 { e.insert(T2(0)); }
        if (a & 8) != 0 { e.insert(T3(0)); }
        if (a & 16) != 0 { e.insert(T4(0)); }
        if (a & 32) != 0 { e.insert(T5(0)); }
        if (a & 64) != 0 { e.insert(T6(0)); }
    }
    w
}

pub fn run_fragmentation(reps: usize) -> Report {
    let (build_ns, mut w) = time_ns(build_frag);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut q = w.query::<(&Vel, &mut Pos)>();
                for (v, mut p) in q.iter_mut(&mut w) {
                    p.0 += v.0;
                    p.1 += v.1;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    let mut q = w.query::<&Pos>();
    for p in q.iter(&w) {
        ck += p.0 as f64;
    }
    Report {
        framework: "bevy_ecs 0.20",
        scenario: "fragmentation",
        build_ns,
        update_ns,
        visited: FRAG_WORLD as f64,
        checksum: ck,
    }
}
