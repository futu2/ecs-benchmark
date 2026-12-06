//! Multithreaded bulk iteration benchmark, separate from the single-core table.
//!
//! Usage:
//!
//! ```text
//! ecs-benchmark-par <framework> <entities>
//! ecs-benchmark-par bevy 1000000
//! ```
//!
//! One framework and one entity count per process: the parallel runtimes keep
//! global pools, and mixing sizes in one process would measure pool reuse
//! instead of the pass. The output is one `|`-separated line for
//! `scripts/run-parallel.sh`:
//!
//! ```text
//! framework|threads|entities|serial_ns|parallel_ns|speedup|checksum
//! ```

#[path = "../scen/common.rs"]
mod common;

#[path = "../scen/parallel_scen.rs"]
mod parallel_scen;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match (args.first(), args.get(1)) {
        (Some(fw), Some(n)) => match n.parse::<usize>() {
            Ok(n) => match parallel_scen::run(fw, n) {
                Some(line) => println!("{}", line),
                None => {
                    eprintln!("n/a: {fw}/parallel");
                    std::process::exit(3);
                }
            },
            Err(_) => {
                eprintln!("usage: ecs-benchmark-par <framework> <entities>");
                std::process::exit(2);
            }
        },
        _ => {
            eprintln!("usage: ecs-benchmark-par <framework> <entities>");
            eprintln!();
            eprintln!("frameworks: baseline bevy shipyard specs legion");
            std::process::exit(2);
        }
    }
}