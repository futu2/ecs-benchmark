# What other ECS benchmarks measure, and what this one misses

This is a survey of the benchmark suites that ECS libraries actually use, an
honest list of the axes this repo covers, and the scenarios it should add next.
It is a design document, not a results page: numbers stay in `results/`.

## The suites

### `lschmierer/ecs_bench`

<https://github.com/lschmierer/ecs_bench>

The original Rust cross-ECS benchmark, and the ancestor of this repo's
`sparse-*` rows.

| scenario | workload |
|---|---|
| `pos_vel` | 1000 entities with `position` + `velocity`, 9000 with `position`; `position += velocity` |
| `parallel` | 10000 entities, three components `R`, `W1`, `W2`; two systems read `R` and write one output each, and can run side by side |

It reports **build** and **update** separately, which this repo kept. Its own
README says the scenarios "explore a limited subset of ECS use-cases" — the
parallel case is the main thing it has that this repo does not put in the table.

### `Ralith/hecs` (`benches/bench.rs`)

<https://github.com/Ralith/hecs/blob/master/benches/bench.rs>

A Criterion suite built around one library, with many more shapes than a
cross-framework suite can carry:

- spawn: tuple, bundle, batch, `EntityBuilder`, buffered command
- structural: insert, remove, insert/remove alternating, exchange
- iteration: shared, exclusive, `for_each`, prepared query, batched,
  `100 archetypes × 50 entities` with and without a cached query
- single-entity: `access_view` by entity id
- build-clone

The interesting part for us is the **fragmentation** case: 100 archetypes of 50
entities. This repo's `many-archetypes` has 8 archetypes of ~1000, which is
fragmentation for a query planner but not for cache behaviour. hecs also times
prepared versus unprepared queries separately; this repo times only the API a
user writes, which is usually "construct the query each frame".

### `bevy` ECS benchmarks

<https://github.com/bevyengine/bevy/tree/main/benches/benches/bevy_ecs>

Bevy's suite is organised by feature rather than by game system:

- bundles, components, world, resources
- change detection
- empty archetypes, fragmentation
- entity cloning
- events, observers
- iteration (many variants), param
- scheduling

Most of these are framework features rather than ECS fundamentals, and several
are not expressible in every framework (`Changed<T>`, observers, resources and
the scheduler are Bevy-specific). They are still a useful checklist of what a
game actually does.

### `EnTT` testbed

<https://github.com/skypjack/entt/tree/main/testbed>

A C++ testbed rather than a cross-library table: component registry, systems and
metadata, with benchmark code for creation, destruction, iteration, copy, sort
and grouping. It is the most useful reference for **structural operations and
groups**; its numbers are not comparable to this table because the workloads
and the language differ.

### flecs benchmark

The C/C++ flecs benchmark is a separate game-shaped benchmark with systems
(scheduler, hierarchy, pipelines). It was not reachable from this environment
when this document was written, so it is listed as a reference for
**system scheduling** rather than as a source of comparable numbers.

### This repo

| scenario | what it varies |
|---|---|
| `sparse-1 … 100` | fraction of entities with both components |
| `shapes-f32x2/4/8` | component width |
| `three-components` | 3-component join, generic group path |
| `random-access` | single-entity lookup by id, read only |
| `lifecycle` | spawn / despawn / respawn churn |
| `many-archetypes` | 8 component sets, one-component query |
| `scale-1K … 64M` | world size |
| parallel (§9) | `cmapPar` on 10 K–4 M, olmecs only |

## Coverage matrix

`yes` = measured, `partial` = one instance of it, `no` = absent, `n/a` = not
portable across these frameworks.

| axis | this repo | ecs_bench | hecs benches | bevy benches | EnTT |
|---|---|---|---|---|---|
| build / spawn throughput | partial (`lifecycle`) | yes | yes | yes | yes |
| bulk spawn | no | no | yes | yes | yes |
| despawn / free list | partial | no | yes | yes | yes |
| add / remove component | yes (baseline/apecs n/a) | no | yes | yes | yes |
| query width 3+ | partial (3) | no | partial | yes | yes |
| component width | yes | no | no | yes | partial |
| sparse hit rate | yes | no | no | partial | no |
| fragmentation (many small archetypes) | partial (8 × 1000) | no | yes (100 × 50) | yes | yes |
| query setup / prepared query | no | no | yes | yes | yes |
| single-entity read | yes | no | yes | yes | yes |
| single-entity write | no | no | partial | yes | yes |
| tags / filters | no | no | partial | yes | yes |
| change detection | no | no | n/a | yes | n/a |
| events / observers | no | no | n/a | yes | n/a |
| resources / scheduler | no | no | n/a | yes | n/a |
| hierarchy / relations | no | no | n/a | yes | partial |
| parallel systems | no (separate §9) | yes | n/a | yes | n/a |
| world size scaling | yes | no | no | no | no |
| memory footprint | no | no | no | no | no |

The short version: the table is strong on **bulk iteration over two and three components**
and weak on **structure** — 3+ components, add/remove, tags, and query setup.
Those are the axes a real game spends time on after the first prototype.

## What to add, in order

### 1. `three-components` (P0, this change)

10000 entities, the first 10% carry `Velocity` and `Health`; query
`(Velocity, Position, Health)` and write `Position`:

```
pos.x += vel.x
pos.y += vel.y + health * 0.5
```

Why: two-component `pos += vel` is the smallest possible join and flatters every
implementation. A 3-component query is the smallest one that exercises generic
group machinery (the path olmecs just had to fix: it was 7–8 ns/entity against
1.1 for the fused two-component loop). Every framework here can express it, so
it is a fair cross-framework row.

### 2. `structural` (P0, done)

Per cycle, on a 10000-entity world whose entities all have `Position`:

- add `Velocity` to the first 1000 entities that do not have it
- remove `Velocity` from them
- run the `Position` query so the result is observable

Reported per entity touched per cycle. Why: this is the cost of archetype moves
and sparse-set insert/delete, which the current `lifecycle` row mixes with
spawn/despawn and the allocator. It is also the operation that makes
archetype-based frameworks move an entity between tables, so it distinguishes
storage designs more sharply than spawn alone.

Open question: `specs` and `shipyard` need to be checked for a per-entity
add/remove API that is not a full system pass; if one cannot express it, the
cell is `n/a` rather than being replaced with a different workload.

### 3. `multi-query` (P1)

Eight independent queries per frame, each over a small component set, over a
10000-entity world. Why: games run many systems, and per-query setup (archetype
matching, mask building, borrow checks) is invisible when only one query exists.
The result is still one ns/visited number, with `visited` summed over the eight
queries.

This is the cheapest way to show the difference between "cached query" and
"query constructed every frame", and it is what Bevy and hecs both benchmark
separately.

### 4. `bulk-spawn` (P1)

Spawn 10000 entities with one call where the API offers a batch path
(`spawn_batch`, `extend`, `add_entities`), otherwise fall back to the individual
spawn loop and label that. Why: scene loading and prefab instantiation are
batch operations; the existing `lifecycle` measures the per-entity path by
design.

### 5. `random-write` (P2)

The `random-access` workload, but each lookup mutates the component instead of
reading it. Why: a write dirties a cache line and may trigger change detection;
a read does not. `specs` has no by-id mutable access in its public API, so that
cell is `n/a`.

### 6. `fragmentation` (P2)

hecs' 100 archetypes × 50 entities, queried with and without a prepared query.
The current `many-archetypes` is 8 × 1000, which is enough to punish a bad query
planner but not enough to punish a bad cache layout.

## What this suite should *not* add

- **Change detection, events, observers, resources, scheduling.** They are real
  game costs, but they are framework-specific APIs with no common contract.
  Putting them in the cross-framework table would produce a column of `n/a` or,
  worse, compare different amounts of work. They belong in per-framework
  benchmark suites.
- **A synthetic "game" score.** A weighted average over scenarios hides exactly
  the disagreements the table exists to show; the charts already make the
  trade-offs visible.
- **Scenarios with a different workload per framework.** If a framework cannot
  express an operation, the honest cell is `n/a`, not a simplified version.

## Fairness rules for the new rows

The rules in `SCENARIOS.md` still apply. In particular:

1. same entities, same component values, same number visited;
2. each framework's own query / spawn / add API, no reaching into private
   storage;
3. build once and time only the operation under test, except where the build is
   the operation (`lifecycle`, `structural`, `bulk-spawn`);
4. a checksum is read through the public API after timing;
5. one scenario per process, pinned core, best of N, load recorded;
6. any `n/a` gets a one-line reason in `SCENARIOS.md`.

## Current change

`three-components`, `multi-query` and `structural` are now implemented in every driver: Rust
baseline + hecs, bevy, shipyard, specs, legion, flecs, plus olmecs and apecs.
First rows (ns/visited, one core, best of 5):

| scenario | baseline | hecs | legion | **olmecs** | bevy | flecs | shipyard | apecs | specs | fennecs |
|---|---|---|---|---|---|---|---|---|---|
| `three-components` | 0.163 | **0.764** | 1.027 | 1.285 | 1.332 | 1.544 | 2.602 | 8.269 | 12.785 | 2.375 |
| `multi-query` | 0.187 | 0.541 | 0.969 | 0.730 | 1.002 | **0.281** | 1.158 | 6.169 | 2.567 | 1.872 |
| `structural` | n/a | 47.019 | 148.932 | 19.145 | 87.791 | 206.521 | 33.070 | n/a | 3.783 | 962.625 |

`three-components` separates the generic group path from the fused
two-component loop: olmecs is 1.7x behind hecs here against 1.6x on `sparse-1`
and 2.1x on `sparse-10`. The group layer was 7.9 ns before the
prepared-reader/alignment-cache change in the library, so the scenario would
have reported that regression if it had existed at the time.

`multi-query` puts query setup on the table. olmecs lands third behind flecs
(0.281) and hecs (0.541) at 0.730, ahead of legion, bevy and shipyard; apecs
pays 6.169 because every `cmap` is a full cache walk over four 16384-entry
stores.

`structural` also exposes fennecs' per-entity spawn/add path: 962.6 ns per
entity per cycle, against 47.02 for hecs and 19.15 for olmecs. Its update rows
are competitive at 1.7-2.4 ns, but the build path is a separate story, kept in
the C# table in `results/RESULTS.md`.

`structural` puts olmecs second, behind specs (3.78) and ahead of every archetype
engine: 19.15 against hecs 47.02, shipyard 33.07, bevy 87.79, legion 148.93 and
flecs 206.52. apecs and baseline are `n/a` for the reasons recorded in
`SCENARIOS.md`.

The remaining scenarios above are listed in priority order so the next round can
pick them up without re-doing this survey.

