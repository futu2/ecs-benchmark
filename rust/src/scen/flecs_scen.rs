//! flecs across the scenarios.
//!
//! flecs is a C library with a Rust binding. It is included because it is the
//! fastest non-Rust-native ECS in common use, and its archetype storage plus C
//! codegen make it the most likely framework to beat the Rust ones.
//!
//! Two API details shape this file:
//!
//!   * `filter.each_mut` is ~20x slower than `filter.iter` with `field`, by the
//!     crate's own comment in its benchmark. Only the `iter` form is used here.
//!   * Components must be registered with `world.component::<T>()` before use.
//!     Registration is done once per world, outside the timed region where the
//!     scenario allows it.

use super::common::*;
use flecs::*;

#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct Pos {
    pub x: f32,
    pub y: f32,
}
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct Vel {
    pub x: f32,
    pub y: f32,
}
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct OnlyPos {
    pub x: f32,
    pub y: f32,
}
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct Tag {
    pub v: i32,
}
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct Exact;
/// A marker every entity in the many-archetypes scenario carries, so a single
/// two-component filter matches all eight archetypes. flecs 0.1.5 cannot
/// describe a one-component filter (its `ComponentGroup` has no impl for a
/// one-element tuple), and `(Pos, Vel)` would only match the four archetypes
/// that happen to have `Vel`.
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct All;

// ------------------------------------------------------------------- sparse

fn build_pairs(n: usize, hits: usize) -> World {
    let mut w = World::new();
    w.component::<Pos>();
    w.component::<All>();
    w.component::<Vel>();
    for i in 0..n {
        if i < hits {
            w.entity()
                .add::<Pos>().set(Pos { x: 0.0, y: 0.0 }).add::<All>()
                .add::<Vel>().set(Vel { x: 1.0 + i as f32, y: 0.5 });
        } else {
            w.entity().add::<Pos>().set(Pos { x: 0.0, y: 0.0 }).add::<All>();
        }
    }
    w
}

#[inline(never)]
pub fn sparse(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let f = w
                .filter_builder()
                .with_components::<(Pos, Vel)>()
                .build();
            f.iter(|it| {
                let mut positions = it.field::<Pos>(1);
                let velocities = it.field::<Vel>(2);
                for i in 0..it.count() {
                    let p = positions.get_mut(i);
                    let v = velocities.get(i);
                    p.x += v.x;
                    p.y += v.y;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    // The completion check reuses the two-component filter: a one-element
    // tuple has no `ComponentGroup` impl in flecs 0.1.5, so a `(Pos,)` filter
    // cannot be built at all.
    let mut ck = 0.0;
    let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
    f.iter(|it| {
        let ps = it.field::<Pos>(1);
        for i in 0..it.count() {
            ck += ps.get(i).x as f64;
            break;
        }
    });
    (best, ck)
}

pub fn run_sparse(pct: usize, reps: usize) -> Report {
    let hits = hit_count(pct);
    let (build_ns, w) = time_ns(|| build_pairs(WORLD, hits));
    let (update_ns, checksum) = sparse(w, reps);
    Report {
        framework: "flecs 0.1",
        scenario: Box::leak(format!("sparse-{pct}").into_boxed_str()),
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------------- shapes


#[inline(never)]
pub fn shape2(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
            f.iter(|it| {
                let mut positions = it.field::<Pos>(1);
                let velocities = it.field::<Vel>(2);
                for i in 0..it.count() {
                    let p = positions.get_mut(i);
                    let v = velocities.get(i);
                    p.x += v.x;
                    p.y += v.y;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    // The completion check reuses the two-component filter: a one-element
    // tuple has no `ComponentGroup` impl in flecs 0.1.5, so a `(Pos,)` filter
    // cannot be built at all.
    let mut ck = 0.0;
    let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
    f.iter(|it| {
        let ps = it.field::<Pos>(1);
        for i in 0..it.count() {
            ck += ps.get(i).x as f64;
            break;
        }
    });
    (best, ck)
}

/// The position half of a 4-float component.
///
/// flecs keys components by type, so `position` and `velocity` cannot both be
/// `W4` — they need distinct types or the second `set` overwrites the first.
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct P4 {
    pub a: f32,
    pub b: f32,
    pub c: f32,
    pub d: f32,
}
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct V4 {
    pub a: f32,
    pub b: f32,
    pub c: f32,
    pub d: f32,
}
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct P8 {
    pub a: f32,
    pub b: f32,
    pub c: f32,
    pub d: f32,
    pub e: f32,
    pub f: f32,
    pub g: f32,
    pub h: f32,
}
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct V8 {
    pub a: f32,
    pub b: f32,
    pub c: f32,
    pub d: f32,
    pub e: f32,
    pub f: f32,
    pub g: f32,
    pub h: f32,
}

/// The real 4-float loop: one `iter` over all matched archetypes, `field`
/// accessors for the two components, four adds per entity.
#[inline(never)]
pub fn shape4(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let f = w.filter_builder().with_components::<(P4, V4)>().build();
            f.iter(|it| {
                let mut ps = it.field::<P4>(1);
                let vs = it.field::<V4>(2);
                for i in 0..it.count() {
                    let p = ps.get_mut(i);
                    let v = vs.get(i);
                    p.a += v.a;
                    p.b += v.b;
                    p.c += v.c;
                    p.d += v.d;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    let f = w.filter_builder().with_components::<(P4, V4)>().build();
    f.iter(|it| {
        let ps = it.field::<P4>(1);
        for i in 0..it.count() {
            ck += ps.get(i).a as f64;
            break;
        }
    });
    (best, ck)
}

/// The 8-float loop, same shape with eight adds.
#[inline(never)]
pub fn shape8(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let f = w.filter_builder().with_components::<(P8, V8)>().build();
            f.iter(|it| {
                let mut ps = it.field::<P8>(1);
                let vs = it.field::<V8>(2);
                for i in 0..it.count() {
                    let p = ps.get_mut(i);
                    let v = vs.get(i);
                    p.a += v.a;
                    p.b += v.b;
                    p.c += v.c;
                    p.d += v.d;
                    p.e += v.e;
                    p.f += v.f;
                    p.g += v.g;
                    p.h += v.h;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    let f = w.filter_builder().with_components::<(P8, V8)>().build();
    f.iter(|it| {
        let ps = it.field::<P8>(1);
        for i in 0..it.count() {
            ck += ps.get(i).a as f64;
            break;
        }
    });
    (best, ck)
}

/// Every shape is now implemented for real, so this returns `Some` on all three.
pub fn run_shape(name: &str, reps: usize) -> Option<Report> {
    let hits = hit_count(10);
    let (update_ns, checksum) = if name == "f32x2" {
        let w = build_pairs(WORLD, hits);
        shape2(w, reps)
    } else if name == "f32x4" {
        let mut w = World::new();
        w.component::<P4>();
        w.component::<V4>();
        for i in 0..WORLD {
            if i < hits {
                w.entity()
                    .add::<P4>().set(P4 { a: 0.0, b: 0.0, c: 0.0, d: 0.0 })
                    .add::<V4>().set(V4 { a: 1.0 + i as f32, b: 0.5, c: 0.5, d: 0.5 });
            } else {
                w.entity().add::<P4>().set(P4 { a: 0.0, b: 0.0, c: 0.0, d: 0.0 });
            }
        }
        shape4(w, reps)
    } else {
        let mut w = World::new();
        w.component::<P8>();
        w.component::<V8>();
        for i in 0..WORLD {
            if i < hits {
                w.entity()
                    .add::<P8>().set(P8 { a: 0.0, b: 0.0, c: 0.0, d: 0.0, e: 0.0, f: 0.0, g: 0.0, h: 0.0 })
                    .add::<V8>().set(V8 {
                        a: 1.0 + i as f32,
                        b: 0.5,
                        c: 0.5,
                        d: 0.5,
                        e: 0.5,
                        f: 0.5,
                        g: 0.5,
                        h: 0.5,
                    });
            } else {
                w.entity()
                    .add::<P8>().set(P8 { a: 0.0, b: 0.0, c: 0.0, d: 0.0, e: 0.0, f: 0.0, g: 0.0, h: 0.0 });
            }
        }
        shape8(w, reps)
    };
    Some(Report {
        framework: "flecs 0.1",
        scenario: Box::leak(format!("shapes-{name}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: hits as f64,
        checksum,
    })
}

// ------------------------------------------------------------ random-access

#[inline(never)]
pub fn random_access(w: World, ents: &[flecs::Entity], reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            // f32 and black_box per repetition, like every other Rust column.
            let mut acc = 0.0f32;
            for &e in ents {
                // Entity::get returns &T -- it panics rather than returning Option if the
                // component is absent, so validity is checked first.
                if e.is_valid() {
                    acc += e.get::<OnlyPos>().x;
                }
            }
            std::hint::black_box(acc);
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    // Same read-back as the other columns: first 100 visited entities, f64.
    let mut ck = 0.0;
    for &e in ents.iter().take(100) {
        if e.is_valid() {
            ck += e.get::<OnlyPos>().x as f64;
        }
    }
    (best, ck)
}

pub fn run_random(reps: usize) -> Report {
    let mut w = World::new();
    w.component::<OnlyPos>();
    let mut ents = Vec::with_capacity(RA_WORLD);
    for i in 0..RA_WORLD {
        // `world.entity()` already returns an `Entity`; calling `.id()` would give
        // an EntityId, and there is no public way back from that.
        //
        // Non-zero component values, matching hecs/bevy/shipyard: with all-zero
        // `Pos` the checksum summed to 0.0, which cannot distinguish "the loop
        // ran and read zeros" from "the loop was optimised away".
        let e = w
            .entity()
            .add::<OnlyPos>()
            .set(OnlyPos {
                x: i as f32,
                y: 0.0,
            });
        ents.push(e);
    }
    // Same deterministic permutation as every other driver (0x5EED), not a
    // second access order.
    let shuffled = lcg_permutation(RA_WORLD, 0x5EED);
    let selected: Vec<flecs::Entity> = shuffled.iter().map(|&i| ents[i]).collect();
    let (update_ns, checksum) = random_access(w, &selected, reps);
    Report {
        framework: "flecs 0.1",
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
            let mut w = World::new();
            w.component::<Pos>();
            w.component::<All>();
            w.component::<Vel>();
            let mut ids = Vec::with_capacity(N);
            for i in 0..N {
                // Keep `Entity`, not `EntityId`: `destruct` is on Entity.
                let e = if i < N / 2 {
                    w.entity()
                        .add::<Pos>().set(Pos { x: 0.0, y: 0.0 }).add::<All>()
                        .add::<Vel>().set(Vel { x: 1.0, y: 0.5 })
                } else {
                    w.entity().add::<Pos>().set(Pos { x: 0.0, y: 0.0 }).add::<All>()
                };
                ids.push(e);
            }
            for &e in ids.iter().take(DESPAWN) {
                e.destruct();
            }
            for _ in 0..RESPAWN {
                w.entity()
                    .add::<Pos>().set(Pos { x: 0.0, y: 0.0 }).add::<All>()
                    .add::<Vel>().set(Vel { x: 2.0, y: 0.25 });
            }
            let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
            f.iter(|it| {
                let mut positions = it.field::<Pos>(1);
                let velocities = it.field::<Vel>(2);
                for i in 0..it.count() {
                    positions.get_mut(i).x += velocities.get(i).x;
                }
            });
            acc += N as f64;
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
        framework: "flecs 0.1",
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
    let mut ck = 0.0;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let f = w.filter_builder().with_components::<(Pos, All)>().build();
            f.iter(|it| {
                let mut ps = it.field::<Pos>(1);
                for i in 0..it.count() {
                    ps.get_mut(i).x += 1.0;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
            let mut c = 0.0;
            let f = w.filter_builder().with_components::<(Pos, All)>().build();
            f.iter(|it| {
                let ps = it.field::<Pos>(1);
                for i in 0..it.count() {
                    c += ps.get(i).x as f64;
                }
            });
            ck = c;
        }
    }
    (best, ck)
}

/// flecs 0.1.5 cannot express this one: a one-component filter needs a
/// `ComponentGroup` impl for a one-element tuple, which the crate does not have,
/// and `(Pos, Vel)` only matches the four archetypes that carry `Vel`. Rather
/// than report a number from a partial walk, this returns `None`.
pub fn run_many_archetypes(_reps: usize) -> Option<Report> {
    None
}


// -------------------------------------------------------------------- scale

#[inline(never)]
pub fn scale(mut w: World, half: usize, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
            f.iter(|it| {
                let mut positions = it.field::<Pos>(1);
                let velocities = it.field::<Vel>(2);
                for i in 0..it.count() {
                    positions.get_mut(i).x += velocities.get(i).x;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
    f.iter(|it| {
        let ps = it.field::<Pos>(1);
        for i in 0..it.count() {
            ck += ps.get(i).x as f64;
            break;
        }
    });
    let _ = half;
    (best, ck)
}

pub fn run_scale(n: usize) -> Report {
    let half = n / 2;
    let mut w = World::new();
    w.component::<Pos>();
    w.component::<All>();
    w.component::<Vel>();
    for i in 0..n {
        if i < half {
            w.entity()
                .add::<Pos>().set(Pos { x: 0.0, y: 0.0 }).add::<All>()
                .add::<Vel>().set(Vel { x: 1.0, y: 0.5 });
        } else {
            w.entity().add::<Pos>().set(Pos { x: 0.0, y: 0.0 }).add::<All>();
        }
    }
    let reps = std::cmp::max(20, std::cmp::min(2000, 200_000_000 / std::cmp::max(1, n)));
    let (update_ns, checksum) = scale(w, half, reps);
    Report {
        framework: "flecs 0.1",
        scenario: Box::leak(format!("scale-{n}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: half as f64,
        checksum,
    }
}

// ------------------------------------------------------- three components

#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct Health {
    pub v: f32,
}

fn build_three(n: usize, hits: usize) -> World {
    let mut w = World::new();
    w.component::<Pos>();
    w.component::<Vel>();
    w.component::<Health>();
    for i in 0..n {
        if i < hits {
            w.entity()
                .add::<Pos>().set(Pos { x: 0.0, y: 0.0 })
                .add::<Vel>().set(Vel { x: 1.0, y: 0.5 })
                .add::<Health>().set(Health { v: 1.0 });
        } else {
            w.entity().add::<Pos>().set(Pos { x: 0.0, y: 0.0 });
        }
    }
    w
}

#[inline(never)]
pub fn three(mut w: World, hits: usize, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let f = w
                .filter_builder()
                .with_components::<(Pos, Vel, Health)>()
                .build();
            f.iter(|it| {
                let mut ps = it.field::<Pos>(1);
                let vs = it.field::<Vel>(2);
                let hs = it.field::<Health>(3);
                for i in 0..it.count() {
                    let p = ps.get_mut(i);
                    let v = vs.get(i);
                    let h = hs.get(i);
                    p.x += v.x;
                    p.y += v.y + h.v * 0.5;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    let f = w
        .filter_builder()
        .with_components::<(Pos, Vel, Health)>()
        .build();
    f.iter(|it| {
        let ps = it.field::<Pos>(1);
        for i in 0..it.count() {
            ck += ps.get(i).x as f64;
        }
    });
    let _ = hits;
    (best, ck)
}

pub fn run_three(reps: usize) -> Report {
    let hits = THREE_HITS;
    let (build_ns, w) = time_ns(|| build_three(WORLD, hits));
    let (update_ns, checksum) = three(w, hits, reps);
    Report {
        framework: "flecs 0.1",
        scenario: "three-components",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------- multi-query

#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct Qa { pub x: f32, pub y: f32 }
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct Qb { pub x: f32, pub y: f32 }
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct Qc { pub x: f32, pub y: f32 }
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct Qd { pub x: f32, pub y: f32 }

fn build_multi(n: usize) -> World {
    let mut w = World::new();
    w.component::<Qa>();
    w.component::<Qb>();
    w.component::<Qc>();
    w.component::<Qd>();
    for _ in 0..n {
        w.entity()
            .add::<Qa>().set(Qa { x: 0.0, y: 0.0 })
            .add::<Qb>().set(Qb { x: 1.0, y: 0.5 })
            .add::<Qc>().set(Qc { x: 2.0, y: 0.25 })
            .add::<Qd>().set(Qd { x: 3.0, y: 0.125 });
    }
    w
}

#[inline(never)]
pub fn multi(mut w: World, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let f = w.filter_builder().with_components::<(Qa, Qb)>().build();
            f.iter(|it| {
                let mut as_ = it.field::<Qa>(1);
                let bs = it.field::<Qb>(2);
                for i in 0..it.count() {
                    let a = as_.get_mut(i);
                    let b = bs.get(i);
                    a.x = b.x + 1.0;
                    a.y = b.y + 0.5;
                }
            });
            let f = w.filter_builder().with_components::<(Qb, Qc)>().build();
            f.iter(|it| {
                let mut bs = it.field::<Qb>(1);
                let cs = it.field::<Qc>(2);
                for i in 0..it.count() {
                    let b = bs.get_mut(i);
                    let c = cs.get(i);
                    b.x = c.x + 1.0;
                    b.y = c.y + 0.5;
                }
            });
            let f = w.filter_builder().with_components::<(Qc, Qd)>().build();
            f.iter(|it| {
                let mut cs = it.field::<Qc>(1);
                let ds = it.field::<Qd>(2);
                for i in 0..it.count() {
                    let c = cs.get_mut(i);
                    let d = ds.get(i);
                    c.x = d.x + 1.0;
                    c.y = d.y + 0.5;
                }
            });
            let f = w.filter_builder().with_components::<(Qd, Qa)>().build();
            f.iter(|it| {
                let mut ds = it.field::<Qd>(1);
                let as_ = it.field::<Qa>(2);
                for i in 0..it.count() {
                    let d = ds.get_mut(i);
                    let a = as_.get(i);
                    d.x = a.x + 1.0;
                    d.y = a.y + 0.5;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    let f = w
        .filter_builder()
        .with_components::<(Qa, Qb, Qc, Qd)>()
        .build();
    f.iter(|it| {
        let as_ = it.field::<Qa>(1);
        let bs = it.field::<Qb>(2);
        let cs = it.field::<Qc>(3);
        let ds = it.field::<Qd>(4);
        for i in 0..it.count() {
            ck += (as_.get(i).x + bs.get(i).x + cs.get(i).x + ds.get(i).x) as f64;
        }
    });
    (best, ck)
}

pub fn run_multi(reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| build_multi(WORLD));
    let (update_ns, checksum) = multi(w, reps);
    Report {
        framework: "flecs 0.1",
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
        w.component::<Pos>();
        w.component::<Vel>();
        let mut ents = Vec::with_capacity(WORLD);
        for _ in 0..WORLD {
            ents.push(w.entity().add::<Pos>().set(Pos { x: 0.0, y: 0.0 }));
        }
        let first = ents[..hits].to_vec();
        (w, first)
    });
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            for e in &first {
                e.add::<Vel>().set(Vel { x: 1.0, y: 0.5 });
            }
            for e in &first {
                e.remove::<Vel>();
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    for e in &first {
        e.add::<Vel>().set(Vel { x: 1.0, y: 0.5 });
    }
    let mut ck = 0.0;
    let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
    f.iter(|it| ck += it.count() as f64);
    for e in &first {
        e.remove::<Vel>();
    }
    Report {
        framework: "flecs 0.1",
        scenario: "structural",
        build_ns,
        update_ns: best,
        visited: hits as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------------- spawn

fn build_spawn() -> World {
    let mut w = World::new();
    w.component::<Pos>();
    w.component::<Vel>();
    for i in 0..WORLD {
        w.entity()
            .add::<Pos>().set(Pos { x: 0.0, y: 0.0 })
            .add::<Vel>().set(Vel { x: 1.0 + i as f32, y: 0.5 });
    }
    w
}

pub fn run_spawn(_reps: usize) -> Report {
    let (build_ns, w) = time_ns(build_spawn);
    let mut ck = 0.0;
    let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
    f.iter(|it| {
        ck = it.count() as f64;
    });
    Report {
        framework: "flecs 0.1",
        scenario: "spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------- random-write

pub fn run_random_write(reps: usize) -> Report {
    let mut w = World::new();
    w.component::<OnlyPos>();
    let mut ents = Vec::with_capacity(RA_WORLD);
    for i in 0..RA_WORLD {
        ents.push(
            w.entity()
                .add::<OnlyPos>()
                .set(OnlyPos { x: i as f32, y: 0.0 }),
        );
    }
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for &i in &order {
                    // `Entity::get_mut` is flecs' single-entity mutable access;
                    // Entity is Copy, so a copy can take the mutable borrow.
                    let mut e = ents[i];
                    e.get_mut::<OnlyPos>().x += 1.0;
                }
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    for &i in order.iter().take(100) {
        ck += ents[i].get::<OnlyPos>().x as f64;
    }
    Report {
        framework: "flecs 0.1",
        scenario: "random-write",
        build_ns: 0.0,
        update_ns,
        visited: RA_WORLD as f64,
        checksum: ck,
    }
}

// ----------------------------------------------------------- fragmentation

#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct T0;
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct T1;
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct T2;
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct T3;
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct T4;
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct T5;
#[derive(Copy, Clone, Default, Debug, PartialEq)]
pub struct T6;

fn build_frag() -> World {
    let mut w = World::new();
    w.component::<Pos>();
    w.component::<Vel>();
    w.component::<T0>();
    w.component::<T1>();
    w.component::<T2>();
    w.component::<T3>();
    w.component::<T4>();
    w.component::<T5>();
    w.component::<T6>();
    for i in 0..FRAG_WORLD {
        let a = i % FRAG_ARCH;
        let mut e = w
            .entity()
            .add::<Pos>().set(Pos { x: 0.0, y: 0.0 })
            .add::<Vel>().set(Vel { x: 1.0, y: 0.5 });
        if (a & 1) != 0 { e = e.add::<T0>(); }
        if (a & 2) != 0 { e = e.add::<T1>(); }
        if (a & 4) != 0 { e = e.add::<T2>(); }
        if (a & 8) != 0 { e = e.add::<T3>(); }
        if (a & 16) != 0 { e = e.add::<T4>(); }
        if (a & 32) != 0 { e = e.add::<T5>(); }
        if (a & 64) != 0 { e = e.add::<T6>(); }
    }
    w
}

pub fn run_fragmentation(reps: usize) -> Report {
    let (build_ns, mut w) = time_ns(build_frag);
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
            f.iter(|it| {
                let mut positions = it.field::<Pos>(1);
                let velocities = it.field::<Vel>(2);
                for i in 0..it.count() {
                    let p = positions.get_mut(i);
                    let v = velocities.get(i);
                    p.x += v.x;
                    p.y += v.y;
                }
            });
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let mut ck = 0.0;
    let f = w.filter_builder().with_components::<(Pos, Vel)>().build();
    f.iter(|it| {
        let ps = it.field::<Pos>(1);
        for i in 0..it.count() {
            ck += ps.get(i).x as f64;
        }
    });
    Report {
        framework: "flecs 0.1",
        scenario: "fragmentation",
        build_ns,
        update_ns: best,
        visited: FRAG_WORLD as f64,
        checksum: ck,
    }
}
