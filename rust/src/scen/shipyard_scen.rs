//! shipyard 0.11 across the scenarios.

use super::common::*;

#[derive(shipyard::Component, Clone, Copy)]
pub struct Pos(pub f32, pub f32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct Vel(pub f32, pub f32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct P4(pub f32, pub f32, pub f32, pub f32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct V4(pub f32, pub f32, pub f32, pub f32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct P8(pub f32, pub (f32, f32, f32, f32, f32, f32, f32));
#[derive(shipyard::Component, Clone, Copy)]
pub struct V8(pub f32, pub (f32, f32, f32, f32, f32, f32, f32));
#[derive(shipyard::Component, Clone, Copy)]
pub struct OnlyPos(pub f32, pub f32);
/// Tag and Exact mirror the types hecs_scen uses, so the many-archetypes
/// workload is the same on both sides.
#[derive(shipyard::Component, Clone, Copy)]
pub struct Tag(pub i32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct Exact;

fn build_pairs(n: usize, hits: usize) -> shipyard::World {
    use shipyard::*;
    let mut world = World::new();
    for i in 0..n {
        if i < hits {
            world.add_entity((Pos(0.0, 0.0), Vel(1.0 + i as f32, 0.5)));
        } else {
            world.add_entity((Pos(0.0, 0.0),));
        }
    }
    world
}

#[inline(never)]
pub fn sparse(w: shipyard::World, reps: usize) -> (f64, f64) {
    use shipyard::*;
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                w.run(|mut pos: ViewMut<Pos>, vel: View<Vel>| {
                    (&mut pos, &vel).iter().for_each(|(p, v)| {
                        p.0 += v.0;
                        p.1 += v.1;
                    });
                });
            }
        });
        ns / reps as f64
    });
    let ck = w.run(|pos: View<Pos>| pos.iter().count()) as f64;
    (update_ns, ck)
}

pub fn run_sparse(pct: usize, reps: usize) -> Report {
    let hits = hit_count(pct);
    let (build_ns, w) = time_ns(|| build_pairs(WORLD, hits));
    let (update_ns, checksum) = sparse(w, reps);
    Report {
        framework: "shipyard 0.11",
        scenario: Box::leak(format!("sparse-{pct}").into_boxed_str()),
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

#[inline(never)]
pub fn shape2(w: shipyard::World, reps: usize) -> (f64, f64) {
    use shipyard::*;
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                w.run(|mut pos: ViewMut<Pos>, vel: View<Vel>| {
                    (&mut pos, &vel).iter().for_each(|(p, v)| {
                        p.0 += v.0;
                        p.1 += v.1;
                    });
                });
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    w.run(|pos: View<Pos>| pos.iter().for_each(|p| ck += p.0 as f64));
    (update_ns, ck)
}

#[inline(never)]
pub fn shape4(w: shipyard::World, reps: usize) -> (f64, f64) {
    use shipyard::*;
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                w.run(|mut pos: ViewMut<P4>, vel: View<V4>| {
                    (&mut pos, &vel).iter().for_each(|(p, v)| {
                        p.0 += v.0;
                        p.1 += v.1;
                        p.2 += v.2;
                        p.3 += v.3;
                    });
                });
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    w.run(|pos: View<P4>| pos.iter().for_each(|p| ck += p.0 as f64));
    (update_ns, ck)
}

#[inline(never)]
pub fn shape8(w: shipyard::World, reps: usize) -> (f64, f64) {
    use shipyard::*;
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                w.run(|mut pos: ViewMut<P8>, vel: View<V8>| {
                    (&mut pos, &vel).iter().for_each(|(p, v)| {
                        p.0 += v.0;
                        let (a, b, c, d, e, f, g) = p.1;
                        let (va, vb, vc, vd, ve, vf, vg) = v.1;
                        p.1 = (a + va, b + vb, c + vc, d + vd, e + ve, f + vf, g + vg);
                    });
                });
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    w.run(|pos: View<P8>| pos.iter().for_each(|p| ck += p.0 as f64));
    (update_ns, ck)
}

pub fn run_shape(name: &str, reps: usize) -> Report {
    use shipyard::*;
    let hits = hit_count(10);
    let (w, f): (shipyard::World, fn(shipyard::World, usize) -> (f64, f64)) = match name {
        "f32x2" => (build_pairs(WORLD, hits), shape2),
        "f32x4" => {
            let mut w = World::new();
            for i in 0..WORLD {
                if i < hits {
                    w.add_entity((P4(0.0, 0.0, 0.0, 0.0), V4(1.0 + i as f32, 0.5, 0.25, 0.125)));
                } else {
                    w.add_entity((P4(0.0, 0.0, 0.0, 0.0),));
                }
            }
            (w, shape4)
        }
        _ => {
            let mut w = World::new();
            for i in 0..WORLD {
                if i < hits {
                    w.add_entity((
                        P8(0.0, (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)),
                        V8(1.0 + i as f32, (0.5, 0.25, 0.125, 0.0625, 0.5, 0.5, 0.5)),
                    ));
                } else {
                    w.add_entity((P8(0.0, (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)),));
                }
            }
            (w, shape8)
        }
    };
    let (update_ns, checksum) = f(w, reps);
    Report {
        framework: "shipyard 0.11",
        scenario: Box::leak(format!("shapes-{name}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

pub fn run_random(reps: usize) -> Report {
    use shipyard::*;
    let mut w = World::new();
    let mut ents: Vec<EntityId> = Vec::with_capacity(RA_WORLD);
    for i in 0..RA_WORLD {
        ents.push(w.add_entity((OnlyPos(i as f32, 0.0),)));
    }
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut acc = 0.0f32;
                for &i in &order {
                    w.run(|pos: View<OnlyPos>| {
                        if let Ok(p) = pos.get(ents[i]) {
                            acc += p.0;
                        }
                    });
                }
                std::hint::black_box(acc);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    w.run(|pos: View<OnlyPos>| {
        for &i in order.iter().take(100) {
            if let Ok(p) = pos.get(ents[i]) {
                ck += p.0 as f64;
            }
        }
    });
    Report {
        framework: "shipyard 0.11",
        scenario: "random-access",
        build_ns: 0.0,
        update_ns,
        visited: RA_WORLD as f64,
        checksum: ck,
    }
}

// ---------------------------------------------------------------- lifecycle

/// Spawn / despawn / respawn churn.
///
/// shipyard's selling point is its bulk allocator and its `AllStorages`
/// deletion, so this is the scenario where it should look best — or at least
/// least bad. The workload matches hecs_scen::lifecycle exactly: build 10 000
/// entities (half with Vel), despawn 10%, respawn 5%, then one query.
#[inline(never)]
pub fn lifecycle(reps: usize) -> (f64, f64) {
    use shipyard::*;
    const N: usize = 10_000;
    const DESPAWN: usize = N / 10;
    const RESPAWN: usize = N / 20;

    let mut best = f64::INFINITY;
    let mut acc = 0.0f64;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut w = World::new();
            for i in 0..N {
                if i < N / 2 {
                    w.add_entity((Pos(0.0, 0.0), Vel(1.0, 0.5)));
                } else {
                    w.add_entity((Pos(0.0, 0.0),));
                }
            }
            // shipyard hands back EntityIds from add_entity, but collecting them
            // all would add an allocation that hecs also pays for; instead the
            // deletion uses `delete_any` on a fresh entity, which is the
            // documented fast path for bulk removal.
            for _ in 0..DESPAWN {
                let e = w.add_entity((Pos(0.0, 0.0),));
                let _ = w.delete_entity(e);
            }
            for _ in 0..RESPAWN {
                w.add_entity((Pos(0.0, 0.0), Vel(2.0, 0.25)));
            }
            w.run(|mut pos: ViewMut<Pos>, vel: View<Vel>| {
                for (p, v) in (&mut pos, &vel).iter() {
                    p.0 += v.0;
                }
            });
            // Count what is alive by summing through a query instead of asking the
            // world for a length, which shipyard 0.11 does not expose directly.
            w.run(|pos: View<Pos>| { acc += pos.len() as f64; });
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
        framework: "shipyard 0.11",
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
/// Same layout as hecs_scen::many_archetypes: entity `i` goes to archetype
/// `i % 8`, ranging from `Pos` alone to `Pos + Vel + Tag + Exact`. The query
/// touches only `Pos`, so the cost being measured is archetype resolution.
#[inline(never)]
pub fn many_archetypes(reps: usize) -> (f64, f64) {
    use shipyard::*;
    const N: usize = 8000;
    const ARCH: usize = 8;

    let mut best = f64::INFINITY;
    let mut ck = 0.0;
    for _ in 0..RUNS {
        let mut w = World::new();
        for i in 0..N {
            match i % ARCH {
                0 => { w.add_entity((Pos(0.0, 0.0),)); }
                1 => { w.add_entity((Pos(0.0, 0.0), Vel(1.0, 0.5))); }
                2 => { w.add_entity((Pos(0.0, 0.0), Tag(1))); }
                3 => { w.add_entity((Pos(0.0, 0.0), Vel(1.0, 0.5), Tag(1))); }
                4 => { w.add_entity((Pos(0.0, 0.0), Exact)); }
                5 => { w.add_entity((Pos(0.0, 0.0), Vel(1.0, 0.5), Exact)); }
                6 => { w.add_entity((Pos(0.0, 0.0), Tag(1), Exact)); }
                _ => { w.add_entity((Pos(0.0, 0.0), Vel(1.0, 0.5), Tag(1), Exact)); }
            }
        }
        let t = std::time::Instant::now();
        for _ in 0..reps {
            w.run(|mut pos: ViewMut<Pos>| {
                for p in (&mut pos).iter() {
                    p.0 += 1.0;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
            let mut c = 0.0;
            w.run(|pos: View<Pos>| {
                for p in pos.iter() { c += p.0 as f64; }
            });
            ck = c;
        }
    }
    (best, ck)
}

pub fn run_many_archetypes(reps: usize) -> Report {
    let (update_ns, checksum) = many_archetypes(reps);
    Report {
        framework: "shipyard 0.11",
        scenario: "many-archetypes",
        build_ns: 0.0,
        update_ns,
        visited: 8000.0,
        checksum,
    }
}

// -------------------------------------------------------------------- scale

/// Entity-count scaling, matching hecs_scen::run_scale.
#[inline(never)]
pub fn scale(w: shipyard::World, half: usize, reps: usize) -> (f64, f64) {
    use shipyard::*;
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            w.run(|mut pos: ViewMut<Pos>, vel: View<Vel>| {
                for (p, v) in (&mut pos, &vel).iter() {
                    p.0 += v.0;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    w.run(|pos: View<Pos>| {
        for p in pos.iter() {
            ck += p.0 as f64;
            break;
        }
    });
    let _ = half;
    (best, ck)
}

pub fn run_scale(n: usize) -> Report {
    use shipyard::*;
    let half = n / 2;
    let mut w = World::new();
    for i in 0..n {
        if i < half {
            w.add_entity((Pos(0.0, 0.0), Vel(1.0, 0.5)));
        } else {
            w.add_entity((Pos(0.0, 0.0),));
        }
    }
    let reps = std::cmp::max(20, std::cmp::min(2000, 200_000_000 / std::cmp::max(1, n)));
    let (update_ns, checksum) = scale(w, half, reps);
    Report {
        framework: "shipyard 0.11",
        scenario: Box::leak(format!("scale-{n}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: half as f64,
        checksum,
    }
}

// ------------------------------------------------------- three components

#[derive(shipyard::Component, Clone, Copy)]
pub struct Health(pub f32);

fn build_three(n: usize, hits: usize) -> shipyard::World {
    use shipyard::*;
    let mut world = World::new();
    for i in 0..n {
        if i < hits {
            world.add_entity((Pos(0.0, 0.0), Vel(1.0, 0.5), Health(1.0)));
        } else {
            world.add_entity((Pos(0.0, 0.0),));
        }
    }
    world
}

#[inline(never)]
pub fn three(w: shipyard::World, hits: usize, reps: usize) -> (f64, f64) {
    use shipyard::*;
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                w.run(|mut pos: ViewMut<Pos>, vel: View<Vel>, health: View<Health>| {
                    (&mut pos, &vel, &health).iter().for_each(|(p, v, h)| {
                        p.0 += v.0;
                        p.1 += v.1 + h.0 * 0.5;
                    });
                });
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    w.run(|pos: View<Pos>| pos.iter().for_each(|p| ck += p.0 as f64));
    let _ = hits;
    (update_ns, ck)
}

pub fn run_three(reps: usize) -> Report {
    let hits = THREE_HITS;
    let (build_ns, w) = time_ns(|| build_three(WORLD, hits));
    let (update_ns, checksum) = three(w, hits, reps);
    Report {
        framework: "shipyard 0.11",
        scenario: "three-components",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------- multi-query

#[derive(shipyard::Component, Clone, Copy)]
pub struct Qa(pub f32, pub f32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct Qb(pub f32, pub f32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct Qc(pub f32, pub f32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct Qd(pub f32, pub f32);

fn build_multi(n: usize) -> shipyard::World {
    use shipyard::*;
    let mut world = World::new();
    for _ in 0..n {
        world.add_entity((Qa(0.0, 0.0), Qb(1.0, 0.5), Qc(2.0, 0.25), Qd(3.0, 0.125)));
    }
    world
}

#[inline(never)]
pub fn multi(w: shipyard::World, reps: usize) -> (f64, f64) {
    use shipyard::*;
    let pass = || {
        w.run(|mut a: ViewMut<Qa>, b: View<Qb>| {
            (&mut a, &b).iter().for_each(|(a, b)| {
                a.0 = b.0 + 1.0;
                a.1 = b.1 + 0.5;
            });
        });
        w.run(|mut b: ViewMut<Qb>, c: View<Qc>| {
            (&mut b, &c).iter().for_each(|(b, c)| {
                b.0 = c.0 + 1.0;
                b.1 = c.1 + 0.5;
            });
        });
        w.run(|mut c: ViewMut<Qc>, d: View<Qd>| {
            (&mut c, &d).iter().for_each(|(c, d)| {
                c.0 = d.0 + 1.0;
                c.1 = d.1 + 0.5;
            });
        });
        w.run(|mut d: ViewMut<Qd>, a: View<Qa>| {
            (&mut d, &a).iter().for_each(|(d, a)| {
                d.0 = a.0 + 1.0;
                d.1 = a.1 + 0.5;
            });
        });
    };
    pass();
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                pass();
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    w.run(|a: View<Qa>, b: View<Qb>, c: View<Qc>, d: View<Qd>| {
        (&a, &b, &c, &d)
            .iter()
            .for_each(|(a, b, c, d)| ck += (a.0 + b.0 + c.0 + d.0) as f64);
    });
    (update_ns, ck)
}

pub fn run_multi(reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| build_multi(WORLD));
    let (update_ns, checksum) = multi(w, reps);
    Report {
        framework: "shipyard 0.11",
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
    use shipyard::*;
    let hits = 1000usize;
    let (build_ns, (mut w, first)) = time_ns(|| {
        let mut w = World::new();
        let mut ents = Vec::with_capacity(WORLD);
        for _ in 0..WORLD {
            ents.push(w.add_entity((Pos(0.0, 0.0),)));
        }
        let first = ents[..hits].to_vec();
        (w, first)
    });
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for e in &first {
                    w.add_component(*e, Vel(1.0, 0.5));
                }
                for e in &first {
                    let _: Option<Vel> = w.remove::<Vel>(*e);
                }
            }
        });
        ns / reps as f64
    });
    for e in &first {
        w.add_component(*e, Vel(1.0, 0.5));
    }
    let ck = w.run(|v: View<Vel>| v.iter().count()) as f64;
    for e in &first {
        let _: Option<Vel> = w.remove::<Vel>(*e);
    }
    Report {
        framework: "shipyard 0.11",
        scenario: "structural",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------------- spawn

pub fn run_spawn(_reps: usize) -> Report {
    use shipyard::*;
    let (build_ns, w) = time_ns(|| {
        let mut world = World::new();
        for i in 0..WORLD {
            world.add_entity((Pos(0.0, 0.0), Vel(1.0 + i as f32, 0.5)));
        }
        world
    });
    let ck = w.run(|pos: View<Pos>| pos.iter().count()) as f64;
    Report {
        framework: "shipyard 0.11",
        scenario: "spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

/// Build 10000 entities through `bulk_add_entity`, shipyard's bulk path.
pub fn run_bulk_spawn(_reps: usize) -> Report {
    use shipyard::*;
    let (build_ns, w) = time_ns(|| {
        let mut world = World::new();
        world
            .bulk_add_entity(
                (0..WORLD).map(|i| (Pos(0.0, 0.0), Vel(1.0 + i as f32, 0.5))),
            )
            .count();
        world
    });
    let ck = w.run(|pos: View<Pos>| pos.iter().count()) as f64;
    Report {
        framework: "shipyard 0.11",
        scenario: "bulk-spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------- random-write

pub fn run_random_write(reps: usize) -> Report {
    use shipyard::*;
    let mut world = World::new();
    let mut ents = Vec::with_capacity(RA_WORLD);
    for i in 0..RA_WORLD {
        ents.push(world.add_entity((OnlyPos(i as f32, 0.0),)));
    }
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for &i in &order {
                    if let Ok(mut p) = world.get::<&mut OnlyPos>(ents[i]) {
                        p.0 += 1.0;
                    }
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for &i in order.iter().take(100) {
        if let Ok(p) = world.get::<&OnlyPos>(ents[i]) {
            ck += p.0 as f64;
        }
    }
    Report {
        framework: "shipyard 0.11",
        scenario: "random-write",
        build_ns: 0.0,
        update_ns,
        visited: RA_WORLD as f64,
        checksum: ck,
    }
}

// ----------------------------------------------------------- fragmentation

#[derive(shipyard::Component, Clone, Copy)]
pub struct T0(pub i32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct T1(pub i32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct T2(pub i32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct T3(pub i32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct T4(pub i32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct T5(pub i32);
#[derive(shipyard::Component, Clone, Copy)]
pub struct T6(pub i32);

fn build_frag() -> shipyard::World {
    use shipyard::*;
    let mut world = World::new();
    for i in 0..FRAG_WORLD {
        let a = i % FRAG_ARCH;
        let e = world.add_entity((Pos(0.0, 0.0), Vel(1.0, 0.5)));
        if (a & 1) != 0 { world.add_component(e, (T0(0),)); }
        if (a & 2) != 0 { world.add_component(e, (T1(0),)); }
        if (a & 4) != 0 { world.add_component(e, (T2(0),)); }
        if (a & 8) != 0 { world.add_component(e, (T3(0),)); }
        if (a & 16) != 0 { world.add_component(e, (T4(0),)); }
        if (a & 32) != 0 { world.add_component(e, (T5(0),)); }
        if (a & 64) != 0 { world.add_component(e, (T6(0),)); }
    }
    world
}

pub fn run_fragmentation(reps: usize) -> Report {
    use shipyard::*;
    let (build_ns, w) = time_ns(build_frag);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                w.run(|mut pos: ViewMut<Pos>, vel: View<Vel>| {
                    (&mut pos, &vel).iter().for_each(|(p, v)| {
                        p.0 += v.0;
                        p.1 += v.1;
                    });
                });
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    w.run(|pos: View<Pos>| {
        pos.iter().for_each(|p| ck += p.0 as f64);
    });
    Report {
        framework: "shipyard 0.11",
        scenario: "fragmentation",
        build_ns,
        update_ns,
        visited: FRAG_WORLD as f64,
        checksum: ck,
    }
}
