//! hecs 0.11 across the scenarios.
//!
//! Every scenario is an `#[inline(never)]` fn taking the world by value. That is
//! not style: with the world as a local in `main`, LLVM spills the loop counter
//! and the same work measures 1.8x slower (see SCENARIOS.md).

use super::common::*;

pub struct Pos(pub f32, pub f32);
pub struct Vel(pub f32, pub f32);
pub struct P4(pub f32, pub f32, pub f32, pub f32);
pub struct V4(pub f32, pub f32, pub f32, pub f32);
pub struct P8(pub f32, pub (f32, f32, f32, f32, f32, f32, f32));
pub struct V8(pub f32, pub (f32, f32, f32, f32, f32, f32, f32));

fn build_pairs(n: usize, hits: usize) -> hecs::World {
    let mut w = hecs::World::new();
    for i in 0..n {
        if i < hits {
            w.spawn((Pos(0.0, 0.0), Vel(1.0 + i as f32, 0.5)));
        } else {
            w.spawn((Pos(0.0, 0.0),));
        }
    }
    w
}

// ---------------------------------------------------------------- sparse

#[inline(never)]
pub fn sparse(mut w: hecs::World, hits: usize, reps: usize) -> (f64, f64) {
    // warm up: first pass pays query construction, which is not what this measures
    for (p, v) in &mut w.query::<(&mut Pos, &Vel)>() {
        p.0 += v.0;
        p.1 += v.1;
    }
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for (p, v) in &mut w.query::<(&mut Pos, &Vel)>() {
                    p.0 += v.0;
                    p.1 += v.1;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for p in w.query::<&Pos>().iter() {
        ck += p.0 as f64;
    }
    (update_ns, ck)
}

pub fn run_sparse(pct: usize, reps: usize) -> Report {
    let hits = hit_count(pct);
    let (build_ns, w) = time_ns(|| build_pairs(WORLD, hits));
    let (update_ns, checksum) = sparse(w, hits, reps);
    Report {
        framework: "hecs 0.11",
        scenario: Box::leak(format!("sparse-{pct}").into_boxed_str()),
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ----------------------------------------------------------------- shapes

#[inline(never)]
pub fn shape2(mut w: hecs::World, reps: usize) -> (f64, f64) {
    for (p, v) in &mut w.query::<(&mut Pos, &Vel)>() {
        p.0 += v.0;
        p.1 += v.1;
    }
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for (p, v) in &mut w.query::<(&mut Pos, &Vel)>() {
                    p.0 += v.0;
                    p.1 += v.1;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for p in w.query::<&Pos>().iter() {
        ck += p.0 as f64;
    }
    (update_ns, ck)
}

#[inline(never)]
pub fn shape4(mut w: hecs::World, reps: usize) -> (f64, f64) {
    for (p, v) in &mut w.query::<(&mut P4, &V4)>() {
        p.0 += v.0;
        p.1 += v.1;
        p.2 += v.2;
        p.3 += v.3;
    }
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for (p, v) in &mut w.query::<(&mut P4, &V4)>() {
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
    for p in w.query::<&P4>().iter() {
        ck += p.0 as f64;
    }
    (update_ns, ck)
}

#[inline(never)]
pub fn shape8(mut w: hecs::World, reps: usize) -> (f64, f64) {
    for (p, v) in &mut w.query::<(&mut P8, &V8)>() {
        p.0 += v.0;
        let (a, b, c, d, e, f, g) = p.1;
        let (va, vb, vc, vd, ve, vf, vg) = v.1;
        p.1 = (a + va, b + vb, c + vc, d + vd, e + ve, f + vf, g + vg);
    }
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for (p, v) in &mut w.query::<(&mut P8, &V8)>() {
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
    for p in w.query::<&P8>().iter() {
        ck += p.0 as f64;
    }
    (update_ns, ck)
}

fn build_wide(n: usize, hits: usize, lanes: usize) -> hecs::World {
    let mut w = hecs::World::new();
    for i in 0..n {
        let v = 1.0 + i as f32;
        match lanes {
            4 => {
                if i < hits {
                    w.spawn((P4(0.0, 0.0, 0.0, 0.0), V4(v, 0.5, 0.25, 0.125)));
                } else {
                    w.spawn((P4(0.0, 0.0, 0.0, 0.0),));
                }
            }
            _ => {
                if i < hits {
                    w.spawn((
                        P8(0.0, (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)),
                        V8(v, (0.5, 0.25, 0.125, 0.0625, 0.03125, 0.015625, 0.0078125)),
                    ));
                } else {
                    w.spawn((P8(0.0, (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)),));
                }
            }
        }
    }
    w
}

pub fn run_shape(name: &str, reps: usize) -> Report {
    let hits = hit_count(10);
    let (lanes, build_ns, w) = match name {
        "f32x2" => (2, 0.0, build_pairs(WORLD, hits)),
        "f32x4" => (4, 0.0, build_wide(WORLD, hits, 4)),
        _ => (8, 0.0, build_wide(WORLD, hits, 8)),
    };
    let _ = build_ns;
    let (update_ns, checksum) = match lanes {
        2 => shape2(w, reps),
        4 => shape4(w, reps),
        _ => shape8(w, reps),
    };
    Report {
        framework: "hecs 0.11",
        scenario: Box::leak(format!("shapes-{name}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------ random access

pub struct OnlyPos(pub f32, pub f32);

#[inline(never)]
pub fn random_access(w: &hecs::World, order: &[usize], entities: &[hecs::Entity], reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut acc = 0.0f32;
                for &i in order {
                    if let Ok(p) = w.get::<&OnlyPos>(entities[i]) {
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
        if let Ok(p) = w.get::<&OnlyPos>(entities[i]) {
            ck += p.0 as f64;
        }
    }
    (update_ns, ck)
}

pub fn run_random(reps: usize) -> Report {
    let mut w = hecs::World::new();
    let mut ents = Vec::with_capacity(RA_WORLD);
    for i in 0..RA_WORLD {
        ents.push(w.spawn((OnlyPos(i as f32, 0.0),)));
    }
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let (update_ns, checksum) = random_access(&w, &order, &ents, reps);
    Report {
        framework: "hecs 0.11",
        scenario: "random-access",
        build_ns: 0.0,
        update_ns,
        visited: RA_WORLD as f64,
        checksum,
    }
}

// ---------------------------------------------------------------- lifecycle

/// Spawn 10000 entities, despawn 10%, respawn 5%, repeat. Reported per entity
/// in one full cycle, because the cycle is the operation under test here.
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
            let mut w = hecs::World::new();
            for i in 0..N {
                if i < N / 2 {
                    w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5)));
                } else {
                    w.spawn((Pos(0.0, 0.0),));
                }
            }
            // collect ids, then despawn the first 10% and respawn 5%
            let ids: Vec<hecs::Entity> = w.iter().map(|e| e.entity()).collect();
            for &e in ids.iter().take(DESPAWN) {
                let _ = w.despawn(e);
            }
            for i in 0..RESPAWN {
                w.spawn((Pos(0.0, 0.0), Vel(2.0, 0.25)));
                let _ = i;
            }
            // one query so the world is not dead code
            for (p, v) in &mut w.query::<(&mut Pos, &Vel)>() {
                p.0 += v.0;
            }
            acc += w.len() as f64;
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
        framework: "hecs 0.11",
        scenario: "lifecycle",
        build_ns: 0.0,
        update_ns,
        // per entity in one cycle: the report divides by this
        visited: WORLD as f64,
        checksum,
    }
}

// ------------------------------------------------------------ many archetypes

/// 8000 entities spread over 8 archetypes, query touches one component present
/// in all of them. A single-archetype benchmark cannot tell an O(1) query from
/// an O(archetypes) one; this can.
#[inline(never)]
pub fn many_archetypes(reps: usize) -> (f64, f64) {
    const N: usize = 8000;
    const ARCH: usize = 8;
    let mut best = f64::INFINITY;
    let mut ck = 0.0;
    for _ in 0..RUNS {
        // build: entity i goes to archetype i % ARCH
        let mut w = hecs::World::new();
        for i in 0..N {
            match i % ARCH {
                0 => { w.spawn((Pos(0.0, 0.0),)); }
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
            for p in &mut w.query::<&mut Pos>() {
                p.0 += 1.0;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
            let mut c = 0.0;
            for p in w.query::<&Pos>().iter() { c += p.0 as f64; }
            ck = c;
        }
    }
    (best, ck)
}

pub fn run_many_archetypes(reps: usize) -> Report {
    let (update_ns, checksum) = many_archetypes(reps);
    Report {
        framework: "hecs 0.11",
        scenario: "many-archetypes",
        build_ns: 0.0,
        update_ns,
        visited: 8000.0,
        checksum,
    }
}

// Extra component types for the many-archetypes scenario.
pub struct Tag(pub i32);
pub struct Exact;

// ------------------------------------------------------------------- scale

/// Sweep entity count to see whether the ordering survives leaving cache.
#[inline(never)]
pub fn scale(mut w: hecs::World, n: usize, reps: usize) -> (f64, f64) {
    for (p, v) in &mut w.query::<(&mut Pos, &Vel)>() {
        p.0 += v.0;
        p.1 += v.1;
    }
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            for (p, v) in &mut w.query::<(&mut Pos, &Vel)>() {
                p.0 += v.0;
                p.1 += v.1;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    for p in w.query::<&Pos>().iter() {
        ck += p.0 as f64;
        break;
    }
    (best, ck)
}

pub fn run_scale(n: usize) -> Report {
    let half = n / 2;
    let mut w = hecs::World::new();
    for i in 0..n {
        if i < half {
            w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5)));
        } else {
            w.spawn((Pos(0.0, 0.0),));
        }
    }
    let reps = std::cmp::max(20, std::cmp::min(2000, 200_000_000 / std::cmp::max(1, n)));
    let (update_ns, checksum) = scale(w, half, reps);
    Report {
        framework: "hecs 0.11",
        scenario: Box::leak(format!("scale-{n}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: half as f64,
        checksum,
    }
}

// ------------------------------------------------------- three components

#[derive(Clone, Copy)]
pub struct Health(pub f32);

fn build_three(n: usize, hits: usize) -> hecs::World {
    let mut w = hecs::World::new();
    for i in 0..n {
        if i < hits {
            w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5), Health(1.0)));
        } else {
            w.spawn((Pos(0.0, 0.0),));
        }
    }
    w
}

#[inline(never)]
pub fn three(mut w: hecs::World, hits: usize, reps: usize) -> (f64, f64) {
    for (p, v, h) in &mut w.query::<(&mut Pos, &Vel, &Health)>() {
        p.0 += v.0;
        p.1 += v.1 + h.0 * 0.5;
    }
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for (p, v, h) in &mut w.query::<(&mut Pos, &Vel, &Health)>() {
                    p.0 += v.0;
                    p.1 += v.1 + h.0 * 0.5;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for (p, v, h) in w.query::<(&Pos, &Vel, &Health)>().iter() {
        ck += p.0 as f64 + v.0 as f64 + h.0 as f64;
    }
    (update_ns, ck)
}

pub fn run_three(reps: usize) -> Report {
    let hits = THREE_HITS;
    let (build_ns, w) = time_ns(|| build_three(WORLD, hits));
    let (update_ns, checksum) = three(w, hits, reps);
    Report {
        framework: "hecs 0.11",
        scenario: "three-components",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------- multi-query

#[derive(Clone, Copy)]
pub struct Qa(pub f32, pub f32);
#[derive(Clone, Copy)]
pub struct Qb(pub f32, pub f32);
#[derive(Clone, Copy)]
pub struct Qc(pub f32, pub f32);
#[derive(Clone, Copy)]
pub struct Qd(pub f32, pub f32);

fn build_multi(n: usize) -> hecs::World {
    let mut w = hecs::World::new();
    for _ in 0..n {
        w.spawn((Qa(0.0, 0.0), Qb(1.0, 0.5), Qc(2.0, 0.25), Qd(3.0, 0.125)));
    }
    w
}

#[inline(never)]
pub fn multi(mut w: hecs::World, reps: usize) -> (f64, f64) {
    let pass = |w: &mut hecs::World| {
        for (a, b) in &mut w.query::<(&mut Qa, &Qb)>() {
            a.0 = b.0 + 1.0;
            a.1 = b.1 + 0.5;
        }
        for (b, c) in &mut w.query::<(&mut Qb, &Qc)>() {
            b.0 = c.0 + 1.0;
            b.1 = c.1 + 0.5;
        }
        for (c, d) in &mut w.query::<(&mut Qc, &Qd)>() {
            c.0 = d.0 + 1.0;
            c.1 = d.1 + 0.5;
        }
        for (d, a) in &mut w.query::<(&mut Qd, &Qa)>() {
            d.0 = a.0 + 1.0;
            d.1 = a.1 + 0.5;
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
    for (a, b, c, d) in w.query::<(&Qa, &Qb, &Qc, &Qd)>().iter() {
        ck += (a.0 + b.0 + c.0 + d.0) as f64;
    }
    (update_ns, ck)
}

pub fn run_multi(reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| build_multi(WORLD));
    let (update_ns, checksum) = multi(w, reps);
    Report {
        framework: "hecs 0.11",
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
        let mut w = hecs::World::new();
        let mut ents = Vec::with_capacity(WORLD);
        for _ in 0..WORLD {
            ents.push(w.spawn((Pos(0.0, 0.0),)));
        }
        let first = ents[..hits].to_vec();
        (w, first)
    });
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for e in &first {
                    w.insert_one(*e, Vel(1.0, 0.5)).unwrap();
                }
                for e in &first {
                    w.remove_one::<Vel>(*e).unwrap();
                }
            }
        });
        ns / reps as f64
    });
    for e in &first {
        w.insert_one(*e, Vel(1.0, 0.5)).unwrap();
    }
    let ck = w.query::<&Vel>().iter().count() as f64;
    for e in &first {
        w.remove_one::<Vel>(*e).unwrap();
    }
    Report {
        framework: "hecs 0.11",
        scenario: "structural",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------------- spawn

/// Build 10000 entities with `Pos` and `Vel`, one at a time. The build is the
/// operation under test, so it is reported in the update column like
/// `lifecycle`; `ns/visited` is the per-entity construction cost.
pub fn run_spawn(_reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| build_pairs(WORLD, WORLD));
    let ck = w.query::<&Pos>().iter().count() as f64;
    Report {
        framework: "hecs 0.11",
        scenario: "spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

/// Build 10000 entities through `spawn_batch`, hecs' bulk path.
pub fn run_bulk_spawn(_reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| {
        let mut w = hecs::World::new();
        // `spawn_batch` returns a lazy iterator that spawns as it is consumed;
        // `count` drains it so the timing covers the whole batch.
        w.spawn_batch(
            (0..WORLD).map(|i| (Pos(0.0, 0.0), Vel(1.0 + i as f32, 0.5))),
        )
        .count();
        w
    });
    let ck = w.query::<&Pos>().iter().count() as f64;
    Report {
        framework: "hecs 0.11",
        scenario: "bulk-spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------- random-write

#[inline(never)]
pub fn random_write(
    w: &mut hecs::World,
    order: &[usize],
    entities: &[hecs::Entity],
    reps: usize,
) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for &i in order {
                    // `EntityRef::get::<&mut T>` is hecs' single-entity mutable
                    // borrow; the runtime borrow check is part of the API.
                    if let Ok(e) = w.entity(entities[i]) {
                        if let Some(mut p) = e.get::<&mut OnlyPos>() {
                            p.0 += 1.0;
                        }
                    }
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for &i in order.iter().take(100) {
        if let Ok(e) = w.entity(entities[i]) {
            if let Some(p) = e.get::<&OnlyPos>() {
                ck += p.0 as f64;
            }
        }
    }
    (update_ns, ck)
}

pub fn run_random_write(reps: usize) -> Report {
    let mut w = hecs::World::new();
    let mut ents = Vec::with_capacity(RA_WORLD);
    for i in 0..RA_WORLD {
        ents.push(w.spawn((OnlyPos(i as f32, 0.0),)));
    }
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let (update_ns, checksum) = random_write(&mut w, &order, &ents, reps);
    Report {
        framework: "hecs 0.11",
        scenario: "random-write",
        build_ns: 0.0,
        update_ns,
        visited: RA_WORLD as f64,
        checksum,
    }
}

// ----------------------------------------------------------- fragmentation

#[derive(Clone, Copy)]
pub struct T0(pub i32);
#[derive(Clone, Copy)]
pub struct T1(pub i32);
#[derive(Clone, Copy)]
pub struct T2(pub i32);
#[derive(Clone, Copy)]
pub struct T3(pub i32);
#[derive(Clone, Copy)]
pub struct T4(pub i32);
#[derive(Clone, Copy)]
pub struct T5(pub i32);
#[derive(Clone, Copy)]
pub struct T6(pub i32);

fn build_frag() -> hecs::World {
    let mut w = hecs::World::new();
    for i in 0..FRAG_WORLD {
        let a = i % FRAG_ARCH;
        let e = w.spawn((Pos(0.0, 0.0), Vel(1.0, 0.5)));
        // 100 of the 128 tag subsets, so the same logical world has 100
        // archetypes instead of one.
        if a & 1 != 0 { w.insert_one(e, T0(0)).unwrap(); }
        if a & 2 != 0 { w.insert_one(e, T1(0)).unwrap(); }
        if a & 4 != 0 { w.insert_one(e, T2(0)).unwrap(); }
        if a & 8 != 0 { w.insert_one(e, T3(0)).unwrap(); }
        if a & 16 != 0 { w.insert_one(e, T4(0)).unwrap(); }
        if a & 32 != 0 { w.insert_one(e, T5(0)).unwrap(); }
        if a & 64 != 0 { w.insert_one(e, T6(0)).unwrap(); }
    }
    w
}

#[inline(never)]
pub fn frag(mut w: hecs::World, reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for (p, v) in &mut w.query::<(&mut Pos, &Vel)>() {
                    p.0 += v.0;
                    p.1 += v.1;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for p in w.query::<&Pos>().iter() {
        ck += p.0 as f64;
    }
    (update_ns, ck)
}

pub fn run_fragmentation(reps: usize) -> Report {
    let (build_ns, w) = time_ns(build_frag);
    let (update_ns, checksum) = frag(w, reps);
    Report {
        framework: "hecs 0.11",
        scenario: "fragmentation",
        build_ns,
        update_ns,
        visited: FRAG_WORLD as f64,
        checksum,
    }
}
