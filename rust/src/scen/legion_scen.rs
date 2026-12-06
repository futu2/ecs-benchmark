//! legion 0.4 across the scenarios.
//!
//! legion is the framework the original `lschmierer/ecs_bench` comparison was
//! built around, and it has been unmaintained since 0.4. It is included because
//! the comparison is otherwise missing the library that set the terms.
//!
//! legion's `World::extend` takes an iterator of component tuples, so building a
//! world is one bulk call rather than a spawn per entity — that is its intended
//! fast path and what the other frameworks are being compared against.

use super::common::*;
use legion::*;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pos(pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Vel(pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct P4(pub f32, pub f32, pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct V4(pub f32, pub f32, pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct P8(pub f32, pub f32, pub f32, pub f32, pub f32, pub f32, pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct V8(pub f32, pub f32, pub f32, pub f32, pub f32, pub f32, pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct OnlyPos(pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Tag(pub i32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Exact;

// ------------------------------------------------------------------- sparse

fn build_pairs(n: usize, hits: usize) -> World {
    let mut w = World::default();
    let pairs: Vec<(Pos, Vel)> = (0..hits).map(|i| (Pos(0.0, 0.0), Vel(1.0 + i as f32, 0.5))).collect();
    let loners: Vec<(Pos,)> = (hits..n).map(|_| (Pos(0.0, 0.0),)).collect();
    w.extend(pairs);
    w.extend(loners);
    w
}

#[inline(never)]
pub fn sparse(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    let mut ck = 0.0;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q = <(&mut Pos, &Vel)>::query();
            for (p, v) in q.iter_mut(&mut w) {
                p.0 += v.0;
                p.1 += v.1;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut q = <&Pos>::query();
    for p in q.iter(&w) {
        ck += p.0 as f64;
        break;
    }
    (best, ck)
}

pub fn run_sparse(pct: usize, reps: usize) -> Report {
    let hits = hit_count(pct);
    let (build_ns, w) = time_ns(|| build_pairs(WORLD, hits));
    let (update_ns, checksum) = sparse(w, reps);
    Report {
        framework: "legion 0.4",
        scenario: Box::leak(format!("sparse-{pct}").into_boxed_str()),
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------------- shapes

fn build_wide(n: usize, hits: usize, lanes: usize) -> World {
    let mut w = World::default();
    match lanes {
        4 => {
            let pairs: Vec<(P4, V4)> = (0..hits)
                .map(|i| (P4(0.0, 0.0, 0.0, 0.0), V4(1.0 + i as f32, 0.5, 0.5, 0.5)))
                .collect();
            let loners: Vec<(P4,)> = (hits..n).map(|_| (P4(0.0, 0.0, 0.0, 0.0),)).collect();
            w.extend(pairs);
            w.extend(loners);
        }
        _ => {
            let pairs: Vec<(P8, V8)> = (0..hits)
                .map(|i| {
                    (
                        P8(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0),
                        V8(1.0 + i as f32, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5),
                    )
                })
                .collect();
            let loners: Vec<(P8,)> = (hits..n)
                .map(|_| (P8(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0),))
                .collect();
            w.extend(pairs);
            w.extend(loners);
        }
    }
    w
}

#[inline(never)]
pub fn shape2(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q = <(&mut Pos, &Vel)>::query();
            for (p, v) in q.iter_mut(&mut w) {
                p.0 += v.0;
                p.1 += v.1;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut q = <&Pos>::query();
    let mut ck = 0.0;
    for p in q.iter(&w) {
        ck += p.0 as f64;
        break;
    }
    (best, ck)
}

#[inline(never)]
pub fn shape4(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q = <(&mut P4, &V4)>::query();
            for (p, v) in q.iter_mut(&mut w) {
                p.0 += v.0;
                p.1 += v.1;
                p.2 += v.2;
                p.3 += v.3;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut q = <&P4>::query();
    let mut ck = 0.0;
    for p in q.iter(&w) {
        ck += p.0 as f64;
        break;
    }
    (best, ck)
}

#[inline(never)]
pub fn shape8(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q = <(&mut P8, &V8)>::query();
            for (p, v) in q.iter_mut(&mut w) {
                p.0 += v.0;
                p.1 += v.1;
                p.2 += v.2;
                p.3 += v.3;
                p.4 += v.4;
                p.5 += v.5;
                p.6 += v.6;
                p.7 += v.7;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut q = <&P8>::query();
    let mut ck = 0.0;
    for p in q.iter(&w) {
        ck += p.0 as f64;
        break;
    }
    (best, ck)
}

pub fn run_shape(name: &str, reps: usize) -> Report {
    let hits = hit_count(10);
    let lanes = match name {
        "f32x2" => 2,
        "f32x4" => 4,
        _ => 8,
    };
    let (w, (update_ns, checksum)) = if lanes == 2 {
        let w = build_pairs(WORLD, hits);
        let r = shape2(w, reps);
        ((), r)
    } else {
        let w = build_wide(WORLD, hits, lanes);
        let r = if lanes == 4 { shape4(w, reps) } else { shape8(w, reps) };
        ((), r)
    };
    let _ = w;
    Report {
        framework: "legion 0.4",
        scenario: Box::leak(format!("shapes-{name}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------ random-access

#[inline(never)]
pub fn random_access(w: World, ents: &[Entity], reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            // f32 and black_box per repetition, like every other Rust column.
            // An f32 accumulator carried across reps saturates at 2^24 and the
            // checksum stops being a checksum of anything.
            let mut acc = 0.0f32;
            for &e in ents {
                if let Ok(entry) = w.entry_ref(e) {
                    if let Ok(p) = entry.get_component::<OnlyPos>() {
                        acc += p.0;
                    }
                }
            }
            std::hint::black_box(acc);
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    // The same read-back as the other columns: the first 100 entities in the
    // visited order, in f64, so the value is comparable across the Rust side.
    let mut ck = 0.0;
    for &e in ents.iter().take(100) {
        if let Ok(entry) = w.entry_ref(e) {
            if let Ok(p) = entry.get_component::<OnlyPos>() {
                ck += p.0 as f64;
            }
        }
    }
    (best, ck)
}

pub fn run_random(reps: usize) -> Report {
    let mut w = World::default();
    // Non-zero component values, matching hecs/bevy/shipyard. All-zero `Pos`
    // made the checksum sum to 0.0, which cannot distinguish "ran and read
    // zeros" from "optimised away".
    let data: Vec<(OnlyPos,)> = (0..RA_WORLD)
        .map(|i| (OnlyPos(i as f32, 0.0),))
        .collect();
    // `World::extend` returns the ids it just created, so the entity list comes
    // back from the insert rather than needing an iteration pass. legion 0.4 has
    // no `iter_entities` on `World` to fall back on.
    let ents: Vec<Entity> = w.extend(data).to_vec();
    // Same deterministic permutation as every other driver (0x5EED), not a
    // second access order: the scenario's point is the order, so it must not
    // differ between columns.
    let shuffled = lcg_permutation(RA_WORLD, 0x5EED);
    let selected: Vec<Entity> = shuffled.iter().map(|&i| ents[i]).collect();
    let (update_ns, checksum) = random_access(w, &selected, reps);
    Report {
        framework: "legion 0.4",
        scenario: "random-access",
        build_ns: 0.0,
        update_ns,
        visited: RA_WORLD as f64,
        checksum,
    }
}

// ---------------------------------------------------------------- lifecycle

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
            let mut w = World::default();
            let pairs: Vec<(Pos, Vel)> = (0..N / 2).map(|_| (Pos(0.0, 0.0), Vel(1.0, 0.5))).collect();
            let loners: Vec<(Pos,)> = (N / 2..N).map(|_| (Pos(0.0, 0.0),)).collect();
            let ids: Vec<Entity> = w.extend(pairs).to_vec();
            w.extend(loners);
            for &e in ids.iter().take(DESPAWN) {
                w.remove(e);
            }
            let respawn: Vec<(Pos, Vel)> = (0..RESPAWN).map(|_| (Pos(0.0, 0.0), Vel(2.0, 0.25))).collect();
            w.extend(respawn);

            let mut q = <(&mut Pos, &Vel)>::query();
            for (p, v) in q.iter_mut(&mut w) {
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
        framework: "legion 0.4",
        scenario: "lifecycle",
        build_ns: 0.0,
        update_ns,
        visited: WORLD as f64,
        checksum,
    }
}

// ------------------------------------------------------------ many-archetypes

#[inline(never)]
pub fn many_archetypes(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q = <&mut Pos>::query();
            for p in q.iter_mut(&mut w) {
                p.0 += 1.0;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    // Read back after the loop: summing inside the best-of branch made the value
    // depend on which sample was fastest, and it summed the world as that sample
    // left it. Every rep adds 1.0 to every entity, so the total is defined.
    let mut q = <&Pos>::query();
    let mut c = 0.0;
    for p in q.iter(&w) {
        c += p.0 as f64;
    }
    let ck = c;
    (best, ck)
}

pub fn run_many_archetypes(reps: usize) -> Report {
    const N: usize = 8000;
    const ARCH: usize = 8;
    let mut w = World::default();
    // legion needs homogeneous component sets per extend, so each archetype is
    // extended separately. That is the same work the other frameworks do one
    // spawn at a time.
    for a in 0..ARCH {
        let count = N / ARCH;
        match a {
            0 => { let v: Vec<(Pos,)> = (0..count).map(|_| (Pos(0.0, 0.0),)).collect(); w.extend(v); }
            1 => { let v: Vec<(Pos, Vel)> = (0..count).map(|_| (Pos(0.0, 0.0), Vel(1.0, 0.5))).collect(); w.extend(v); }
            2 => { let v: Vec<(Pos, Tag)> = (0..count).map(|_| (Pos(0.0, 0.0), Tag(1))).collect(); w.extend(v); }
            3 => { let v: Vec<(Pos, Vel, Tag)> = (0..count).map(|_| (Pos(0.0, 0.0), Vel(1.0, 0.5), Tag(1))).collect(); w.extend(v); }
            4 => { let v: Vec<(Pos, Exact)> = (0..count).map(|_| (Pos(0.0, 0.0), Exact)).collect(); w.extend(v); }
            5 => { let v: Vec<(Pos, Vel, Exact)> = (0..count).map(|_| (Pos(0.0, 0.0), Vel(1.0, 0.5), Exact)).collect(); w.extend(v); }
            6 => { let v: Vec<(Pos, Tag, Exact)> = (0..count).map(|_| (Pos(0.0, 0.0), Tag(1), Exact)).collect(); w.extend(v); }
            _ => { let v: Vec<(Pos, Vel, Tag, Exact)> = (0..count).map(|_| (Pos(0.0, 0.0), Vel(1.0, 0.5), Tag(1), Exact)).collect(); w.extend(v); }
        }
    }
    let (update_ns, checksum) = many_archetypes(w, reps);
    Report {
        framework: "legion 0.4",
        scenario: "many-archetypes",
        build_ns: 0.0,
        update_ns,
        visited: 8000.0,
        checksum,
    }
}

// -------------------------------------------------------------------- scale

#[inline(never)]
pub fn scale(mut w: World, half: usize, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q = <(&mut Pos, &Vel)>::query();
            for (p, v) in q.iter_mut(&mut w) {
                p.0 += v.0;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut q = <&Pos>::query();
    let mut ck = 0.0;
    for p in q.iter(&w) {
        ck += p.0 as f64;
        break;
    }
    let _ = half;
    (best, ck)
}

pub fn run_scale(n: usize) -> Report {
    let half = n / 2;
    let mut w = World::default();
    let pairs: Vec<(Pos, Vel)> = (0..half).map(|_| (Pos(0.0, 0.0), Vel(1.0, 0.5))).collect();
    let loners: Vec<(Pos,)> = (half..n).map(|_| (Pos(0.0, 0.0),)).collect();
    w.extend(pairs);
    w.extend(loners);
    let reps = std::cmp::max(20, std::cmp::min(2000, 200_000_000 / std::cmp::max(1, n)));
    let (update_ns, checksum) = scale(w, half, reps);
    Report {
        framework: "legion 0.4",
        scenario: Box::leak(format!("scale-{n}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: half as f64,
        checksum,
    }
}

// ------------------------------------------------------- three components

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Health(pub f32);

fn build_three(n: usize, hits: usize) -> World {
    let mut w = World::default();
    let triples: Vec<(Pos, Vel, Health)> = (0..hits)
        .map(|_| (Pos(0.0, 0.0), Vel(1.0, 0.5), Health(1.0)))
        .collect();
    let loners: Vec<(Pos,)> = (hits..n).map(|_| (Pos(0.0, 0.0),)).collect();
    w.extend(triples);
    w.extend(loners);
    w
}

#[inline(never)]
pub fn three(mut w: World, hits: usize, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q = <(&mut Pos, &Vel, &Health)>::query();
            for (p, v, h) in q.iter_mut(&mut w) {
                p.0 += v.0;
                p.1 += v.1 + h.0 * 0.5;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    let mut q = <(&Pos, &Vel, &Health)>::query();
    for (p, v, h) in q.iter(&w) {
        ck += p.0 as f64 + v.0 as f64 + h.0 as f64;
    }
    let _ = hits;
    (best, ck)
}

pub fn run_three(reps: usize) -> Report {
    let hits = THREE_HITS;
    let (build_ns, w) = time_ns(|| build_three(WORLD, hits));
    let (update_ns, checksum) = three(w, hits, reps);
    Report {
        framework: "legion 0.4",
        scenario: "three-components",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------- multi-query

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Qa(pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Qb(pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Qc(pub f32, pub f32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Qd(pub f32, pub f32);

fn build_multi(n: usize) -> World {
    let mut w = World::default();
    let ents: Vec<(Qa, Qb, Qc, Qd)> = (0..n)
        .map(|_| (Qa(0.0, 0.0), Qb(1.0, 0.5), Qc(2.0, 0.25), Qd(3.0, 0.125)))
        .collect();
    w.extend(ents);
    w
}

#[inline(never)]
pub fn multi(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let mut q1 = <(&mut Qa, &Qb)>::query();
            for (a, b) in q1.iter_mut(&mut w) {
                a.0 = b.0 + 1.0;
                a.1 = b.1 + 0.5;
            }
            let mut q2 = <(&mut Qb, &Qc)>::query();
            for (b, c) in q2.iter_mut(&mut w) {
                b.0 = c.0 + 1.0;
                b.1 = c.1 + 0.5;
            }
            let mut q3 = <(&mut Qc, &Qd)>::query();
            for (c, d) in q3.iter_mut(&mut w) {
                c.0 = d.0 + 1.0;
                c.1 = d.1 + 0.5;
            }
            let mut q4 = <(&mut Qd, &Qa)>::query();
            for (d, a) in q4.iter_mut(&mut w) {
                d.0 = a.0 + 1.0;
                d.1 = a.1 + 0.5;
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    let mut q = <(&Qa, &Qb, &Qc, &Qd)>::query();
    for (a, b, c, d) in q.iter(&w) {
        ck += (a.0 + b.0 + c.0 + d.0) as f64;
    }
    (best, ck)
}

pub fn run_multi(reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| build_multi(WORLD));
    let (update_ns, checksum) = multi(w, reps);
    Report {
        framework: "legion 0.4",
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
        let mut w = World::default();
        let ents = w
            .extend((0..WORLD).map(|_| (Pos(0.0, 0.0),)))
            .to_vec();
        let first = ents[..hits].to_vec();
        (w, first)
    });
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            for e in &first {
                w.entry(*e).unwrap().add_component(Vel(1.0, 0.5));
            }
            for e in &first {
                w.entry(*e).unwrap().remove_component::<Vel>();
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    for e in &first {
        w.entry(*e).unwrap().add_component(Vel(1.0, 0.5));
    }
    let ck = <&Vel>::query().iter(&w).count() as f64;
    for e in &first {
        w.entry(*e).unwrap().remove_component::<Vel>();
    }
    Report {
        framework: "legion 0.4",
        scenario: "structural",
        build_ns,
        update_ns: best,
        visited: hits as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------------- spawn

/// Build 10000 entities with `World::push`, one at a time.
pub fn run_spawn(_reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| {
        let mut w = World::default();
        for i in 0..WORLD {
            w.push((Pos(0.0, 0.0), Vel(1.0 + i as f32, 0.5)));
        }
        w
    });
    let ck = {
        let mut q = <&Pos>::query();
        q.iter(&w).count() as f64
    };
    Report {
        framework: "legion 0.4",
        scenario: "spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

/// Build 10000 entities through `World::extend`, legion's bulk path.
///
/// legion requires a materialised component source, so the Vec is built inside
/// the timed region — that is what its API makes the caller do.
pub fn run_bulk_spawn(_reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| {
        let mut w = World::default();
        let pairs: Vec<(Pos, Vel)> = (0..WORLD)
            .map(|i| (Pos(0.0, 0.0), Vel(1.0 + i as f32, 0.5)))
            .collect();
        w.extend(pairs);
        w
    });
    let ck = {
        let mut q = <&Pos>::query();
        q.iter(&w).count() as f64
    };
    Report {
        framework: "legion 0.4",
        scenario: "bulk-spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------- random-write

pub fn run_random_write(reps: usize) -> Report {
    let mut w = World::default();
    let mut ents = Vec::with_capacity(RA_WORLD);
    for i in 0..RA_WORLD {
        ents.push(w.push((OnlyPos(i as f32, 0.0),)));
    }
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for &i in &order {
                    if let Ok(p) = w.entry(ents[i]).unwrap().get_component_mut::<OnlyPos>() {
                        p.0 += 1.0;
                    }
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for &i in order.iter().take(100) {
        if let Ok(p) = w.entry(ents[i]).unwrap().get_component::<OnlyPos>() {
            ck += p.0 as f64;
        }
    }
    Report {
        framework: "legion 0.4",
        scenario: "random-write",
        build_ns: 0.0,
        update_ns,
        visited: RA_WORLD as f64,
        checksum: ck,
    }
}

// ----------------------------------------------------------- fragmentation

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct T0(pub i32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct T1(pub i32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct T2(pub i32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct T3(pub i32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct T4(pub i32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct T5(pub i32);
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct T6(pub i32);

fn build_frag() -> World {
    let mut w = World::default();
    for i in 0..FRAG_WORLD {
        let a = i % FRAG_ARCH;
        let e = w.push((Pos(0.0, 0.0), Vel(1.0, 0.5)));
        if (a & 1) != 0 { w.entry(e).unwrap().add_component(T0(0)); }
        if (a & 2) != 0 { w.entry(e).unwrap().add_component(T1(0)); }
        if (a & 4) != 0 { w.entry(e).unwrap().add_component(T2(0)); }
        if (a & 8) != 0 { w.entry(e).unwrap().add_component(T3(0)); }
        if (a & 16) != 0 { w.entry(e).unwrap().add_component(T4(0)); }
        if (a & 32) != 0 { w.entry(e).unwrap().add_component(T5(0)); }
        if (a & 64) != 0 { w.entry(e).unwrap().add_component(T6(0)); }
    }
    w
}

pub fn run_fragmentation(reps: usize) -> Report {
    let (build_ns, mut w) = time_ns(build_frag);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut q = <(&mut Pos, &Vel)>::query();
                for (p, v) in q.iter_mut(&mut w) {
                    p.0 += v.0;
                    p.1 += v.1;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    let mut q = <&Pos>::query();
    for p in q.iter(&w) {
        ck += p.0 as f64;
    }
    Report {
        framework: "legion 0.4",
        scenario: "fragmentation",
        build_ns,
        update_ns,
        visited: FRAG_WORLD as f64,
        checksum: ck,
    }
}
