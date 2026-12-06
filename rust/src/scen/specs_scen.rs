//! specs 0.20 across the scenarios.
//!
//! specs drives everything through `System`, so each scenario is a dispatcher
//! run rather than a plain loop. That is specs' own API; bypassing it would
//! measure something the library does not do.

use super::common::*;
use specs::prelude::*;
use specs::{Join, ReadStorage, System, VecStorage, WriteStorage};

pub struct Pos(pub f32, pub f32);
impl Component for Pos { type Storage = VecStorage<Pos>; }
pub struct Vel(pub f32, pub f32);
impl Component for Vel { type Storage = VecStorage<Vel>; }
pub struct P4(pub f32, pub f32, pub f32, pub f32);
impl Component for P4 { type Storage = VecStorage<P4>; }
pub struct V4(pub f32, pub f32, pub f32, pub f32);
impl Component for V4 { type Storage = VecStorage<V4>; }
pub struct P8(pub f32, pub (f32, f32, f32, f32, f32, f32, f32));
impl Component for P8 { type Storage = VecStorage<P8>; }
pub struct V8(pub f32, pub (f32, f32, f32, f32, f32, f32, f32));
impl Component for V8 { type Storage = VecStorage<V8>; }
pub struct OnlyPos(pub f32, pub f32);
impl Component for OnlyPos { type Storage = VecStorage<OnlyPos>; }

pub struct Sys2;
impl<'a> System<'a> for Sys2 {
    type SystemData = (ReadStorage<'a, Vel>, WriteStorage<'a, Pos>);
    fn run(&mut self, (vel, mut pos): Self::SystemData) {
        (&mut pos, &vel).join().for_each(|(p, v)| {
            p.0 += v.0;
            p.1 += v.1;
        });
    }
}

pub struct Sys4;
impl<'a> System<'a> for Sys4 {
    type SystemData = (ReadStorage<'a, V4>, WriteStorage<'a, P4>);
    fn run(&mut self, (vel, mut pos): Self::SystemData) {
        (&mut pos, &vel).join().for_each(|(p, v)| {
            p.0 += v.0;
            p.1 += v.1;
            p.2 += v.2;
            p.3 += v.3;
        });
    }
}

pub struct Sys8;
impl<'a> System<'a> for Sys8 {
    type SystemData = (ReadStorage<'a, V8>, WriteStorage<'a, P8>);
    fn run(&mut self, (vel, mut pos): Self::SystemData) {
        (&mut pos, &vel).join().for_each(|(p, v)| {
            p.0 += v.0;
            let (a, b, c, d, e, f, g) = p.1;
            let (va, vb, vc, vd, ve, vf, vg) = v.1;
            p.1 = (a + va, b + vb, c + vc, d + vd, e + ve, f + vf, g + vg);
        });
    }
}

fn build_pairs(n: usize, hits: usize) -> World {
    let mut w = World::new();
    w.register::<Pos>();
    w.register::<Vel>();
    let ents: Vec<Entity> = w.entities().create_iter().take(n).collect();
    let mut positions = w.write_storage::<Pos>();
    let mut velocities = w.write_storage::<Vel>();
    for (i, e) in ents.iter().enumerate() {
        positions.insert(*e, Pos(0.0, 0.0)).unwrap();
        if i < hits {
            velocities.insert(*e, Vel(1.0 + i as f32, 0.5)).unwrap();
        }
    }
    drop(positions);
    drop(velocities);
    w
}

#[inline(never)]
pub fn sparse(mut w: World, reps: usize) -> (f64, f64) {
    let mut d = DispatcherBuilder::new().with(Sys2, "s", &[]).build();
    d.setup(&mut w);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                d.dispatch(&w);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    {
        let pos = w.read_storage::<Pos>();
        for p in (&pos).join() {
            ck += p.0 as f64;
        }
    }
    (update_ns, ck)
}

pub fn run_sparse(pct: usize, reps: usize) -> Report {
    let hits = hit_count(pct);
    let (build_ns, w) = time_ns(|| build_pairs(WORLD, hits));
    let (update_ns, checksum) = sparse(w, reps);
    Report {
        framework: "specs 0.20",
        scenario: Box::leak(format!("sparse-{pct}").into_boxed_str()),
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

#[inline(never)]
pub fn shape2(mut w: World, reps: usize) -> (f64, f64) {
    let mut d = DispatcherBuilder::new().with(Sys2, "s", &[]).build();
    d.setup(&mut w);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                d.dispatch(&w);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    {
        let pos = w.read_storage::<Pos>();
        for p in (&pos).join() { ck += p.0 as f64; }
    }
    (update_ns, ck)
}

#[inline(never)]
pub fn shape4(mut w: World, reps: usize) -> (f64, f64) {
    let mut d = DispatcherBuilder::new().with(Sys4, "s", &[]).build();
    d.setup(&mut w);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                d.dispatch(&w);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    {
        let pos = w.read_storage::<P4>();
        for p in (&pos).join() { ck += p.0 as f64; }
    }
    (update_ns, ck)
}

#[inline(never)]
pub fn shape8(mut w: World, reps: usize) -> (f64, f64) {
    let mut d = DispatcherBuilder::new().with(Sys8, "s", &[]).build();
    d.setup(&mut w);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                d.dispatch(&w);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    {
        let pos = w.read_storage::<P8>();
        for p in (&pos).join() { ck += p.0 as f64; }
    }
    (update_ns, ck)
}

pub fn run_shape(name: &str, reps: usize) -> Report {
    let hits = hit_count(10);
    let (w, f): (World, fn(World, usize) -> (f64, f64)) = match name {
        "f32x2" => (build_pairs(WORLD, hits), shape2),
        "f32x4" => {
            let mut w = World::new();
            w.register::<P4>();
            w.register::<V4>();
            let ents: Vec<Entity> = w.entities().create_iter().take(WORLD).collect();
            let mut ps = w.write_storage::<P4>();
            let mut vs = w.write_storage::<V4>();
            for (i, e) in ents.iter().enumerate() {
                ps.insert(*e, P4(0.0, 0.0, 0.0, 0.0)).unwrap();
                if i < hits {
                    vs.insert(*e, V4(1.0 + i as f32, 0.5, 0.25, 0.125)).unwrap();
                }
            }
            drop(ps);
            drop(vs);
            (w, shape4)
        }
        _ => {
            let mut w = World::new();
            w.register::<P8>();
            w.register::<V8>();
            let ents: Vec<Entity> = w.entities().create_iter().take(WORLD).collect();
            let mut ps = w.write_storage::<P8>();
            let mut vs = w.write_storage::<V8>();
            for (i, e) in ents.iter().enumerate() {
                ps.insert(*e, P8(0.0, (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0))).unwrap();
                if i < hits {
                    vs.insert(
                        *e,
                        V8(1.0 + i as f32, (0.5, 0.25, 0.125, 0.0625, 0.5, 0.5, 0.5)),
                    )
                    .unwrap();
                }
            }
            drop(ps);
            drop(vs);
            (w, shape8)
        }
    };
    let (update_ns, checksum) = f(w, reps);
    Report {
        framework: "specs 0.20",
        scenario: Box::leak(format!("shapes-{name}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// Extra component types for many-archetypes, mirroring hecs_scen.
pub struct Tag(pub i32);
impl Component for Tag { type Storage = VecStorage<Tag>; }
pub struct Exact;
impl Component for Exact { type Storage = VecStorage<Exact>; }

// ---------------------------------------------------------------- lifecycle

pub struct SysLifecycle;
impl<'a> System<'a> for SysLifecycle {
    type SystemData = (ReadStorage<'a, Vel>, WriteStorage<'a, Pos>);
    fn run(&mut self, (vel, mut pos): Self::SystemData) {
        (&mut pos, &vel).join().for_each(|(p, v)| {
            p.0 += v.0;
        });
    }
}

/// Spawn / despawn / respawn churn, matching hecs_scen::lifecycle.
///
/// specs' `World` is rebuilt each rep because the scenario is about the cost of
/// building and tearing down entity storage, not about reusing one world.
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
            w.register::<Pos>();
            w.register::<Vel>();
            let ents: Vec<Entity> = w.entities().create_iter().take(N).collect();
            {
                let mut positions = w.write_storage::<Pos>();
                let mut velocities = w.write_storage::<Vel>();
                for (i, e) in ents.iter().enumerate() {
                    positions.insert(*e, Pos(0.0, 0.0)).unwrap();
                    if i < N / 2 {
                        velocities.insert(*e, Vel(1.0, 0.5)).unwrap();
                    }
                }
            }
            for &e in ents.iter().take(DESPAWN) {
                let _ = w.delete_entity(e);
            }
            for _ in 0..RESPAWN {
                let e = w.entities().create();
                w.write_storage::<Pos>().insert(e, Pos(0.0, 0.0)).unwrap();
                w.write_storage::<Vel>().insert(e, Vel(2.0, 0.25)).unwrap();
            }
            let mut d = DispatcherBuilder::new().with(SysLifecycle, "s", &[]).build();
            d.setup(&mut w);
            d.dispatch(&w);
            w.maintain();
            acc += ents.len() as f64;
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
        framework: "specs 0.20",
        scenario: "lifecycle",
        build_ns: 0.0,
        update_ns,
        visited: WORLD as f64,
        checksum,
    }
}

// ------------------------------------------------------------ many-archetypes

pub struct SysPos;
impl<'a> System<'a> for SysPos {
    type SystemData = WriteStorage<'a, Pos>;
    fn run(&mut self, mut pos: Self::SystemData) {
        (&mut pos).join().for_each(|p| {
            p.0 += 1.0;
        });
    }
}

/// Eight component-set combinations, one query over all of them.
///
/// Same layout as hecs_scen::many_archetypes. specs stores each component in a
/// separate `VecStorage`, so "archetype" here means the join's mask walk rather
/// than a contiguous block — that difference is exactly what the scenario is
/// meant to expose.
#[inline(never)]
pub fn many_archetypes(reps: usize) -> (f64, f64) {
    const N: usize = 8000;
    const ARCH: usize = 8;

    let mut best = f64::INFINITY;
    let mut ck = 0.0;
    for _ in 0..RUNS {
        let mut w = World::new();
        w.register::<Pos>();
        w.register::<Vel>();
        w.register::<Tag>();
        w.register::<Exact>();
        let ents: Vec<Entity> = w.entities().create_iter().take(N).collect();
        {
            let mut positions = w.write_storage::<Pos>();
            let mut velocities = w.write_storage::<Vel>();
            let mut tags = w.write_storage::<Tag>();
            let mut exacts = w.write_storage::<Exact>();
            for (i, e) in ents.iter().enumerate() {
                positions.insert(*e, Pos(0.0, 0.0)).unwrap();
                match i % ARCH {
                    0 => {}
                    1 => { velocities.insert(*e, Vel(1.0, 0.5)).unwrap(); }
                    2 => { tags.insert(*e, Tag(1)).unwrap(); }
                    3 => {
                        velocities.insert(*e, Vel(1.0, 0.5)).unwrap();
                        tags.insert(*e, Tag(1)).unwrap();
                    }
                    4 => { exacts.insert(*e, Exact).unwrap(); }
                    5 => {
                        velocities.insert(*e, Vel(1.0, 0.5)).unwrap();
                        exacts.insert(*e, Exact).unwrap();
                    }
                    6 => {
                        tags.insert(*e, Tag(1)).unwrap();
                        exacts.insert(*e, Exact).unwrap();
                    }
                    _ => {
                        velocities.insert(*e, Vel(1.0, 0.5)).unwrap();
                        tags.insert(*e, Tag(1)).unwrap();
                        exacts.insert(*e, Exact).unwrap();
                    }
                }
            }
        }
        let mut d = DispatcherBuilder::new().with(SysPos, "s", &[]).build();
        d.setup(&mut w);
        let t = std::time::Instant::now();
        for _ in 0..reps {
            d.dispatch(&w);
            w.maintain();
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
            let positions = w.read_storage::<Pos>();
            let mut c = 0.0;
            for p in (&positions).join() { c += p.0 as f64; }
            ck = c;
        }
    }
    (best, ck)
}

pub fn run_many_archetypes(reps: usize) -> Report {
    let (update_ns, checksum) = many_archetypes(reps);
    Report {
        framework: "specs 0.20",
        scenario: "many-archetypes",
        build_ns: 0.0,
        update_ns,
        visited: 8000.0,
        checksum,
    }
}

// -------------------------------------------------------------------- scale

/// Entity-count scaling, matching hecs_scen::run_scale.
///
/// specs goes through a dispatcher like every other scenario, because that is
/// how the library is meant to be driven.
#[inline(never)]
pub fn scale(mut w: World, half: usize, reps: usize) -> (f64, f64) {
    let mut d = DispatcherBuilder::new().with(Sys2, "s", &[]).build();
    d.setup(&mut w);
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            d.dispatch(&w);
            w.maintain();
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let positions = w.read_storage::<Pos>();
    let mut ck = 0.0;
    for p in (&positions).join() {
        ck += p.0 as f64;
        break;
    }
    let _ = half;
    (best, ck)
}

pub fn run_scale(n: usize) -> Report {
    let half = n / 2;
    let mut w = World::new();
    w.register::<Pos>();
    w.register::<Vel>();
    let ents: Vec<Entity> = w.entities().create_iter().take(n).collect();
    {
        let mut positions = w.write_storage::<Pos>();
        let mut velocities = w.write_storage::<Vel>();
        for (i, e) in ents.iter().enumerate() {
            positions.insert(*e, Pos(0.0, 0.0)).unwrap();
            if i < half {
                velocities.insert(*e, Vel(1.0, 0.5)).unwrap();
            }
        }
    }
    let reps = std::cmp::max(20, std::cmp::min(2000, 200_000_000 / std::cmp::max(1, n)));
    let (update_ns, checksum) = scale(w, half, reps);
    Report {
        framework: "specs 0.20",
        scenario: Box::leak(format!("scale-{n}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: half as f64,
        checksum,
    }
}

// ------------------------------------------------------- three components

pub struct Health(pub f32);
impl Component for Health { type Storage = VecStorage<Health>; }

pub struct Sys3;
impl<'a> System<'a> for Sys3 {
    type SystemData = (ReadStorage<'a, Vel>, WriteStorage<'a, Pos>, ReadStorage<'a, Health>);
    fn run(&mut self, (vel, mut pos, health): Self::SystemData) {
        (&mut pos, &vel, &health).join().for_each(|(p, v, h)| {
            p.0 += v.0;
            p.1 += v.1 + h.0 * 0.5;
        });
    }
}

fn build_three(n: usize, hits: usize) -> World {
    let mut w = World::new();
    w.register::<Pos>();
    w.register::<Vel>();
    w.register::<Health>();
    let ents: Vec<Entity> = w.entities().create_iter().take(n).collect();
    let mut positions = w.write_storage::<Pos>();
    let mut velocities = w.write_storage::<Vel>();
    let mut healths = w.write_storage::<Health>();
    for (i, e) in ents.iter().enumerate() {
        positions.insert(*e, Pos(0.0, 0.0)).unwrap();
        if i < hits {
            velocities.insert(*e, Vel(1.0, 0.5)).unwrap();
            healths.insert(*e, Health(1.0)).unwrap();
        }
    }
    drop(positions);
    drop(velocities);
    drop(healths);
    w
}

#[inline(never)]
pub fn three(mut w: World, hits: usize, reps: usize) -> (f64, f64) {
    let mut d = DispatcherBuilder::new().with(Sys3, "s3", &[]).build();
    d.setup(&mut w);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                d.dispatch(&w);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    {
        let pos = w.read_storage::<Pos>();
        for p in (&pos).join() {
            ck += p.0 as f64;
        }
    }
    let _ = hits;
    (update_ns, ck)
}

pub fn run_three(reps: usize) -> Report {
    let hits = THREE_HITS;
    let (build_ns, w) = time_ns(|| build_three(WORLD, hits));
    let (update_ns, checksum) = three(w, hits, reps);
    Report {
        framework: "specs 0.20",
        scenario: "three-components",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------- multi-query

pub struct Qa(pub f32, pub f32);
impl Component for Qa { type Storage = VecStorage<Qa>; }
pub struct Qb(pub f32, pub f32);
impl Component for Qb { type Storage = VecStorage<Qb>; }
pub struct Qc(pub f32, pub f32);
impl Component for Qc { type Storage = VecStorage<Qc>; }
pub struct Qd(pub f32, pub f32);
impl Component for Qd { type Storage = VecStorage<Qd>; }

pub struct MQa;
impl<'a> System<'a> for MQa {
    type SystemData = (WriteStorage<'a, Qa>, ReadStorage<'a, Qb>);
    fn run(&mut self, (mut a, b): Self::SystemData) {
        (&mut a, &b).join().for_each(|(a, b)| {
            a.0 = b.0 + 1.0;
            a.1 = b.1 + 0.5;
        });
    }
}

pub struct MQb;
impl<'a> System<'a> for MQb {
    type SystemData = (WriteStorage<'a, Qb>, ReadStorage<'a, Qc>);
    fn run(&mut self, (mut b, c): Self::SystemData) {
        (&mut b, &c).join().for_each(|(b, c)| {
            b.0 = c.0 + 1.0;
            b.1 = c.1 + 0.5;
        });
    }
}

pub struct MQc;
impl<'a> System<'a> for MQc {
    type SystemData = (WriteStorage<'a, Qc>, ReadStorage<'a, Qd>);
    fn run(&mut self, (mut c, d): Self::SystemData) {
        (&mut c, &d).join().for_each(|(c, d)| {
            c.0 = d.0 + 1.0;
            c.1 = d.1 + 0.5;
        });
    }
}

pub struct MQd;
impl<'a> System<'a> for MQd {
    type SystemData = (WriteStorage<'a, Qd>, ReadStorage<'a, Qa>);
    fn run(&mut self, (mut d, a): Self::SystemData) {
        (&mut d, &a).join().for_each(|(d, a)| {
            d.0 = a.0 + 1.0;
            d.1 = a.1 + 0.5;
        });
    }
}

fn build_multi(n: usize) -> World {
    let mut w = World::new();
    w.register::<Qa>();
    w.register::<Qb>();
    w.register::<Qc>();
    w.register::<Qd>();
    let ents: Vec<Entity> = w.entities().create_iter().take(n).collect();
    let mut a = w.write_storage::<Qa>();
    let mut b = w.write_storage::<Qb>();
    let mut c = w.write_storage::<Qc>();
    let mut d = w.write_storage::<Qd>();
    for e in ents.iter() {
        a.insert(*e, Qa(0.0, 0.0)).unwrap();
        b.insert(*e, Qb(1.0, 0.5)).unwrap();
        c.insert(*e, Qc(2.0, 0.25)).unwrap();
        d.insert(*e, Qd(3.0, 0.125)).unwrap();
    }
    drop(a);
    drop(b);
    drop(c);
    drop(d);
    w
}

#[inline(never)]
pub fn multi(mut w: World, reps: usize) -> (f64, f64) {
    let mut d = DispatcherBuilder::new()
        .with(MQa, "qa", &[])
        .with(MQb, "qb", &[])
        .with(MQc, "qc", &[])
        .with(MQd, "qd", &[])
        .build();
    d.setup(&mut w);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                d.dispatch(&w);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    {
        let a = w.read_storage::<Qa>();
        let b = w.read_storage::<Qb>();
        let c = w.read_storage::<Qc>();
        let d = w.read_storage::<Qd>();
        for (a, b, c, d) in (&a, &b, &c, &d).join() {
            ck += (a.0 + b.0 + c.0 + d.0) as f64;
        }
    }
    (update_ns, ck)
}

pub fn run_multi(reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| build_multi(WORLD));
    let (update_ns, checksum) = multi(w, reps);
    Report {
        framework: "specs 0.20",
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
        w.register::<Pos>();
        w.register::<Vel>();
        let ents: Vec<Entity> = w.entities().create_iter().take(WORLD).collect();
        let mut pos = w.write_storage::<Pos>();
        for e in &ents {
            pos.insert(*e, Pos(0.0, 0.0)).unwrap();
        }
        drop(pos);
        let first = ents[..hits].to_vec();
        (w, first)
    });
    let mut vel = w.write_storage::<Vel>();
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for e in &first {
                    vel.insert(*e, Vel(1.0, 0.5)).unwrap();
                }
                for e in &first {
                    vel.remove(*e);
                }
            }
        });
        ns / reps as f64
    });
    for e in &first {
        vel.insert(*e, Vel(1.0, 0.5)).unwrap();
    }
    let ck = (&vel).join().count() as f64;
    for e in &first {
        vel.remove(*e);
    }
    Report {
        framework: "specs 0.20",
        scenario: "structural",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum: ck,
    }
}

// ------------------------------------------------------------------- spawn

pub fn run_spawn(_reps: usize) -> Report {
    let (build_ns, w) = time_ns(|| build_pairs(WORLD, WORLD));
    let ck = {
        let pos = w.read_storage::<Pos>();
        (&pos).join().count() as f64
    };
    Report {
        framework: "specs 0.20",
        scenario: "spawn",
        build_ns: 0.0,
        update_ns: build_ns,
        visited: WORLD as f64,
        checksum: ck,
    }
}

// ----------------------------------------------------------- fragmentation

pub struct T0(pub i32);
impl Component for T0 { type Storage = VecStorage<T0>; }
pub struct T1(pub i32);
impl Component for T1 { type Storage = VecStorage<T1>; }
pub struct T2(pub i32);
impl Component for T2 { type Storage = VecStorage<T2>; }
pub struct T3(pub i32);
impl Component for T3 { type Storage = VecStorage<T3>; }
pub struct T4(pub i32);
impl Component for T4 { type Storage = VecStorage<T4>; }
pub struct T5(pub i32);
impl Component for T5 { type Storage = VecStorage<T5>; }
pub struct T6(pub i32);
impl Component for T6 { type Storage = VecStorage<T6>; }

fn build_frag() -> World {
    let mut w = World::new();
    w.register::<Pos>();
    w.register::<Vel>();
    w.register::<T0>();
    w.register::<T1>();
    w.register::<T2>();
    w.register::<T3>();
    w.register::<T4>();
    w.register::<T5>();
    w.register::<T6>();
    let ents: Vec<Entity> = w.entities().create_iter().take(FRAG_WORLD).collect();
    let mut positions = w.write_storage::<Pos>();
    let mut velocities = w.write_storage::<Vel>();
    let mut t0 = w.write_storage::<T0>();
    let mut t1 = w.write_storage::<T1>();
    let mut t2 = w.write_storage::<T2>();
    let mut t3 = w.write_storage::<T3>();
    let mut t4 = w.write_storage::<T4>();
    let mut t5 = w.write_storage::<T5>();
    let mut t6 = w.write_storage::<T6>();
    for (i, e) in ents.iter().enumerate() {
        positions.insert(*e, Pos(0.0, 0.0)).unwrap();
        velocities.insert(*e, Vel(1.0, 0.5)).unwrap();
        let a = i % FRAG_ARCH;
        if (a & 1) != 0 { t0.insert(*e, T0(0)).unwrap(); }
        if (a & 2) != 0 { t1.insert(*e, T1(0)).unwrap(); }
        if (a & 4) != 0 { t2.insert(*e, T2(0)).unwrap(); }
        if (a & 8) != 0 { t3.insert(*e, T3(0)).unwrap(); }
        if (a & 16) != 0 { t4.insert(*e, T4(0)).unwrap(); }
        if (a & 32) != 0 { t5.insert(*e, T5(0)).unwrap(); }
        if (a & 64) != 0 { t6.insert(*e, T6(0)).unwrap(); }
    }
    drop(positions);
    drop(velocities);
    drop(t0);
    drop(t1);
    drop(t2);
    drop(t3);
    drop(t4);
    drop(t5);
    drop(t6);
    w
}

pub fn run_fragmentation(reps: usize) -> Report {
    let (build_ns, mut w) = time_ns(build_frag);
    // specs' query path goes through a dispatcher, like every other scenario.
    let mut d = DispatcherBuilder::new().with(Sys2, "s", &[]).build();
    d.setup(&mut w);
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                d.dispatch(&w);
            }
        });
        ns / reps as f64
    });
    let mut ck = 0.0;
    {
        let pos = w.read_storage::<Pos>();
        for p in (&pos).join() {
            ck += p.0 as f64;
        }
    }
    Report {
        framework: "specs 0.20",
        scenario: "fragmentation",
        build_ns,
        update_ns,
        visited: FRAG_WORLD as f64,
        checksum: ck,
    }
}
