# ECS comparison

Cross-framework benchmark: five Rust ECS libraries and dynamecs, measured the
same way, in one repo.

Everything here exists because the numbers it produces were wrong at least once
before they were right. The measurement hazards are documented alongside the
results, not as an afterthought — a benchmark without that is a random number
generator with a table around it.

## The short version

![Geometric mean across the 11 base scenarios](results/charts/overview.svg)

One number per implementation, averaged over the eleven base scenarios. dynamecs
is fastest on every one of them; the margin ranges from 1.03x (`sparse-100`,
where flecs is essentially tied) to 4.09x (`shapes-f32x4`). The grey bar is a
bare `Vec` loop — the floor, not a competitor.

But a single summary hides the thing worth knowing: **the ordering is not
stable**. Adding entity count, hit rate and access pattern to a plain
`pos_vel` benchmark makes several frameworks trade places, and the reasons are
structural rather than noise.

## Scaling: a step at 4 M, then flat

![Per-entity cost vs entity count](results/charts/scale.svg)

dynamecs costs **3.01x** more per entity going from 1 M to 4 M, then only
1.26x / 1.05x / 1.01x for each further doubling. 4 M entities × 2 lanes × 4
bytes is 32 MB, which is this machine's L3 — past it, a 16x larger working set
costs almost nothing. **It is a step, not a slide**, and the 32 M/64 M points
now pin that down.

dynamecs is first at every size except 4 M, where flecs and legion pass it.

## Does the ordering hold?

![Each framework against dynamecs](results/charts/ratios.svg)

Every framework against dynamecs, scenario by scenario, on a log axis. A bar
crossing the 1.0 line means that framework won that scenario.

The interesting rows are the ones that disagree with each other:

- **flecs** is 9.0 at `sparse-1` and 0.26 at `sparse-100` — 35x apart. It pays
  a large fixed query cost and is cheap per hit.
- **shipyard** is near the front at `many-archetypes` (0.23) and near the back
  at `random-access` (35.2, 2.1x slower than hecs).
- **bevy** wins `random-access` outright (11.1, better than every other ECS
  here) and is 1.22x *faster* at `shapes-f32x8` than at `shapes-f32x4`.
- **legion** is second at `lifecycle` (27.3) and 1.83x slower than hecs at
  `shapes-f32x8`.

## Query setup cost shows up at low hit rates

![Cost of the same query at different hit rates](results/charts/hit-rate.svg)

The same `pos+vel` query, varying only what fraction of entities carry `Vel`.
A flat line means no per-query setup cost.

dynamecs moves 1.5x from 1% to 100% — essentially flat, because the 1.5x is
almost entirely the real difference in work. flecs moves **35x** and specs
**28x**: at 1% hit rate, nearly all of their time is constructing the query,
not iterating it.

## Component width

![Component width](results/charts/shapes.svg)

dynamecs' 128-bit `addps` covers four floats, so 8 → 16 → 32-byte components
should cost 1x → 2x → 4x. It matches at `f32x4` (−2%) but is 35% over the model
at `f32x8`: GHC's NCG has no 256-bit SIMD. That halves dynamecs' lead over hecs,
from 3.85x and 4.09x to 1.89x.

## Parallel iteration

![Parallel iteration](results/charts/parallel.svg)

Splitting 1 M entities across up to 12 capabilities saturates near **2x**. That
is the shape of a bandwidth-bound kernel: cores stop being the constraint. The
peak position drifts between runs — treat the plateau, not the argmax.

`bevy_ecs`'s own `par_iter` lands at 0.22 ns/entity, against dynamecs' 0.08–0.10.
The bare-rayon row is not a library comparison: it pays rayon's splitter on
every repeat while dynamecs hands fixed ranges to threads it starts once.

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
| dynamecs | Haskell | GHC 9.14 |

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
| `parallel-100` | 1 M entities split across cores |

All are implemented for every framework that can express them. Four cells are
absent, and they fall into two different classes — worth keeping apart, because
`n/a` is otherwise uninformative:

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

Two of these need a note on how they are run:

**`scale-*`** adjusts its repeat count with the entity count so every size does
about the same total work. Without that, the small sizes finish before the timer
has started and the large ones measure nothing but cache misses.

**`parallel-100`** is the only scenario not pinned to a single core: it is pinned
to a *range* (`PAR_CPUS`, default `0-11`) and given `+RTS -N12`, because extra
capabilities with nowhere to run measure nothing. It is also the only one whose
numbers depend on what else the machine is doing.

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
- **Haskell**: GHC 9.14 and the `vector` package, plus a checkout of dynamecs.
  `scripts/build.sh hs` looks for it at `../dynamecs` (override with
  `DYNAMECS_SRC`), and for the package database holding `vector` via `GHC_PKG_DB`.
- **`taskset`** from util-linux, for CPU pinning. Without it the numbers are not
  comparable — see below.

## Usage

```bash
./scripts/build.sh                    # both sides
./scripts/run.sh                      # everything, writes results/table.txt
./scripts/run.sh rust                 # one side only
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

**Codegen flags that suppress optimisation for the dynamecs side.** GHC's
`-fno-code` suppresses RULES firing, which once made an entire line of
investigation reach the wrong conclusion. The build script uses real
compilation.

## Layout

```
rust/src/scen/     one module per framework, plus the shared baseline
hs/bench/          one module per dynamecs scenario
scripts/build.sh   build both sides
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

- **Single-threaded** except where a framework's own parallel API is being
  measured. bevy has `par_iter`, shipyard uses rayon, hecs has no built-in
  parallel iteration.
- **One machine.** The `scale-4000000` row and anything near a cache boundary
  depends on this machine's L3 size and TLB. Treat it as indicative.
- **dynamecs is x86-only** for its SIMD storages (GHC's NCG does not lower the
  vector primops elsewhere), so on ARM only the Rust columns exist.

## Two comparisons that are not like-for-like

Read `results/RESULTS.md` with these in mind.

**`baseline` is not an ECS.** It is a bare Rust `Vec` loop included to show what
the arithmetic costs before any framework gets involved. Beating it is not a
goal; being far from it is the price of having entities at all.

**Layout is not held constant.** The Rust baseline stores each lane in its own
array (`pos[l * WORLD + i]`), while dynamecs stores a component's floats adjacent
(`pos[i*2]`, `pos[i*2+1]`). That difference is intrinsic — interleaved storage is
what makes one `addps` cover a whole component — but it means `shapes-f32xN`
compares layout as well as vectorisation. The `f32x2` row in particular says more
about cache lines than about ECS design.
