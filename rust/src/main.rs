//! Cross-framework ECS benchmark, scenario-per-process.
//!
//! Usage:
//!
//! ```text
//! ecs-benchmark <framework> <scenario>
//! ecs-benchmark hecs sparse-100
//! ecs-benchmark baseline shapes-f32x4
//! ```
//!
//! One scenario per process is deliberate: a binary carrying several scenarios
//! measures about 1.8x slower than the same scenario alone, because the code
//! layout and register pressure of the others interfere. See SCENARIOS.md.
//!
//! Output is one `|`-separated line so a driver script can collect results from
//! separate processes:
//!
//! ```text
//! framework|scenario|build_ns|update_ns|ns_per_visited|checksum
//! ```
//!
//! The olmecs side lives in `../hs` and prints the same format, so both can be
//! concatenated.

mod scen;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match (args.first(), args.get(1)) {
        (Some(fw), Some(sc)) => scen::run(fw, sc),
        _ => {
            eprintln!("usage: ecs-benchmark <framework> <scenario>");
            eprintln!();
            eprintln!("frameworks: baseline hecs bevy shipyard specs");
            eprintln!("scenarios:  sparse-<pct>  shapes-f32x<N>  three-components  multi-query");
            eprintln!("            structural  spawn  bulk-spawn  random-write  fragmentation");
            eprintln!("            random-access  lifecycle  many-archetypes  scale-<n>");
            std::process::exit(2);
        }
    }
}
