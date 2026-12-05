# ECS benchmark

Cross-framework benchmark: five Rust ECS libraries, olmecs, and apecs,
measured the same way, in one repo.

Everything here exists because the numbers it produces were wrong at least once
before they were right. The measurement hazards are documented alongside the
results, not as an afterthought — a benchmark without that is a random number
generator with a table around it.

## The short version

![Geometric mean across the 11 base scenarios](results/charts/overview.svg)

One number per implementation, averaged over the eleven base scenarios. The
shape is not "one library wins": **hecs wins most of the bulk rows**, olmecs
wins `random-access`, and flecs wins the high-hit-rate `sparse-*` rows outright.
The gap between olmecs and hecs on bulk work is now **1.2–2.6x**, down from the
3–6x of the pre-optimisation version.

apecs is included as the other mature Haskell ECS. Its column is measured on the
default `Map` store, not its cache stores, so it is a floor rather than a
tuned result — read `results/RESULTS.md` §0.6 before using those numbers.

**apecs is left out of the four absolute-scale charts** (overview, scale, hit
rate, shapes) because 100–330 ns on a 0.1–30 ns axis hides every other line. It
still appears in the table and in the ratio chart, where the axis can hold it.

## Scaling: olmecs is flat; the 4 M step belongs to baseline and hecs

![Per-entity cost vs entity count](results/charts/scale.svg)

olmecs goes from 0.963 ns/entity at 1 K to 1.086 at 64 M — **1.13x over five
orders of magnitude**. That is the signature of a fixed per-entity instruction
cost: typed component reads and writes dominate before memory latency does.

The **4 M step** in the chart is `baseline` (1.33x at 4 M, then 2.18x) and hecs
(1.49x from 4 M to 16 M), not olmecs. 4 M entities × 2 lanes × 4 bytes is 32 MB,
this machine's L3; past it the working set leaves cache. olmecs' line stays flat
because it is already paying that cost at every size.

## Does the ordering hold?

![Each framework against olmecs](results/charts/ratios.svg)

Every framework against olmecs, scenario by scenario, on a log axis. A bar
crossing the 1.0 line means that framework won that scenario.

The interesting rows are the ones that disagree with each other:

- **flecs** is 8.8 at `sparse-1` and 0.25 at `sparse-100` — 34.5x apart. It pays
  a large fixed query cost and is cheap per hit.
- **shipyard** is near the front at `many-archetypes` (0.23) and near the back
  at `random-access` (36.2, worse than every other Rust framework there).
- **bevy** is second at `random-access` (11.1) and is 1.16x *faster* at
  `shapes-f32x8` than at `shapes-f32x4` — a real layout effect, not noise.
- **legion** wins `lifecycle` (26.4) and is still fast at 64 M (0.669), but its
  `shapes-f32x8` is 1.88x slower than hecs.

## Query setup cost shows up at low hit rates

![Cost of the same query at different hit rates](results/charts/hit-rate.svg)

The same `pos+vel` query, varying only what fraction of entities carry `Vel`.
A flat line means no per-query setup cost.

olmecs moves 1.16x from 1% to 100% — essentially flat, because the 1.16x is
almost entirely the real difference in work. flecs moves **34.5x** and specs
**26.8x**: at 1% hit rate, nearly all of their time is constructing the query,
not iterating it.

## Component width

![Component width](results/charts/shapes.svg)

olmecs' core `cmap` is a scalar loop, so 8 → 16 → 32-byte components cost
0.931 → 1.733 → 3.330 ns, roughly linear in field count. There is no `addps` in
this path; the SIMD lanes live in `Olmecs.SimdLanes`, which is not re-exported
and not benchmarked here. hecs stays slower than that model would predict at
`f32x8` (1.275) because its query paths vectorise differently per width.

## Parallel iteration

Not measured. The core API has no parallel iterator, and the old `parallel-*`
rows were built on a kernel that has since been removed from the benchmark
suite. Reporting them next to `cmap` numbers would compare two different
layers — the same mistake this repository exists to avoid.

## What is measured

| framework | language | version |
|---|---|---|
| hecs | Rust | 0.11 |
| bevy_ecs | Rust | 0.20 |
| shipyard | Rust | 0.11 |
| specs | Rust | 0.20 |
| legion | Rust | 0.4 (unmaintained) |
| flecs | C via Rust binding | 0.1 |
| bare `Vec` loop | Rust | — |
| olmecs | Haskell | GHC 9.14 |
| apecs 0.10.1 | Haskell | GHC 9.14 |

`bare Vec loop` is the floor: no ECS at all, just the arrays. If a framework is
near it, its bookkeeping is invisible; if it is far, that distance is what the
framework buys (or costs).

## Scenarios

See [SCENARIOS.md](SCENARIOS.md) for the full definition of each. In short:

| scenario | what it varies |
|---|---|
| `sparse-<pct>` | how many entities have both components (1% to 100%) |
| `shapes-f32x<N>` | component width (8, 16, 32 bytes) |
| `random-access` | single-entity lookups by id, shuffled order |
| `lifecycle` | spawn / despawn / respawn churn |
| `many-archetypes` | 8 component-set combinations, one query over all |
| `scale-<n>` | entity count from 1 K to 64 M |

All are implemented for every framework that can express them. Nine cells are
absent, and they fall into three different classes — worth keeping apart,
because `n/a` is otherwise uninformative:

**Library limitations — the API cannot express the scenario:**

- **`specs` on `random-access`** — no by-id component lookup in its public API.
- **`flecs` on `many-archetypes`** — flecs 0.1.5 cannot describe a
  one-component filter: its `ComponentGroup` has no impl for a one-element
  tuple, so there is no way to walk every entity carrying `Pos` without also
  requiring another component, which would skip half the archetypes. It reports
  `n/a` rather than a number from a partial walk.

**Hard caps — the scenario runs out of addressable entities:**

- **`specs` on `scale-32000000` / `scale-64000000`** — hibitset's entity bitset
  tops out at 2^24. 16 777 216 entities works; 16 777 217 panics with
  `index out of bounds: the len is 4096 but the index is 4096`. This is a limit
  of the library's internals, not of the machine (it has 62 GB).
- **`flecs` on `scale-64000000`** — SIGSEGV. 32 M is fine, 40 M and 64 M both
  dump core. Root cause not yet diagnosed.

The `apecs` column additionally has `n/a` on `scale-4000000` through
`scale-64000000`: its `Map` store is an `IntMap`, and those sizes would measure
swap rather than the library. `scale-*` needs a note on how it is run:

**`scale-*`** adjusts its repeat count with the entity count so every size does
about the same total work. Without that, the small sizes finish before the timer
has started and the large ones measure nothing but cache misses.

The point of having several is that the ordering **changes** between them. A
single `pos_vel` benchmark says hecs wins; adding `shapes-f32x8` and
`random-access` shows where the margins disappear and where they invert.

## Requirements

- **Rust: rustc 1.95.x specifically.** Dependencies are pinned in
  `rust/Cargo.lock`, but the *compiler* matters just as much as the crates.
  rustc 1.99.x and 1.100.x miscompile bevy_ecs' query iteration: every `scale-*`
  and `sparse-*` row for bevy comes out 1.5–3.5x too slow, while the other six
  frameworks are unaffected. Measured on this machine at 1 M entities:
  rustc 1.95.0 → 0.53 ns/entity, 1.99.1 → 1.84, 1.100.1 → 1.73.
  `scripts/build.sh` refuses to build with anything else unless you set
  `ALLOW_ANY_RUSTC=1`.
- **Haskell**: GHC 9.14 and the `vector` package, plus checkouts of olmecs and
  apecs. `scripts/build.sh hs` looks for olmecs at `../olmecs` (override with
  `OLMECS_SRC`) and `scripts/build.sh apecs` looks for apecs at
  `../apecs/apecs` (override with `APECS_SRC`). Both use `GHC_PKG_DB` to find
  the package database holding `vector`.
- **`taskset`** from util-linux, for CPU pinning. Without it the numbers are not
  comparable — see below.

## Usage

```bash
./scripts/build.sh                    # all three sides
./scripts/run.sh                      # everything, writes results/table.txt
./scripts/run.sh rust                 # one side only (merges the table)
./scripts/run.sh apecs                # apecs only (merges the table)
node scripts/plot.js                  # redraw results/charts/*.svg

CPU=6 RUNS=5 ./scripts/run.sh         # override core and repeats
```

Each measurement is a separate process. That is not incidental: a binary
carrying several scenarios measures about **1.8x slower** than the same scenario
alone, so one process per scenario is part of the protocol.

## Measurement protocol

Five rules. Each was found by producing a wrong answer first.

**1. Pin the CPU.** `taskset -c N`. Unpinned, the same binary varies by up to 4x
on a shared machine.

**2. One scenario per process.** Related to the above: code layout and register
pressure from other scenarios in the same binary slow the one being measured.

**3. Best of N, not the mean.** Outliers are normal; the minimum is the closest
thing to the code's actual cost.

**4. Check the checksum.** A loop whose result is discarded is deleted by the
optimiser. An earlier version of the `scale` benchmark measured 4096 archetypes
as *faster* than 1, because the whole query had been folded away. Every scenario
prints a checksum read back after timing.

**5. Record the load.** Above ~1.5 the numbers move by tens of percent and the
ordering can invert. `scripts/run.sh` prints it at the start and end.

### Three build settings that break everything

**The `rustc` version.** 1.99.x and 1.100.x miscompile bevy_ecs' query
iteration, making its `scale-*` and `sparse-*` rows 1.5–3.5x too slow while
leaving the other six frameworks untouched — so the corruption is invisible in
the table. 1.95.x is the version every figure here was measured with, and
`scripts/build.sh` enforces it. See `results/RESULTS.md` §0.1.

**`panic = "abort"`** in `Cargo.toml` made hecs measure 0.921 instead of 0.518
ns/visited on identical source. LLVM loses unwind information and spills the loop
counter. It is absent, and commented as such.

**Codegen flags that suppress optimisation for the olmecs side.** GHC's
`-fno-code` suppresses RULES firing, which once made an entire line of
investigation reach the wrong conclusion. The build script uses real
compilation.

## Layout

```
rust/src/scen/     one module per framework, plus the shared baseline
hs/bench/          one module per olmecs scenario
hs/apecs/          one module per apecs scenario
scripts/build.sh   build all three sides
scripts/run.sh     run every scenario, write the table
scripts/plot.js    read the table, write charts (dependency-free SVG)
results/           output tables
results/charts/    the charts embedded at the top of this file
```

`rust/src/scen/common.rs` holds the workload constants — entity counts, hit
rates, the deterministic shuffle — so both sides read the same data.

`scripts/plot.js` emits SVG by hand rather than using a plotting library. That
is deliberate: it runs on a fresh clone with no `npm install`, and because the
output is text, a chart that changes shows up as a reviewable diff instead of an
opaque new binary blob.

## Honest limits

- **Single-threaded table.** Every row is pinned to one core. olmecs now has
  `cmapPar` (and the other frameworks have their own parallel APIs), but those
  numbers are not in this table: a parallel row is a different measurement
  protocol. See the olmecs README for `cmapPar` scaling.
- **One machine.** The `scale-4000000` row and anything near a cache boundary
  depends on this machine's L3 size and TLB. Treat it as indicative.
- **olmecs is x86-only** for its SIMD storages (GHC's NCG does not lower the
  vector primops elsewhere), so on ARM only the Rust columns exist.
- **apecs is measured uncached.** Every apecs row uses its default `Map` store,
  not the `Cache`/`SCache`/`UCache` wrappers a production game would add. Those
  wrappers have a compile-time capacity per component and are a tuning axis, so
  mixing them in would make each row a different engine. Treat the apecs column
  as a floor, not as apecs tuned. For the same reason its `scale-*` rows stop at
  1 M: `Map` is an `IntMap`, and 64 M entities would measure swap, not the
  library.

## Comparisons that are not like-for-like

Read `results/RESULTS.md` with these in mind.

**`baseline` is not an ECS.** It is a bare Rust `Vec` loop included to show what
the arithmetic costs before any framework gets involved. Beating it is not a
goal; being far from it is the price of having entities at all.

**Layout is not held constant.** The Rust baseline stores each lane in its own
array (`pos[l * WORLD + i]`), while olmecs stores a component's floats adjacent
(`pos[i*2]`, `pos[i*2+1]`). That difference is intrinsic — interleaved storage is
what makes one `addps` cover a whole component — but it means `shapes-f32xN`
compares layout as well as vectorisation. The `f32x2` row in particular says more
about cache lines than about ECS design.
