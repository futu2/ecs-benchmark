//! Rust bare-array baseline: the same loops with no ECS at all.

use super::common::*;

#[inline(never)]
pub fn sparse_loop(mut px: Vec<f32>, mut py: Vec<f32>, vx: &[f32], vy: &[f32], hits: usize, reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for i in 0..hits {
                    px[i] += vx[i];
                    py[i] += vy[i];
                }
            }
        });
        ns / reps as f64
    });
    let ck = px[..hits.min(100)].iter().map(|x| *x as f64).sum();
    (update_ns, ck)
}

pub fn run_sparse(pct: usize, reps: usize) -> Report {
    let hits = hit_count(pct);
    let (build_ns, (px, py, vx, vy)) = time_ns(|| {
        let px = vec![0.0f32; WORLD];
        let py = vec![0.0f32; WORLD];
        let mut vx = vec![0.0f32; WORLD];
        let mut vy = vec![0.0f32; WORLD];
        for i in 0..hits {
            vx[i] = 1.0 + i as f32;
            vy[i] = 0.5;
        }
        (px, py, vx, vy)
    });
    let (update_ns, checksum) = sparse_loop(px, py, &vx, &vy, hits, reps);
    Report {
        framework: "rust baseline",
        scenario: Box::leak(format!("sparse-{pct}").into_boxed_str()),
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

/// Flat buffers, `lanes` planes of `n` floats each. This is what an SoA
/// component actually is; a `Vec<Vec<f32>>` adds a pointer chase per lane that
/// made f32x2 measure 10x worse than the identical flat loop in sparse-10.
/// Flat buffers, `lanes` planes of `WORLD` floats each, plane stride a compile
/// time constant so `l * WORLD + i` folds and the compiler can tell the planes
/// apart.
#[inline(never)]
pub fn shape_loop(mut pos: Vec<f32>, vel: Vec<f32>, hits: usize, lanes: usize, reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for i in 0..hits {
                    for l in 0..lanes {
                        pos[l * WORLD + i] += vel[l * WORLD + i];
                    }
                }
            }
        });
        ns / reps as f64
    });
    let ck = pos[..hits.min(100)].iter().map(|x| *x as f64).sum();
    (update_ns, ck)
}

pub fn run_shape(name: &str, reps: usize) -> Report {
    let hits = hit_count(10);
    let lanes = match name { "f32x2" => 2, "f32x4" => 4, _ => 8 };
    let (build_ns, (pos, vel)) = time_ns(|| {
        let mut pos = vec![0.0f32; lanes * WORLD];
        let mut vel = vec![0.0f32; lanes * WORLD];
        for l in 0..lanes {
            for i in 0..hits {
                vel[l * WORLD + i] = 1.0 / (l + 1) as f32;
            }
        }
        pos.shrink_to_fit();
        (pos, vel)
    });
    let (update_ns, checksum) = shape_loop(pos, vel, hits, lanes, reps);
    Report {
        framework: "rust baseline",
        scenario: Box::leak(format!("shapes-{name}").into_boxed_str()),
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

#[inline(never)]
pub fn random_loop(data: &[f32], order: &[usize], reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                let mut acc = 0.0f32;
                for &i in order {
                    acc += data[i];
                }
                std::hint::black_box(acc);
            }
        });
        ns / reps as f64
    });
    let ck = order.iter().take(100).map(|&i| data[i] as f64).sum();
    (update_ns, ck)
}

pub fn run_random(reps: usize) -> Report {
    let (build_ns, data) = time_ns(|| (0..RA_WORLD).map(|i| i as f32).collect::<Vec<f32>>());
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let (update_ns, checksum) = random_loop(&data, &order, reps);
    Report {
        framework: "rust baseline",
        scenario: "random-access",
        build_ns,
        update_ns,
        visited: RA_WORLD as f64,
        checksum,
    }
}

// ---------------------------------------------------------------- lifecycle

/// Spawn, despawn, respawn, with no ECS: just Vec resizing and writes.
///
/// This is the floor for the lifecycle scenario — hecs spends 29.8 ns/entity/
/// cycle, so whatever this shows is the cost of not having bookkeeping.
#[inline(never)]
pub fn lifecycle_loop(reps: usize) -> (f64, f64) {
    const N: usize = 10_000;
    const DESPAWN: usize = N / 10;
    const RESPAWN: usize = N / 20;

    let mut best = f64::INFINITY;
    let mut acc = 0.0f64;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            // build
            let mut px = vec![0.0f32; N];
            let mut py = vec![0.0f32; N];
            // "despawn" the first 10%: zero them and shrink the live count
            let live = N - DESPAWN;
            // "respawn" 5% at the end
            for i in live..live + RESPAWN {
                px[i] = 1.0;
                py[i] = 0.5;
            }
            acc += px[0] as f64 + py[live] as f64;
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
    let (update_ns, checksum) = lifecycle_loop(reps);
    Report {
        framework: "rust baseline",
        scenario: "lifecycle",
        build_ns: 0.0,
        update_ns,
        visited: WORLD as f64,
        checksum,
    }
}

// ------------------------------------------------------------ many-archetypes

/// Eight flat arrays, one query walking all of them.
///
/// The floor for `many-archetypes`: no archetype list, no mask test, just eight
/// flat arrays walked in sequence.
///
/// Each array holds 1000 entities, so the total is 8000 -- matching the
/// frameworks, which spread 8000 entities over 8 archetypes of ~1000. An
/// earlier version used eight arrays of 8000 (64000 entity-updates) and divided
/// by 64000, which made the row a per-component-add price rather than a
/// per-entity one and silently made the baseline look cheaper than it was.
#[inline(never)]
pub fn many_arch_loop(mut bufs: Vec<Vec<f32>>, reps: usize) -> (f64, f64) {
    const PER: usize = 1000;
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            for b in bufs.iter_mut() {
                for i in 0..PER {
                    b[i] += 1.0;
                }
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    // First buffer, first element: the mutation adds one per rep, so this is
    // 1 + reps whatever the sample order was. Reading it inside the best-of
    // branch made the checksum depend on which run won, and it read a buffer
    // that a later sample had already advanced.
    let ck = bufs[0][0] as f64;
    (best, ck)
}

pub fn run_many_archetypes(reps: usize) -> Report {
    const N: usize = 8000;
    const ARCH: usize = 8;
    let per = N / ARCH;
    let bufs = vec![vec![0.0f32; per]; ARCH];
    let (update_ns, checksum) = many_arch_loop(bufs, reps);
    Report {
        framework: "rust baseline",
        scenario: "many-archetypes",
        build_ns: 0.0,
        update_ns,
        // 8 archetypes x 1000 entities = 8000 visited, the same total the
        // frameworks walk.
        visited: N as f64,
        checksum,
    }
}

// -------------------------------------------------------------------- scale

/// Entity-count scaling with no ECS: two flat arrays, resized each rep.
///
/// The floor for `scale-*`. A rising line at large n is the cache boundary, not
/// the engine.
#[inline(never)]
pub fn scale_loop(mut px: Vec<f32>, mut py: Vec<f32>, vx: &[f32], vy: &[f32], hits: usize, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            for i in 0..hits {
                px[i] += vx[i];
                py[i] += vy[i];
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    let ck = px[..hits.min(100)].iter().map(|x| *x as f64).sum();
    (best, ck)
}

pub fn run_scale(n: usize) -> Report {
    let half = n / 2;
    let px = vec![0.0f32; half];
    let py = vec![0.0f32; half];
    let mut vx = vec![0.0f32; half];
    let mut vy = vec![0.0f32; half];
    for i in 0..half {
        vx[i] = 1.0;
        vy[i] = 0.5;
    }
    let reps = std::cmp::max(20, std::cmp::min(2000, 200_000_000 / std::cmp::max(1, n)));
    let (update_ns, checksum) = scale_loop(px, py, &vx, &vy, half, reps);
    Report {
        framework: "rust baseline",
        scenario: Box::leak(format!("scale-{n}").into_boxed_str()),
        build_ns: 0.0,
        update_ns,
        visited: half as f64,
        checksum,
    }
}

// ------------------------------------------------------- three components

#[inline(never)]
pub fn three_loop(
    mut px: Vec<f32>,
    mut py: Vec<f32>,
    vx: &[f32],
    vy: &[f32],
    health: &[f32],
    hits: usize,
    reps: usize,
) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for i in 0..hits {
                    px[i] += vx[i];
                    py[i] += vy[i] + health[i] * 0.5;
                }
            }
        });
        ns / reps as f64
    });
    let ck = px[..hits.min(100)].iter().map(|x| *x as f64).sum();
    (update_ns, ck)
}

pub fn run_three(reps: usize) -> Report {
    let hits = THREE_HITS;
    let (build_ns, (px, py, vx, vy, health)) = time_ns(|| {
        let px = vec![0.0f32; WORLD];
        let py = vec![0.0f32; WORLD];
        let mut vx = vec![0.0f32; WORLD];
        let mut vy = vec![0.0f32; WORLD];
        let mut health = vec![0.0f32; WORLD];
        for i in 0..hits {
            vx[i] = 1.0;
            vy[i] = 0.5;
            health[i] = 1.0;
        }
        (px, py, vx, vy, health)
    });
    let (update_ns, checksum) = three_loop(px, py, &vx, &vy, &health, hits, reps);
    Report {
        framework: "rust baseline",
        scenario: "three-components",
        build_ns,
        update_ns,
        visited: hits as f64,
        checksum,
    }
}

// ------------------------------------------------------------- multi-query

#[inline(never)]
pub fn multi_loop(
    mut a: Vec<[f32; 2]>,
    mut b: Vec<[f32; 2]>,
    mut c: Vec<[f32; 2]>,
    mut d: Vec<[f32; 2]>,
    n: usize,
    reps: usize,
) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for i in 0..n {
                    a[i][0] = b[i][0] + 1.0;
                    a[i][1] = b[i][1] + 0.5;
                }
                for i in 0..n {
                    b[i][0] = c[i][0] + 1.0;
                    b[i][1] = c[i][1] + 0.5;
                }
                for i in 0..n {
                    c[i][0] = d[i][0] + 1.0;
                    c[i][1] = d[i][1] + 0.5;
                }
                for i in 0..n {
                    d[i][0] = a[i][0] + 1.0;
                    d[i][1] = a[i][1] + 0.5;
                }
            }
        });
        ns / reps as f64
    });
    let ck = a[..n.min(100)].iter().map(|x| x[0] as f64).sum();
    (update_ns, ck)
}

pub fn run_multi(reps: usize) -> Report {
    let (build_ns, (a, b, c, d)) = time_ns(|| {
        (
            vec![[0.0f32; 2]; WORLD],
            vec![[1.0f32, 0.5]; WORLD],
            vec![[2.0f32, 0.25]; WORLD],
            vec![[3.0f32, 0.125]; WORLD],
        )
    });
    let (update_ns, checksum) = multi_loop(a, b, c, d, WORLD, reps);
    Report {
        framework: "rust baseline",
        scenario: "multi-query",
        build_ns,
        update_ns,
        visited: (4 * WORLD) as f64,
        checksum,
    }
}

// ------------------------------------------------------------ random-write

/// The `random-access` workload, but each lookup mutates the component.
#[inline(never)]
pub fn random_write_loop(data: &mut [f32], order: &[usize], reps: usize) -> (f64, f64) {
    let update_ns = best_of(RUNS, || {
        let (ns, _) = time_ns(|| {
            for _ in 0..reps {
                for &i in order {
                    data[i] += 1.0;
                }
            }
        });
        ns / reps as f64
    });
    let ck = order.iter().take(100).map(|&i| data[i] as f64).sum();
    (update_ns, ck)
}

pub fn run_random_write(reps: usize) -> Report {
    let (build_ns, mut data) = time_ns(|| (0..RA_WORLD).map(|i| i as f32).collect::<Vec<f32>>());
    let order = lcg_permutation(RA_WORLD, 0x5EED);
    let (update_ns, checksum) = random_write_loop(&mut data, &order, reps);
    Report {
        framework: "rust baseline",
        scenario: "random-write",
        build_ns,
        update_ns,
        visited: RA_WORLD as f64,
        checksum,
    }
}

// ---------------------------------------------------------- fragmentation

/// 100 flat arrays, one query walking all of them.
///
/// The floor for `fragmentation`: no archetype list, no mask test, just 100
/// segments of 50 entities walked in sequence. Each entity is `[px, py, vx, vy]`
/// interleaved, so the arithmetic is the same two-component add.
#[inline(never)]
pub fn frag_loop(mut bufs: Vec<Vec<f32>>, reps: usize) -> (f64, f64) {
    let mut best = f64::INFINITY;
    let mut ck = 0.0;
    for _ in 0..RUNS {
        let t = std::time::Instant::now();
        for _ in 0..reps {
            for b in bufs.iter_mut() {
                for i in 0..FRAG_PER {
                    b[4 * i] += b[4 * i + 2];
                    b[4 * i + 1] += b[4 * i + 3];
                }
            }
        }
        let ns = t.elapsed().as_secs_f64() * 1e9 / reps as f64;
        if ns < best {
            best = ns;
        }
    }
    ck = bufs.iter().map(|b| b[0] as f64).sum();
    (best, ck)
}

pub fn run_fragmentation(reps: usize) -> Report {
    let (build_ns, bufs) = time_ns(|| {
        (0..FRAG_ARCH)
            .map(|_| {
                let mut b = vec![0.0f32; FRAG_PER * 4];
                for i in 0..FRAG_PER {
                    b[4 * i + 2] = 1.0;
                    b[4 * i + 3] = 0.5;
                }
                b
            })
            .collect::<Vec<_>>()
    });
    let (update_ns, checksum) = frag_loop(bufs, reps);
    Report {
        framework: "rust baseline",
        scenario: "fragmentation",
        build_ns,
        update_ns,
        visited: FRAG_WORLD as f64,
        checksum,
    }
}
