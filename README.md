# ECS benchmark

Cross-framework benchmark: six Rust ECS libraries, fennecs (C#), olmecs, and apecs,
measured the same way, in one repo.

Everything here exists because the numbers it produces were wrong at least once
before they were right. The measurement hazards are documented alongside the
results, not as an afterthought — a benchmark without that is a random number
generator with a table around it.

## The short version

![Geometric mean across the 16 iteration scenarios](results/charts/overview.svg)

> **Collected 2026-12-06, olmecs column refreshed 2026-12-07.** rustc 1.95.0,
> GHC 9.14.1, GCC 16.2, .NET 10.0.404, pinned to core 6, best of 5 processes per
> scenario; the 2026-12-06 window ran at load 0.02–1.64, the 2026-12-07 olmecs
> re-run at 0.36–0.79. 286 rows.
> Every checksum is recorded in `results/checksums.txt` and `scripts/run.sh`
> refuses to write a table whose checksums differ from them.
> `results/RESULTS.md` §0.8 has the collection log.

One number per implementation, averaged over the sixteen iteration scenarios.
`spawn` and `bulk-spawn` are build-only, so they are not averaged in — mixing
per-entity construction with per-query iteration would be a different question.

The shape is not "one library wins": **hecs wins the `shapes-*` rows**, apecs
takes `random-access`, `random-write` and `spawn`, shipyard takes
`many-archetypes` and `bulk-spawn`, flecs wins `sparse-50` through
`sparse-100` (hecs takes the low hit rates), and specs takes `structural`.
**olmecs takes `fragmentation` (0.517, against legion 0.879) and `lifecycle`
(27.04, against legion 27.11 — a 0.3% margin that should not be read as a win).**
Its geometric mean is 1.583 against hecs' 1.579, a 0.3% gap on the 16-scenario
average; on the bulk rows alone it is **1.02–2.09x** behind hecs, down from the
3–6x of the pre-optimisation version.

apecs is included as the other mature Haskell ECS. Its column is **tuned**, not
raw: it uses apecs' own `UCache`/`SCache` stores, with the cache capacity sized
to each scenario's component count. The default `Map` column (125–455 ns) and
the tuned cache column are different engines, so only the tuned one is kept —
read `results/RESULTS.md` §0.6 before using those numbers.

apecs now appears in all the charts: its tuned bulk rows are 6.0–9.5 ns, its
`random-access` row is 1.792 and its `spawn` row is 27.0, so it no longer needs
a separate axis.

`fennecs 0.7.3` is the C# column, built with .NET SDK 10 from the flake. Its
update rows are comparable, but its per-entity `Spawn().Add` path costs ~1.7 us
per entity against ~20-50 ns for the archetype engines; `structural` and
`lifecycle` are dominated by that, and its scale sweep stops at 1 M (4 M would
be ~4 s per build and ~100 MB; 64 M would be ~1 min and several GB). The C# table in `results/RESULTS.md` keeps
those caveats next to the numbers instead of hiding them in a wide table.

## Scaling: olmecs is flat; the 4 M step belongs to baseline and hecs

![Per-entity cost vs entity count](results/charts/scale.svg)

olmecs goes from 0.654 ns/entity at 1 K to 0.797 at 64 M — **1.22x over five
orders of magnitude**. That is the signature of a fixed per-entity instruction
cost: typed component reads and writes dominate before memory latency does.
At 32 M and 64 M it is level with hecs (0.780/0.797 against 0.783/0.795).

The **4 M step** in the chart is `baseline` (1.33x at 4 M, then 2.17x) and hecs
(1.43x from 4 M to 16 M), not olmecs. 4 M entities × 2 lanes × 4 bytes is 32 MB,
this machine's L3; past it the working set leaves cache. olmecs' line stays flat
because it is already paying that cost at every size.

## Does the ordering hold?

![Each framework against olmecs](results/charts/ratios.svg)

Every framework against olmecs, scenario by scenario, on a log axis. A bar
crossing the 1.0 line means that framework won that scenario.

The interesting rows are the ones that disagree with each other:

- **flecs** is 12.6 at `sparse-1` and 0.45 at `sparse-100` (relative to
  olmecs) — 28x apart. It pays a large fixed query cost and is cheap per hit.
- **shipyard** is half of olmecs at `many-archetypes` (0.226 vs 0.453) and
  near the back at `random-access` (38.6, third-worst overall; only fennecs and
  flecs are slower there).
- **bevy** is just behind olmecs at `random-access` (11.5; EnTT's 6.0 is
  second behind apecs) and is 1.14x *faster* at `shapes-f32x8` than at
  `shapes-f32x4` — a real layout effect, not noise.
- **legion** is second on `fragmentation` (0.879; olmecs is 0.517) and
  `lifecycle` (27.11, 0.3% behind olmecs), and fast at 64 M (0.666), but its
  `shapes-f32x8` (2.141) is 1.73x slower than hecs.

## Query setup cost shows up at low hit rates

![Cost of the same query at different hit rates](results/charts/hit-rate.svg)

The same `pos+vel` query, varying only what fraction of entities carry `Vel`.
A flat line means no per-query setup cost.

olmecs moves 1.21x from 1% to 100%, which is close to the difference in work
itself. flecs moves **34x** and specs **28x**: at 1% hit rate, nearly all of
their time is constructing the query, not iterating it.

## Component width

![Component width](results/charts/shapes.svg)

olmecs' core `cmap` is a scalar loop, so 8 → 16 → 32-byte components cost
0.687 → 1.243 → 2.593 ns, roughly linear in field count. There is no `addps` in
this path; the SIMD lanes live in `Olmecs.SimdLanes`, which is not re-exported
and not benchmarked here. hecs stays faster than that model would predict at
`f32x8` (1.240) because its query paths are auto-vectorised. The 2026-12-07
round removed most of the address arithmetic from these loops (see
`results/RESULTS.md` §0.2f); what remains is the scalar/vector difference.

## Memory: what the world costs

![Peak resident memory of the built world](results/charts/memory.svg)

Peak resident memory (`VmHWM`) of one process that builds the world and runs the
sweep, measured from outside with GNU time, one process per size. It is the
whole process, so it includes the language runtime — a managed runtime holds
tens of MiB before an entity exists, which is why the small sizes are runtime
and the large ones are the world.

| framework | bytes per entity, at the largest size it reaches |
|---|---|
| bare Vec + rayon | 8.0 (64 M) |
| specs 0.20 | 24.7 (16 M) |
| hecs 0.11 | 28.2 (64 M) |
| shipyard 0.11 | 45.2 (64 M) |
| olmecs | 49.2 (64 M) |
| EnTT 4.0 | 52.1 (64 M) |
| legion 0.4 | 55.3 (64 M) |
| apecs 0.10.1 | 57.6 (1 M) |
| bevy_ecs 0.20 | 73.2 (64 M) |
| fennecs 0.7.3 | 105.8 (1 M, of which ~47 MiB is the .NET runtime before any entity) |
| flecs 0.1 | 212.4 (32 M; 64 M dies with SIGSEGV) |

The time ordering does not carry over. olmecs is *flat* in time and *average* in
space (49.2 B/entity, between hecs at 28.2 and bevy at 73.2): a sparse set pays
one dense and one sparse index per component on top of the component data, which
is what makes it size-independent to iterate and heavier than an archetype
engine to hold. flecs is 2.9x bevy and 7.5x hecs per entity, and is the only
column that cannot build 64 M at all.

## Parallel iteration

![Speedup of the same loop with 8 workers](results/charts/parallel.svg)

A separate protocol from the single-core table: the process is pinned to 8
cores, each framework is allowed its own worker pool, and serial + parallel
passes are measured in the same process on the same world. The number is
**speedup over that framework's own serial pass**, not ns/entity against another
framework; absolute per-pass time is in `results/parallel.txt`.

| framework | 100 K | 1 M | 4 M |
|---|---|---|---|
| olmecs `cmapPar` | 1.67 | 3.58 | 2.08 |
| bevy_ecs `par_iter` | **3.78** | **8.79** | 1.90 |
| shipyard `par_iter` | 1.57 | 2.81 | 1.27 |
| specs `par_join` | 2.49 | 3.73 | **3.29** |
| legion `par_for_each_mut` | 1.44 | 4.41 | 1.73 |
| bare Vec + rayon | 0.43 | 1.64 | 1.50 |

At 1 M entities bevy reaches 8.8x on 8 workers; at 4 M the frameworks fall to
1.3–3.3x because 32 MB of component data leaves L3. **The ranking changes with
size**, which is why the axis is shown at three counts: specs leads at 4 M
(3.3x) while olmecs and bevy fall to 2.1 and 1.9. olmecs' own serial pass got
1.36x faster in the 2026-12-07 round while its parallel pass stayed put, so its
speedup ratio (which is relative to its own serial pass) fell from 2.22/2.79 to
1.67/2.08 at 100 K/4 M. That is a property of the ratio, not a parallel
regression: absolute parallel times are unchanged to a few percent. The bare floor is *slower* than serial at 100 K
(0.43x): rayon's dispatch cost is real, and a floor already at L3 bandwidth has
little left to gain.

hecs, flecs, apecs, fennecs and EnTT are absent rather than proxied: hecs 0.11 is
single-threaded by design, the flecs 0.1.5 binding does not expose the C worker
API, and the other three have no parallel iteration in the versions pinned here.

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
| fennecs | C# | 0.7.3 |
| EnTT | C++ | 4.0 |

`bare Vec loop` is the floor: no ECS at all, just the arrays. If a framework is
near it, its bookkeeping is invisible; if it is far, that distance is what the
framework buys (or costs).

## Scenarios

See [SCENARIOS.md](SCENARIOS.md) for the full definition of each. In short:

| scenario | what it varies |
|---|---|
| `sparse-<pct>` | how many entities have both components (1% to 100%) |
| `shapes-f32x<N>` | component width (8, 16, 32 bytes) |
| `three-components` | the smallest join that is not the fused two-component path |
| `multi-query` | four queries per frame, so per-query setup is visible |
| `structural` | add and remove a component per cycle |
| `spawn` | per-entity construction (build only) |
| `bulk-spawn` | the framework's batch construction path (build only) |
| `random-write` | single-entity writes by id, shuffled order |
| `fragmentation` | 100 archetypes × 50 entities |
| `random-access` | single-entity lookups by id, shuffled order |
| `lifecycle` | spawn / despawn / respawn churn |
| `many-archetypes` | 8 component-set combinations, one query over all |
| `scale-<n>` | entity count from 1 K to 64 M |

All are implemented for every framework that can express them. Twenty-two of
the 286 cells are absent, and each carries its cause in the checksum column
(`n/a:api`, `n/a:config`, `n/a:not-measured`, `n/a:crash`) instead of a bare
`n/a`, because the four mean different things:

| cause | meaning | cells |
|---|---|---|
| `n/a:api` | the library has no way to express the workload | baseline, specs, flecs, apecs `structural`/`bulk-spawn` |
| `n/a:config` | expressible, but only in a configuration this suite will not run | apecs 4 M–64 M |
| `n/a:not-measured` | expressible and runnable, deliberately not run | fennecs 4 M–64 M |
| `n/a:crash` | the binary ran and died | flecs 64 M |

**Library limitations — the API cannot express the scenario:**

- **`specs` on `random-access` and `random-write`** — no by-id component access
  (read or write) in its public API.
- **`specs` on `bulk-spawn`** — it can reserve a range of entity ids in bulk
  (`create_iter`), but components are still inserted one entity at a time; that
  is the per-entity path under another name.
- **`apecs` on `bulk-spawn`** — no batch spawn above the per-entity constructor.
  (olmecs gained `spawnMany` on 2026-12-07, so its row is now the store-level
  batch path: one `insertMany` per component for the whole batch.)
- **`flecs` on `bulk-spawn`** — the 0.1.5 Rust binding exposes no bulk create,
  although the C API has `ecs_bulk_init`.
- **`flecs` on `many-archetypes`** — flecs 0.1.5 cannot describe a
  one-component filter: its `ComponentGroup` has no impl for a one-element
  tuple, so there is no way to walk every entity carrying `Pos` without also
  requiring another component, which would skip half the archetypes. It reports
  `n/a` rather than a number from a partial walk.
- **`apecs` on `structural`** — per-entity `destroy` exists, but no public
  per-component removal; deleting the whole entity is a different workload.
- **`rust baseline` on `spawn`, `bulk-spawn` and `structural`** — it has no
  entity layer, so there is nothing to spawn or add a component to.

**Hard caps — the scenario runs out of addressable entities or memory:**

- **`specs` on `scale-32000000` / `scale-64000000`** — hibitset's entity bitset
  tops out at 2^24. 16 777 216 entities works; 16 777 217 panics with
  `index out of bounds: the len is 4096 but the index is 4096`. This is a limit
  of the library's internals, not of the machine (it has 62 GB).
- **`flecs` on `scale-64000000`** — SIGSEGV. 32 M is fine, 40 M and 64 M both
  dump core. Root cause not yet diagnosed.
- **`fennecs` on `scale-4000000` and above** — a driver cap: its per-entity
  spawn path is ~1 µs, so 4 M is ~4 s and ~100 MB per build; see the C# notes.

The `apecs` column additionally has `n/a` on `scale-4000000` through
`scale-64000000`: a cache capacity is a type-level constant, and a 4 M–64 M
cache would allocate hundreds of megabytes to gigabytes of tag and value arrays, so those points are
outside the configuration this suite is willing to measure. `scale-*` needs a
note on how it is run:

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
- **C++**: GCC 16.2 and EnTT 4.0, both from the flake. The driver is header-only
  and compiles against `$ENTT_INCLUDE`; `scripts/build.sh cpp` builds it.
  No `-march=native`: the other columns are generic x86-64.
- **C#**: .NET SDK 10.0.404 from the flake. `scripts/build.sh cs` keeps NuGet
  and the SDK home inside the repo so a sandboxed run does not need the network
  after the first restore.
- **`taskset`** from util-linux, for CPU pinning. Without it the numbers are not
  comparable — see below.

## Usage

```bash
./scripts/build.sh                    # every side
./scripts/run.sh                      # everything, writes results/table.txt
./scripts/run.sh rust                 # one side only (merges the table)
./scripts/run.sh hs                   # olmecs only
./scripts/run.sh apecs                # apecs only
./scripts/run.sh cs                   # fennecs only
./scripts/run.sh cpp                  # EnTT only
./scripts/run-parallel.sh             # parallel scaling, writes results/parallel.txt
./scripts/run-memory.sh               # peak RSS per size, writes results/memory.txt
node scripts/plot.js                  # redraw results/charts/*.svg

CPU=6 RUNS=5 ./scripts/run.sh         # override core and repeats
TAGS=scale ./scripts/run.sh           # only the size sweep (build, hits, ...)
ONLY="sparse-10 spawn" ./scripts/run.sh   # an explicit list
ALLOW_PARTIAL=1 ./scripts/run.sh      # skip sides whose binary is not built
RECORD_CHECKSUMS=1 ./scripts/run.sh   # re-record results/checksums.txt from a run
./scripts/record-checksums.sh         # record expectations from a finished table
```

A filtered run (`TAGS=`/`ONLY=`) always merges and never replaces: replacing
would delete every row it did not measure. The Haskell families measure their
whole family in one process, so a selection keeps the requested rows from that
run, drops the rest, and skips the drivers that cannot produce any of them.

`run-memory.sh` is separate from the timing harness by design: its rows are a
single run each and carry no checksum, so they live in `results/memory.txt`
rather than as an unvalidated column inside the checksum-protected table. It
merges per side, so measuring one side does not delete the others.

A run replaces `results/table.txt` only after every expected row exists and
every recorded checksum matches. Losing a binary, crashing one scenario, or
changing a driver therefore leaves the previous table intact and exits non-zero;
`results/errors.log` records the failing command's stderr, and `results/runs.log`
records the commit and toolchain that produced each successful run.

Each measurement is a separate process. That is not incidental: a binary
carrying several scenarios measures about **1.8x slower** than the same scenario
alone, so one process per scenario is part of the protocol.

Two supplementary olmecs drivers are built but deliberately not merged into the
table, because they measure a different protocol:

```bash
./hs/build/CoreBench                  # core-API pos_vel, ns/update + ns/visited
./hs/build/ParallelBench 1000000 +RTS -N8 -RTS   # one parallel row
```

`CoreBench` is the single-scenario workload the olmecs checkout used to carry;
`ParallelBench` prints one `olmecs|threads|entities|serial|parallel|speedup|
checksum` row, and `scripts/run-parallel.sh` collects it with the Rust parallel
rows. They live in `hs/bench/` with the scenario drivers.

## Measurement protocol

Five rules. Each was found by producing a wrong answer first.

**1. Pin the CPU.** `taskset -c N`. Unpinned, the same binary varies by up to 4x
on a shared machine.

**2. One scenario per process.** Related to the above: code layout and register
pressure from other scenarios in the same binary slow the one being measured.

**3. Best of N, not the mean.** Outliers are normal; the minimum is the closest
thing to the code's actual cost.

**4. Check the checksum, and compare it.** A loop whose result is discarded is
deleted by the optimiser. An earlier version of the `scale` benchmark measured
4096 archetypes as *faster* than 1, because the whole query had been folded
away. Every timed row prints a checksum read back after timing, and
`scripts/run.sh` compares it against `results/checksums.txt`: a row that changed
its checksum is a different experiment, and the run stops rather than write a
table that mixes the two. Re-record deliberately with `RECORD_CHECKSUMS=1`, or
with `./scripts/record-checksums.sh` once a collection has finished.

**5. Record the load — and the build.** Above ~1.5 the numbers move by tens of
percent and the ordering can invert. `scripts/run.sh` appends the load, the
commit, and the toolchain versions to `results/runs.log`; the table itself is
not written unless every expected row exists.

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
hs/bench/          one module per olmecs scenario, plus supplementary drivers
                   (CoreBench, ParallelBench) that are not merged into the table
hs/apecs/          one module per apecs scenario
cs/FennecsBench/   the fennecs (C#) driver, one process per scenario
cpp/EnttBench/     the EnTT (C++) driver, one process per scenario
scripts/build.sh   build every side
scripts/run.sh     run every scenario, write the table
scripts/run-parallel.sh  parallel protocol (8 cores), writes results/parallel.txt
scripts/plot.js    read the tables, write charts (dependency-free SVG)
results/           output tables (table.txt single-core, parallel.txt parallel)
results/charts/    the charts embedded at the top of this file
```

This repository is the only home for benchmark code. The olmecs checkout no
longer carries `bench/` or benchmark stanzas; the drivers that used to live
there (`CoreBench`, `ParallelBench`) were moved into `hs/bench/`.

`rust/src/scen/common.rs` holds the workload constants — entity counts, hit
rates, the deterministic shuffle — so both sides read the same data.

`scripts/plot.js` emits SVG by hand rather than using a plotting library. That
is deliberate: it runs on a fresh clone with no `npm install`, and because the
output is text, a chart that changes shows up as a reviewable diff instead of an
opaque new binary blob.

## Honest limits

- **Single-threaded table.** Every row of `results/table.txt` is pinned to one
  core. Parallel scaling is a separate protocol and table (`results/parallel.txt`,
  §Parallel iteration above); it is not merged in.
- **One machine.** The `scale-4000000` row and anything near a cache boundary
  depends on this machine's L3 size and TLB. Treat it as indicative.
- **olmecs is x86-only** for its SIMD storages (GHC's NCG does not lower the
  vector primops elsewhere), so on ARM only the Rust columns exist.
- **EnTT is measured through its default `view`.** Its `group<...>` makes a
  two-component loop contiguous by giving one component ownership of the other,
  which changes storage and is a different API; it is not measured here. The
  column is the `view` a user writes first, and that is why the dense
  two-component rows trail hecs (see `RESULTS.md`).
- **`spawn` / `bulk-spawn` are build-only.** Their `ns/visited` is construction
  cost, not query cost, and they are excluded from the overview geometric mean.
- **apecs is measured tuned.** Every apecs row uses a `UCache` (or, for the
  eight-float shape, an `SCache`) with a capacity matched to the scenario's
  component count. The capacity is a type-level constant, so the four
  `scale-*` sizes each get their own world, and the sweep stops at 1 M where the
  next capacity would allocate hundreds of megabytes. A `Map` run would be a
  different engine and is not mixed into the same column.
- **The Haskell build figure is one construction sample.** Like the Rust,
  C++ and C# columns, the Haskell drivers time the world build once (and each
  width/size of a sweep separately) and print it on the row. It is a single
  sample of allocator plus insert work, not a minimum-of-N: treat it as the
  same kind of number the other columns report, not a tighter one.
- **Haskell is timed with a monotonic clock.** `GHC.Clock.getMonotonicTimeNSec`
  since 2026-12-06; before that it was `getCurrentTime` /
  `utcTimeToPOSIXSeconds`, which an NTP step can corrupt. Rows collected before
  that change are not directly comparable in the low digits.

## Comparisons that are not like-for-like

Read `results/RESULTS.md` with these in mind.

**`baseline` is not an ECS.** It is a bare Rust `Vec` loop included to show what
the arithmetic costs before any framework gets involved. Beating it is not a
goal; being far from it is the price of having entities at all.

**The Haskell shuffle is not the Rust shuffle.** Both are deterministic and
both visit every entity once, but they extract different LCG bits
(`state >> 21` in the olmecs/apecs drivers, `state >> 33` in the Rust ones), so
the ids visited differ. Work is identical; checksums are per-side and cannot be
compared across languages. Within the Haskell pair they agree exactly.

**EnTT's `flatten` attribute.** The C++ scenario entry points are
`__attribute__((noinline, flatten))`. Without it GCC refuses to inline EnTT's
storage accessors in a binary that carries every scenario, and the same loop
measures 2.2x slower; `RESULTS.md` has the numbers. It changes code generation,
not the algorithm, and it is the one compiler attribute in the suite.

**Layout is not held constant.** The Rust baseline stores each lane in its own
array (`pos[l * WORLD + i]`), while olmecs stores a component's floats adjacent
(`pos[i*2]`, `pos[i*2+1]`). That difference is intrinsic — interleaved storage is
what makes one `addps` cover a whole component — but it means `shapes-f32xN`
compares layout as well as vectorisation. The `f32x2` row in particular says more
about cache lines than about ECS design.
