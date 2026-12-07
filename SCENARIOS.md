# Benchmark scenarios

Every scenario below must be expressible in *every* framework compared, with the
same amount of real work. If a framework cannot express one, it is reported as
"n/a" rather than being given an easier version — that is the whole point of
having several scenarios, and quietly simplifying one of them is how the earlier
versions of this project produced numbers that did not survive scrutiny.

## Four kinds of "n/a"

The tables carry four sorts of missing cell, and conflating them makes `n/a`
uninformative. They are reported as `n/a` in the numeric columns and carry their
cause in the checksum column, so a reader never has to guess:

| cell | meaning |
|---|---|
| `n/a:api` | the library has no way to express the workload |
| `n/a:config` | expressible, but only in a configuration this suite does not measure |
| `n/a:not-measured` | expressible and runnable, deliberately not run (size/time cap) |
| `n/a:crash` / `n/a:no-output` | the binary ran and failed; see `results/errors.log` |

**API limitation** — the library has no way to express the workload:
`specs` on `random-access` (no by-id lookup) and `flecs` on `many-archetypes`
(no one-component filter). Nothing can be done short of adding the API.

**Configuration** — `apecs` on the large `scale-*` points: the cache capacity is
a type-level constant, so 4 M and above would allocate hundreds of megabytes to
gigabytes of tag and value arrays. The library can do it; this suite will not.

**Hard cap** — the scenario asks for more entities than the library can
address: `specs` on `scale-32000000`/`scale-64000000` (hibitset tops out at
2^24; 16 777 216 works, 16 777 217 panics) and `flecs` on `scale-64000000`
(SIGSEGV; 32 M is fine). These are not "not implemented" — they are
"cannot be done at this size", and the fix is either an upstream change or a
notation that the point is out of range.

**Crash is not a limitation.** A run that exits non-zero or prints nothing is a
`n/a:crash`/`n/a:no-output` row, never an `n/a:api` one. `scripts/run.sh` refuses
to write the table at all if an expected row is missing, so a crashed scenario
fails the run instead of quietly becoming a capability claim.

## Reporting

All figures are **nanoseconds per entity actually touched**, not per entity in
the world. A scenario that visits 1000 of 10000 entities divides by 1000.

Two phases are reported separately, because they answer different questions:

- `build` — spawn the world once. Dominated by allocation and index updates.
- `update` — repeat the query N times on an already-built world. Dominated by
  memory access and loop quality.

Mixing them (as some ECS benchmarks do) hides the fact that a framework can be
fast at one and slow at the other. All four toolchains report both: the Haskell
drivers print `build=` (one construction of the world, or one per width/size in
a sweep) and `update=` (one pass of the timed query) on the same row as the
checksum, and are timed with a monotonic clock.

### What the checksum is

Every timed row carries a checksum, read back through the framework's public API
after the timed loop. It exists so that a loop whose result is discarded cannot
be optimised away, and so that a run that quietly changed the world is visible.

Three rules make it comparable:

- **Accumulate in `f64`.** A `f32` accumulator over 10^8 additions saturates at
  2^24 and stops being a checksum of anything; two Rust columns reported
  `2199023255552` (2^41) for exactly this reason before it was fixed.
- **Read back a defined set.** The whole visited set where that is cheap, or a
  fixed prefix (the first 100 visited entities) where it is not — the same
  choice in every column of a row.
- **Print it on the timed row.** A checksum printed on its own line can be
  inherited by the next row; that is how six `shapes-*` cells came to read
  `[0,0]=1`.

The value is a fingerprint of *(work × repeats)*, not of the work alone: it
changes if `reps` changes. `results/checksums.txt` records the values from the
run a table was taken from, and `scripts/run.sh` refuses to write a table when a
row's checksum differs from the recorded one. Re-record deliberately with
`RECORD_CHECKSUMS=1`.

## The scenarios

### 1. `dense` — the standard pos_vel workload

10000 entities, every 10th also has a velocity, so 1000 are visited. Two `f32`
per component, two adds per entity. This is `lschmierer/ecs_bench`'s workload
and the only one earlier revisions of this project measured.

Purpose: the baseline everyone reports, so results are comparable to the
published benchmark.

### 2. `sparse-<pct>` — hit rate

Same 10000 entities, but the fraction that have both components varies:
`sparse-1` (1%, 100 visited), `sparse-10` (the dense case), `sparse-50`,
`sparse-90`, `sparse-100`.

Purpose: exposes per-query setup cost versus per-entity cost. A framework with
expensive query construction wins at 90% and loses at 1%; one that iterates
archetypes without scanning loses at 1% if its archetype list is long. This is
the scenario that distinguishes archetype from sparse-set designs.

### 3. `shapes` — component sizes other than two floats

Several sub-cases, each a different component shape:

- `shapes-f32x2` — `(f32, f32)`, 8 bytes (the dense case)
- `shapes-f32x4` — four `f32`, 16 bytes
- `shapes-f32x8` — eight `f32`, 32 bytes
- `shapes-f64x2` — two `f64`, 16 bytes

All sub-cases build the same world: 10000 entities with `Position`, of which
the first 1000 also carry `Velocity`, so the join visits 1000. The visited
count must not be traded for a smaller world — a 1000-entity world is a tenth of
the working set and turns the row into a cache measurement. An earlier Haskell
version did exactly that.

Purpose: how cost grows with component width. A vectorised formulation can move
several lanes per instruction; a scalar loop pays per field. olmecs' core `cmap`
is scalar (its old `SimdLanes` kernel is not the product and is not benchmarked),
so its rows should grow roughly linearly with width — if they do not, that is a
layout effect worth explaining. The Rust frameworks include genuinely vectorised
paths, which is why a suite that only measures `f32x2` would flatter one design.

### 4. `lifecycle` — spawn and despawn churn

10000 entities spawned, 10% despawned, 5% respawned, repeated. Measured as a
full cycle, reported per entity in the cycle.

Purpose: tests free-list behaviour, archetype moves on component add/remove, and
whether despawning leaves holes that later queries must skip.

### 5. `many-archetypes` — fragmentation

Components are attached in 8 different combinations over 8000 entities (8
archetypes, ~1000 each). A query touches one component present in all of them.

Purpose: a single-archetype benchmark cannot tell an O(archetypes) query from an
O(1) one. Frameworks that rebuild or rescan their archetype list per query lose
here; those that cache the matched set win.

### 6. `random-access` — single-entity access

100000 single-entity reads of a random component, by entity id.

Purpose: the opposite of bulk iteration. Bulk-optimised layouts (arrays, SIMD)
lose to hash/id-indexed storage here. Any claim that one design is "fastest in
all scenarios" is refuted or supported by this scenario, not by scenario 1.

### 7. `three-components` — the smallest non-fused join

10000 entities; the first 1000 carry `Velocity` and `Health`, the rest only
`Position`. The update reads all three and writes `Position`:

```
pos.x += vel.x
pos.y += vel.y + health * 0.5
```

Purpose: the two-component `pos += vel` is the smallest possible join and is
special-cased in several engines. A three-component query is the smallest one
that goes through generic group machinery, so it exposes per-row store lookups,
uncached alignment checks and query-construction overhead that the `sparse-*`
rows cannot see. It is also the shape most game systems actually write.

Every framework can express this, so there are no `n/a` cells on this row.

### 8. `multi-query` — many systems per frame

10000 entities, each with four two-float components `Qa`, `Qb`, `Qc`, `Qd`.
Four queries run per frame, in this order:

```
Qa = Qb + 1
Qb = Qc + 1
Qc = Qd + 1
Qd = Qa + 1
```

Each query visits all 10000 entities; the row divides by 4 × 10000. The values
grow by 1 per pass, so the arithmetic stays finite over the measurement.

Purpose: games run many systems, and per-query setup (archetype matching, mask
construction, borrow checking) is invisible when only one query exists. This is
the cheapest way to separate "cached query" from "query constructed every
frame" in a user-facing API. Every framework can express it.

### 9. `structural` — add and remove a component

10000 entities with `Position`; the first 1000 get `Velocity` in each cycle and
then lose it. Reported per entity per cycle:

```
for e in first 1000: add Velocity
for e in first 1000: remove Velocity
```

Purpose: the add/remove path, not spawn/despawn. For archetype engines this is
a table move per entity; for sparse-set engines it is an insert into (or
swap-remove from) the store. `lifecycle` mixes this with allocator and world
creation, so it cannot separate the two.

Two cells are `n/a` for API reasons, not workload shortcuts:

- `rust baseline` has no entity layer, so there is no component to add.
- `apecs 0.10.1` has per-entity `destroy` but no public per-component removal;
  the closest operation would delete the whole entity, which is a different
  workload.

### 10. `spawn` — per-entity construction

10000 entities, each built with `Position(0, 0)` and `Velocity(1 + i, 0.5)`,
one entity at a time through the framework's own constructor. **One constructor
call per entity, covering both components** — `spawn((Pos, Vel))`,
`newEntity_ (P, V)`, `Spawn().Add(P).Add(V)` is the same single entity builder.
A column that spawns the position and then inserts the velocity separately is
measuring its own two-call path, not the constructor every other column calls;
an earlier olmecs driver did that, and the row is not comparable across it.
This is a build-only scenario: the build is the operation under test, so it is
reported in the `update` column (as `lifecycle` reports its cycle there) and
`ns/visited` is the per-entity construction cost. `rust baseline` is `n/a`
because it has no entity layer.

Purpose: the control for `bulk-spawn`. A batch path is only interesting next to
the per-entity path; `lifecycle`'s build is not reported, so without this row
there is nothing to compare a batch number against.

### 11. `bulk-spawn` — batch construction

The same final world, built through the framework's batch API where one exists:
`spawn_batch` (hecs, bevy), `bulk_add_entity` (shipyard), `extend` (legion),
`create(range)` + `insert` (EnTT), `EntityTemplate.Spawn(n)` (fennecs).
Reported like `spawn`.

Cells that are `n/a` for API reasons:

- `rust baseline` has no entity layer.
- `specs 0.20` can reserve a range of entity ids in bulk (`create_iter`), but
  components are still inserted one entity at a time. That is the per-entity
  path under another name, so it is not measured as a batch path.
- `apecs 0.10.1` has no batch spawn above the per-entity constructor; it has
  only `newEntity_`. olmecs used to be in this list; since 2026-12-07 it has
  `spawnMany`, which allocates the ids and then inserts each component once with
  the store's `insertMany`, so its row is a real batch path.
- `flecs 0.1.5`'s Rust binding exposes no bulk create; the C API has
  `ecs_bulk_init`, but reaching it would measure a layer the binding does not
  offer.

Purpose: scene loading and prefab instantiation are batch operations. The
existing `lifecycle` measures the per-entity path by design.

### 12. `random-write` — single-entity writes

The `random-access` workload, but each lookup mutates the component instead of
reading it: 100000 entities with `OnlyPos(i)`, shuffled by the same LCG
(seed `0x5EED`) as every other driver, each visited entity gets `x += 1`.

Purpose: a write dirties a cache line and has to go back through the store (and
may trigger change detection); a read does not. `specs` is `n/a` because it has
no by-id mutable access in its public API — the same reason it is `n/a` on
`random-access`.

### 13. `fragmentation` — many small archetypes

5000 entities spread over 100 archetypes of 50 entities each (`i % 100`). Every
entity carries `Position` and `Velocity`; archetype `a` additionally carries
`T0 … T6` for each bit set in `a` — 100 of the 128 possible subsets. The query
mutates `Position` with `Velocity` in every archetype, so all 5000 are visited.

Purpose: `many-archetypes` is 8 archetypes × 1000 entities, which punishes a bad
query planner but not a bad cache layout. This row is 100 archetypes × 50, the
shape hecs' own suite uses. For archetype engines it measures per-archetype
iteration and cache locality; for sparse-set engines the storage does not
depend on archetype count, so the row should stay flat against
`many-archetypes` — and it does.

The table row is the **natural per-frame path** (a query acquired each frame),
which is what a game loop pays. `hecs`' `PreparedQuery` and bevy's cached
`QueryState` make the amortised cost lower; that difference is recorded in
`results/RESULTS.md` rather than turned into a table row that only some
frameworks can express.

### 14. `scale-<n>` — entity-count sweep

`n` entities with `Position`; the first `n / 2` also carry `Velocity`, so the
same `pos += vel` query visits `n / 2`. Sizes: 1 K, 10 K, 100 K, 1 M, 4 M, 16 M,
32 M, 64 M. The repeat count is scaled down as `n` grows (`reps ≈ 2×10^8 / n`,
bounded), so every size does about the same total work instead of the small ones
finishing before the clock starts and the large ones measuring only cache misses.

The scenario answers one question: where does the per-entity cost leave the
cache? That makes the working set part of the definition — an earlier Haskell
version put both components on all `n` entities and divided by `n`, which
measured a set twice the size of the Rust/C#/C++ columns at every label and put
the cache transition at a different x position. All columns now build `n`
entities with `Velocity` on half, and divide by `n / 2`.

Two honest absences: `apecs` stops at 1 M because its cache capacity is a
type-level constant (`n/a:config`), and `fennecs` stops at 1 M because its
per-entity spawn path is ~1 µs, so 4 M is ~4 s and ~100 MB per build
(`n/a:not-measured`). Neither is an API limitation.


## Memory: measured from outside

Peak resident memory is not in `table.txt`. Timing rows are best-of-N and are
validated against `results/checksums.txt`; a memory figure is one run of the
same process and has no checksum, so it lives in `results/memory.txt` under its
own harness (`scripts/run-memory.sh`) instead of as an unvalidated column in
the protected table.

The measurement is external on purpose: `GNU time -f %M` reports the child's
`VmHWM`, so no driver needs a code path that could forget to report it. One
process per (framework, size), the same scale sweep, the same world, no CPU
pinning (memory does not move with load).

Two properties of the number have to be kept in mind:

1. **It is the whole process, including the runtime.** A .NET or GHC floor of
   tens of MiB exists before the first entity is created, so small sizes say
   more about the runtime than about the engine. Compare bytes per entity only
   where the world dominates, or subtract the 1 K floor.
2. **A crash is a row, not a gap.** `specs` panics above 16 M and `flecs`
   segfaults at 64 M; those rows carry `n/a:crash(rc=N)`, the same cause strings
   the timing table uses. Exit 127 (missing interpreter) is a hard error, not a
   crash: recording it as one is how the C# column once vanished.

`ScaleBench` takes an optional size argument so one process builds one world.
The harness verifies that the binary printed exactly one row for the size that
was asked for — a binary built before that argument existed ignores it, re-runs
the whole sweep, and makes every size report the same peak, which looks like a
stable measurement and is not.


### Selecting a slice

Every scenario carries tags, so a run can measure one slice without editing any
list:

```bash
TAGS=scale ./scripts/run.sh hs        # the size sweep only
TAGS=build ./scripts/run.sh rust      # spawn, bulk-spawn, structural
TAGS=hits  ./scripts/run.sh           # the sparse-* series
ONLY="sparse-10 spawn" ./scripts/run.sh
```

| scenario | tags |
|---|---|
| `sparse-1 … sparse-100` | hits, iteration |
| `shapes-f32x2/4/8` | shapes, iteration, width |
| `scale-*` | scale, iteration, size |
| `three-components`, `multi-query`, `fragmentation` | iteration |
| `many-archetypes` | iteration, archetypes |
| `random-access` | random, read |
| `random-write` | random, write |
| `structural` | build, structural, mutate |
| `lifecycle` | iteration, mutate |
| `spawn`, `bulk-spawn` | build, construct |

A filtered run always **merges**: a full run replaces the table, and a filtered
one that replaced it would delete every row outside the selection. The Haskell
families measure their whole family in one process, so a selection keeps the
requested rows from that run and drops the rest.

## What is deliberately *not* measured

- **Multi-threading in the single-core table.** Every row of
  `results/table.txt` is pinned to one core. Parallel scaling is a separate
  protocol and table (`results/parallel.txt`, README "Parallel iteration"):
  pinned to 8 cores, each framework's own parallel API, speedup against that
  framework's serial pass measured in the same process. Thread count and work
  split are different measurement variables, so the rows are not merged.

- **Serialisation.** Not an ECS core operation.
- **Systems scheduling / dependency graphs.** Framework-specific; no common
  contract to compare against.

## Fairness rules

1. **Same data, same work.** Each framework's world is built with the same
   entity count and the same component values.
2. **Each framework's own query API.** No bypassing iteration by reaching into
   private storage — that measures the layout, not the framework.
3. **Build once, time only the query.** Except in `lifecycle`, where building is
   the operation under test.
4. **A checksum is read back after timing** so the loop cannot be optimised
   away. Every scenario prints it.
5. **CPU pinned, load checked, best of N.** See the olmecs README's "How to
   measure this project" for why all three are required.
6. **apecs runs on its tuned cache stores.** `UCache` (and `SCache` for the
   eight-float shape) put components in a fixed-capacity vector indexed by
   entity id; the capacity is a compile-time constant, so it is chosen as the
   next power of two above each scenario's component count. This is apecs'
   documented tuning axis and is how a production world would be configured.
   `Map` (the default) is a separate engine and is not mixed into the same
   column. The `scale-*` rows stop at 1 M because the next capacity would
   require multi-gigabyte tag/value arrays.

## C# / fennecs specifics

The C# driver (`cs/FennecsBench`) runs fennecs 0.7.3 on .NET SDK 10 with
tiered compilation disabled, and warms every generic `Spawn`/`Add`/`Stream`/`For`
instantiation once before a scenario starts. Without that warm-up the first
scenario's `build` column is mostly JIT time, which is a .NET startup property,
not ECS work.

Two consequences are visible and are not hidden:

- **Per-entity spawn is ~1 us.** `World.Spawn().Add(...)` is the per-entity path
  every other driver uses, and fennecs is much slower on it than its own
  README benchmark, which uses the batch `EntityTemplate` path. `lifecycle`
  and `structural` are therefore dominated by that path rather than by query
  iteration.
- **The scale sweep stops at 1 M.** 4 M is ~4 s and ~100 MB per build in this
  path; the 4 M–64 M rows are `n/a` as a driver hard cap, not a library limit.

## Measurement hazards (found while building this suite)

### The compiler version can move one column and leave the rest intact

Same source, same machine, same load window, only the `rustc` differs. At 1 M
entities, `bevy_ecs` `scale-1000000`:

| rustc | bevy ns/entity | the other six frameworks |
|---|---|---|
| 1.95.0 | **0.533** | — |
| 1.99.1 | 1.838 | unchanged |
| 1.100.1 | 1.731 | unchanged |

bevy's query-driven scenarios (`scale-*`, `sparse-*`) are 1.5–3.5x slower under
1.99/1.100, while `random-access` and `lifecycle` are identical — so it is that
one code path being miscompiled, not a general slowdown. **The failure is
silent**: nothing in the table looks wrong, one column is just wrong by 2–3x.

`scripts/build.sh` now refuses to build with anything but 1.95.x unless
`ALLOW_ANY_RUSTC=1` is set. Any figure in this repo was measured with 1.95.0.

### The world must be a function parameter, not a local in `main`

Same work, same data, same binary settings, 1.8x apart:

| where `hecs::World` lives | ns/visited |
|---|---|
| parameter of an `#[inline(never)]` fn | **0.515** |
| local variable in `main` | 0.921 |

The fast version keeps the loop counter in a register (`inc %r8`); the slow one
reloads it from the stack every iteration (`mov 0x90(%rsp),%r8`), so every
iteration pays two extra loads. LLVM's aliasing analysis differs between the two
placements, and the spill is the visible consequence.

**Rule: every scenario lives in its own `#[inline(never)]` function that takes
the world by value.**

### One scenario per process

Related: a binary that carries all scenarios at once was measured at 0.92 while
the same scenario alone measured 0.51. So the driver takes the scenario name on
the command line and runs exactly one, and the comparison scripts spawn a
process per scenario.

### Pin the CPU

`taskset -c N`. Without it the same binary varies by up to 4x on a shared
machine. All figures in this suite are pinned and best-of-N.

### Read the checksum back, and compare it

Every scenario sums a component after timing and prints it on the timed row.
Without that, LLVM deletes the loop for benchmarks that do not use their results.
`scripts/run.sh` compares each value against `results/checksums.txt` and refuses
to write the table on a mismatch; see "What the checksum is" above.
