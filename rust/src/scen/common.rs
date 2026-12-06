//! Shared definitions for the multi-scenario benchmarks.
//!
//! Two rules, both learned the hard way (see `SCENARIOS.md`):
//!
//!   1. The world is a parameter of an `#[inline(never)]` function, never a
//!      local in `main` -- that placement alone costs 1.8x.
//!   2. One scenario per process.

/// One measurement.
#[derive(Clone, Debug)]
pub struct Report {
    pub framework: &'static str,
    pub scenario: &'static str,
    pub build_ns: f64,
    pub update_ns: f64,
    pub visited: f64,
    pub checksum: f64,
}

impl Report {
    pub fn ns_per_visited(&self) -> f64 {
        if self.visited > 0.0 { self.update_ns / self.visited } else { f64::NAN }
    }

    /// Print as a single CSV-ish line, so a driver script can collect results
    /// from separate processes without parsing a table.
    pub fn line(&self) -> String {
        format!(
            "{}|{}|{:.1}|{:.1}|{:.4}|{:.1}",
            self.framework,
            self.scenario,
            self.build_ns,
            self.update_ns,
            self.ns_per_visited(),
            self.checksum
        )
    }

    pub fn print_header() {
        eprintln!("framework|scenario|build_ns|update_ns|ns_per_visited|checksum");
    }
}

pub fn time_ns<T>(f: impl FnOnce() -> T) -> (f64, T) {
    use std::time::Instant;
    let t = Instant::now();
    let v = f();
    (t.elapsed().as_secs_f64() * 1e9, v)
}

pub fn best_of<F: FnMut() -> f64>(n: usize, mut f: F) -> f64 {
    (0..n).map(|_| f()).fold(f64::INFINITY, f64::min)
}

pub fn update_reps() -> usize {
    std::env::var("UPDATE_REPS")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(2000)
}

pub const RUNS: usize = 5;

/// Entities in the world for the dense/sparse/shape scenarios.
pub const WORLD: usize = 10_000;

/// Entities for the random-access scenario (bigger, to defeat caching).
pub const RA_WORLD: usize = 100_000;

pub const HIT_PCTS: &[usize] = &[1, 10, 50, 90, 100];

/// Entities in the `fragmentation` scenario: 100 archetypes of 50 entities.
pub const FRAG_WORLD: usize = 5_000;
pub const FRAG_ARCH: usize = 100;
pub const FRAG_PER: usize = 50;

/// Entities visited by `three-components`: the same 10% as the dense case.
pub const THREE_HITS: usize = WORLD / 10;

pub const SHAPES: &[&str] = &["f32x2", "f32x4", "f32x8"];

pub fn hit_count(pct: usize) -> usize {
    WORLD * pct / 100
}

/// Deterministic permutation, identical in every driver, so the random-access
/// scenario reads the same entities in the same order everywhere.
pub fn lcg_permutation(n: usize, seed: u64) -> Vec<usize> {
    let mut v: Vec<usize> = (0..n).collect();
    let mut state = seed;
    for i in (1..n).rev() {
        state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        let j = (state >> 33) as usize % (i + 1);
        v.swap(i, j);
    }
    v
}
