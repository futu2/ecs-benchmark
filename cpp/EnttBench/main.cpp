// EnTT 4.0 column for the cross-framework ECS benchmark.
//
// One scenario per process, selected by argv[1], exactly like the Rust and C#
// drivers (SCENARIOS.md, "one scenario per process").  Every scenario is a
// separate noinline function that takes the registry as a parameter, so the
// measurement loop is never compiled in main()'s context -- with the world as a
// local in main the same work measures ~1.8x slower (RESULTS.md hazard).
//
// Output, one line, identical field order to rust/src/scen/common.rs:
//   EnTT 4.0|<scenario>|<build_ns>|<update_ns>|<ns_per_visited>|<checksum>
//
// Only public EnTT API is used: registry.create/emplace/remove/destroy/get/view.

#include <entt/entt.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <string>
#include <tuple>
#include <utility>
#include <vector>

#if defined(__GNUC__) || defined(__clang__)
// Every scenario function is both `noinline` (so the loop is compiled on its
// own, not in main()'s context) and `flatten` (so GCC does not refuse to
// inline EnTT's small storage accessors just because this one translation
// unit also carries the other scenarios -- with the whole suite in one TU the
// same loop measured 2x slower through out-of-line contains()/get_as_tuple()
// calls; `flatten` restores the code a one-scenario TU gets).
#    define BENCH_NOINLINE __attribute__((noinline, flatten))
#else
#    define BENCH_NOINLINE
#endif

namespace {

// ------------------------------------------------------------------ components
struct Position {
    float x;
    float y;
};

struct Velocity {
    float x;
    float y;
};

struct P4 {
    float v[4];
};

struct V4 {
    float v[4];
};

struct P8 {
    float v[8];
};

struct V8 {
    float v[8];
};

struct Health {
    float h;
};

struct OnlyPos {
    float x;
};

struct Qa {
    float x;
    float y;
};

struct Qb {
    float x;
    float y;
};

struct Qc {
    float x;
    float y;
};

struct Qd {
    float x;
    float y;
};

struct Tag {
    int v;
};

struct Exact {};

// Fragmentation tags: plain structs, one int each, like the hecs driver.
struct T0 {
    int v;
};
struct T1 {
    int v;
};
struct T2 {
    int v;
};
struct T3 {
    int v;
};
struct T4 {
    int v;
};
struct T5 {
    int v;
};
struct T6 {
    int v;
};

// --------------------------------------------------------------- shared numbers
constexpr int RUNS = 5;
constexpr std::size_t WORLD = 10'000;
constexpr std::size_t RA_WORLD = 100'000;
constexpr std::size_t FRAG_WORLD = 5'000;
constexpr std::size_t FRAG_ARCH = 100;
constexpr std::size_t THREE_HITS = WORLD / 10;

// EnTT's default entity type is 32 bit with a 20 bit entity index, i.e. at most
// 2^20 = 1,048,576 live entities.  The four largest `scale-*` points are past
// that, so those rows use a 64 bit entity registry; the workload itself is
// unchanged.  All `scale-*` rows use the same 64 bit registry so the sweep is
// not split across two different entity layouts.
using reg64 = entt::basic_registry<std::uint64_t>;

// ------------------------------------------------------------------ time helpers
double now_ns() {
    using clock = std::chrono::steady_clock;
    return std::chrono::duration<double, std::nano>(clock::now().time_since_epoch()).count();
}

template<typename F>
double time_reps(int reps, F &&f) {
    const double t0 = now_ns();
    for(int i = 0; i < reps; ++i) {
        f();
    }
    return (now_ns() - t0) / static_cast<double>(reps);
}

template<typename F>
double best_of(int runs, F &&f) {
    double best = std::numeric_limits<double>::infinity();
    for(int i = 0; i < runs; ++i) {
        best = std::min(best, f());
    }
    return best;
}

int update_reps() {
    if(const char *env = std::getenv("UPDATE_REPS"); env != nullptr) {
        char *end = nullptr;
        const long v = std::strtol(env, &end, 10);
        if(end != env && *end == '\0' && v > 0) {
            return static_cast<int>(v);
        }
    }
    return 2000;
}

// Keep read-only loops alive: the optimiser cannot delete a store to a volatile.
volatile float g_sink = 0.0f;

// ------------------------------------------------------------------- checksums
template<typename Reg>
double sum_position_x(Reg &reg) {
    double ck = 0.0;
    reg.template view<Position>().each([&ck](const Position &p) { ck += static_cast<double>(p.x); });
    return ck;
}

template<typename Reg>
std::size_t count_position(Reg &reg) {
    return reg.template view<Position>().size();
}

// Deterministic permutation, identical to common.rs::lcg_permutation.
std::vector<std::uint32_t> lcg_permutation(std::uint32_t n, std::uint64_t seed) {
    std::vector<std::uint32_t> v(n);
    for(std::uint32_t i = 0; i < n; ++i) {
        v[i] = i;
    }
    std::uint64_t state = seed;
    for(std::uint32_t i = n - 1u; i >= 1u; --i) {
        state = state * 6364136223846793005ull + 1442695040888963407ull;
        const auto j = static_cast<std::uint32_t>((state >> 33u) % (static_cast<std::uint64_t>(i) + 1ull));
        std::swap(v[i], v[j]);
    }
    return v;
}

// --------------------------------------------------------------------- builders
template<typename Reg>
BENCH_NOINLINE Reg build_pairs(std::size_t n, std::size_t hits) {
    Reg reg;
    for(std::size_t i = 0; i < n; ++i) {
        const auto e = reg.create();
        if(i < hits) {
            reg.template emplace<Position>(e, 0.0f, 0.0f);
            reg.template emplace<Velocity>(e, 1.0f + static_cast<float>(i), 0.5f);
        } else {
            reg.template emplace<Position>(e, 0.0f, 0.0f);
        }
    }
    return reg;
}

template<typename Reg>
BENCH_NOINLINE Reg build_three(std::size_t n, std::size_t hits) {
    Reg reg;
    for(std::size_t i = 0; i < n; ++i) {
        const auto e = reg.create();
        if(i < hits) {
            reg.template emplace<Position>(e, 0.0f, 0.0f);
            reg.template emplace<Velocity>(e, 1.0f, 0.5f);
            reg.template emplace<Health>(e, 1.0f);
        } else {
            reg.template emplace<Position>(e, 0.0f, 0.0f);
        }
    }
    return reg;
}

V4 make_v4(float v) {
    V4 out{};
    out.v[0] = v;
    out.v[1] = 0.5f;
    out.v[2] = 0.25f;
    out.v[3] = 0.125f;
    return out;
}

V8 make_v8(float v) {
    V8 out{};
    out.v[0] = v;
    out.v[1] = 0.5f;
    out.v[2] = 0.25f;
    out.v[3] = 0.125f;
    out.v[4] = 0.0625f;
    out.v[5] = 0.03125f;
    out.v[6] = 0.015625f;
    out.v[7] = 0.0078125f;
    return out;
}

template<typename Reg, typename P, typename V, std::size_t L>
BENCH_NOINLINE Reg build_wide(std::size_t n, std::size_t hits) {
    Reg reg;
    for(std::size_t i = 0; i < n; ++i) {
        const auto e = reg.create();
        if(i < hits) {
            reg.template emplace<P>(e, P{});
            if constexpr(L == 4) {
                reg.template emplace<V>(e, make_v4(1.0f + static_cast<float>(i)));
            } else {
                reg.template emplace<V>(e, make_v8(1.0f + static_cast<float>(i)));
            }
        } else {
            reg.template emplace<P>(e, P{});
        }
    }
    return reg;
}

template<typename Reg>
BENCH_NOINLINE Reg build_multi(std::size_t n) {
    Reg reg;
    for(std::size_t i = 0; i < n; ++i) {
        const auto e = reg.create();
        reg.template emplace<Qa>(e, 0.0f, 0.0f);
        reg.template emplace<Qb>(e, 1.0f, 0.5f);
        reg.template emplace<Qc>(e, 2.0f, 0.25f);
        reg.template emplace<Qd>(e, 3.0f, 0.125f);
    }
    return reg;
}

template<typename Reg>
BENCH_NOINLINE Reg build_structural(std::vector<entt::entity> &first) {
    Reg reg;
    first.reserve(1000);
    for(std::size_t i = 0; i < WORLD; ++i) {
        const auto e = reg.create();
        reg.template emplace<Position>(e, 0.0f, 0.0f);
        if(i < 1000u) {
            first.push_back(e);
        }
    }
    return reg;
}

template<typename Reg>
BENCH_NOINLINE Reg build_spawn() {
    Reg reg;
    for(std::size_t i = 0; i < WORLD; ++i) {
        const auto e = reg.create();
        reg.template emplace<Position>(e, 0.0f, 0.0f);
        reg.template emplace<Velocity>(e, 1.0f + static_cast<float>(i), 0.5f);
    }
    return reg;
}

template<typename Reg>
BENCH_NOINLINE Reg build_bulk() {
    Reg reg;
    std::vector<entt::entity> ids(WORLD);
    std::vector<Velocity> vels(WORLD);

    for(std::size_t i = 0; i < WORLD; ++i) {
        vels[i] = Velocity{1.0f + static_cast<float>(i), 0.5f};
    }

    reg.template create(ids.begin(), ids.end());
    reg.template insert<Position>(ids.begin(), ids.end(), Position{0.0f, 0.0f});
    reg.template insert<Velocity>(ids.begin(), ids.end(), vels.begin());
    return reg;
}

template<typename Reg>
BENCH_NOINLINE Reg build_random(std::vector<entt::entity> &ents, std::size_t n) {
    Reg reg;
    ents.resize(n);
    for(std::size_t i = 0; i < n; ++i) {
        const auto e = reg.create();
        reg.template emplace<OnlyPos>(e, static_cast<float>(i));
        ents[i] = e;
    }
    return reg;
}

template<typename Reg>
BENCH_NOINLINE Reg build_frag() {
    Reg reg;
    for(std::size_t i = 0; i < FRAG_WORLD; ++i) {
        const auto a = i % FRAG_ARCH;
        const auto e = reg.create();
        reg.template emplace<Position>(e, 0.0f, 0.0f);
        reg.template emplace<Velocity>(e, 1.0f, 0.5f);
        // 100 of the 128 tag subsets.
        if((a & 1u) != 0u) {
            reg.template emplace<T0>(e, 0);
        }
        if((a & 2u) != 0u) {
            reg.template emplace<T1>(e, 0);
        }
        if((a & 4u) != 0u) {
            reg.template emplace<T2>(e, 0);
        }
        if((a & 8u) != 0u) {
            reg.template emplace<T3>(e, 0);
        }
        if((a & 16u) != 0u) {
            reg.template emplace<T4>(e, 0);
        }
        if((a & 32u) != 0u) {
            reg.template emplace<T5>(e, 0);
        }
        if((a & 64u) != 0u) {
            reg.template emplace<T6>(e, 0);
        }
    }
    return reg;
}

template<typename Reg>
BENCH_NOINLINE Reg build_scale(std::size_t n, typename Reg::entity_type &first) {
    Reg reg;
    const std::size_t half = n / 2u;
    for(std::size_t i = 0; i < n; ++i) {
        const auto e = reg.create();
        if(i == 0u) {
            first = e;
        }
        if(i < half) {
            reg.template emplace<Position>(e, 0.0f, 0.0f);
            reg.template emplace<Velocity>(e, 1.0f, 0.5f);
        } else {
            reg.template emplace<Position>(e, 0.0f, 0.0f);
        }
    }
    return reg;
}

// ------------------------------------------------------------------ scenarios
template<typename Reg>
BENCH_NOINLINE std::pair<double, double> sparse_pass(Reg reg, int reps) {
    // Warm up: the first pass pays query construction, which this does not measure.
    reg.template view<Position, Velocity>().each([](Position &p, const Velocity &v) {
        p.x += v.x;
        p.y += v.y;
    });

    const double update_ns = best_of(RUNS, [&] {
        return time_reps(reps, [&] {
            reg.template view<Position, Velocity>().each([](Position &p, const Velocity &v) {
                p.x += v.x;
                p.y += v.y;
            });
        });
    });

    return {update_ns, sum_position_x(reg)};
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> shape2_pass(Reg reg, int reps) {
    reg.template view<Position, Velocity>().each([](Position &p, const Velocity &v) {
        p.x += v.x;
        p.y += v.y;
    });

    const double update_ns = best_of(RUNS, [&] {
        return time_reps(reps, [&] {
            reg.template view<Position, Velocity>().each([](Position &p, const Velocity &v) {
                p.x += v.x;
                p.y += v.y;
            });
        });
    });

    double ck = 0.0;
    reg.template view<Position>().each([&ck](const Position &p) { ck += static_cast<double>(p.x); });
    return {update_ns, ck};
}

template<typename Reg, typename P, typename V, std::size_t L>
BENCH_NOINLINE std::pair<double, double> shape_wide_pass(Reg reg, int reps) {
    auto pass = [](P &p, const V &v) {
        for(std::size_t lane = 0; lane < L; ++lane) {
            p.v[lane] += v.v[lane];
        }
    };

    reg.template view<P, V>().each(pass);

    const double update_ns = best_of(RUNS, [&] {
        return time_reps(reps, [&] {
            reg.template view<P, V>().each(pass);
        });
    });

    double ck = 0.0;
    reg.template view<P>().each([&ck](const P &p) { ck += static_cast<double>(p.v[0]); });
    return {update_ns, ck};
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> three_pass(Reg reg, int reps) {
    auto pass = [](Position &p, const Velocity &v, const Health &h) {
        p.x += v.x;
        p.y += v.y + h.h * 0.5f;
    };

    reg.template view<Position, Velocity, Health>().each(pass);

    const double update_ns = best_of(RUNS, [&] {
        return time_reps(reps, [&] { reg.template view<Position, Velocity, Health>().each(pass); });
    });

    // Same read-back as hecs_scen.rs::three.
    double ck = 0.0;
    reg.template view<Position, Velocity, Health>().each([&ck](const Position &p, const Velocity &v, const Health &h) {
        ck += static_cast<double>(p.x) + static_cast<double>(v.x) + static_cast<double>(h.h);
    });
    return {update_ns, ck};
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> multi_pass(Reg reg, int reps) {
    auto pass = [&] {
        reg.template view<Qa, Qb>().each([](Qa &a, const Qb &b) {
            a.x = b.x + 1.0f;
            a.y = b.y + 0.5f;
        });
        reg.template view<Qb, Qc>().each([](Qb &b, const Qc &c) {
            b.x = c.x + 1.0f;
            b.y = c.y + 0.5f;
        });
        reg.template view<Qc, Qd>().each([](Qc &c, const Qd &d) {
            c.x = d.x + 1.0f;
            c.y = d.y + 0.5f;
        });
        reg.template view<Qd, Qa>().each([](Qd &d, const Qa &a) {
            d.x = a.x + 1.0f;
            d.y = a.y + 0.5f;
        });
    };

    pass();

    const double update_ns = best_of(RUNS, [&] { return time_reps(reps, pass); });

    double ck = 0.0;
    reg.template view<Qa, Qb, Qc, Qd>().each([&ck](const Qa &a, const Qb &b, const Qc &c, const Qd &d) {
        ck += static_cast<double>(a.x + b.x + c.x + d.x);
    });
    return {update_ns, ck};
}

template<typename Reg>
std::size_t count_position_velocity(Reg &reg) {
    return reg.template view<Velocity>().size();
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> structural_pass(Reg reg, const std::vector<entt::entity> &first, int reps) {
    // No warm-up: this is the add/remove path itself, as in hecs_scen.rs.
    const double update_ns = best_of(RUNS, [&] {
        return time_reps(reps, [&] {
            for(const auto e: first) {
                reg.template emplace<Velocity>(e, 1.0f, 0.5f);
            }
            for(const auto e: first) {
                reg.template remove<Velocity>(e);
            }
        });
    });

    for(const auto e: first) {
        reg.template emplace<Velocity>(e, 1.0f, 0.5f);
    }
    const double ck = static_cast<double>(count_position_velocity(reg));
    for(const auto e: first) {
        reg.template remove<Velocity>(e);
    }

    return {update_ns, ck};
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> random_access_pass(const Reg &reg,
                                                            const std::vector<entt::entity> &ents,
                                                            const std::vector<std::uint32_t> &order,
                                                            int reps) {
    const double update_ns = best_of(RUNS, [&] {
        return time_reps(reps, [&] {
            float acc = 0.0f;
            for(const auto idx: order) {
                acc += reg.template get<OnlyPos>(ents[idx]).x;
            }
            g_sink = acc;
        });
    });

    double ck = 0.0;
    for(std::size_t i = 0; i < 100u; ++i) {
        ck += static_cast<double>(reg.template get<OnlyPos>(ents[order[i]]).x);
    }
    return {update_ns, ck};
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> random_write_pass(Reg &reg,
                                                           const std::vector<entt::entity> &ents,
                                                           const std::vector<std::uint32_t> &order,
                                                           int reps) {
    const double update_ns = best_of(RUNS, [&] {
        return time_reps(reps, [&] {
            for(const auto idx: order) {
                reg.template get<OnlyPos>(ents[idx]).x += 1.0f;
            }
        });
    });

    double ck = 0.0;
    for(std::size_t i = 0; i < 100u; ++i) {
        ck += static_cast<double>(reg.template get<OnlyPos>(ents[order[i]]).x);
    }
    return {update_ns, ck};
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> frag_pass(Reg reg, int reps) {
    const double update_ns = best_of(RUNS, [&] {
        return time_reps(reps, [&] {
            reg.template view<Position, Velocity>().each([](Position &p, const Velocity &v) {
                p.x += v.x;
                p.y += v.y;
            });
        });
    });

    return {update_ns, sum_position_x(reg)};
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> lifecycle_cycles(int reps) {
    constexpr std::size_t N = 10'000;
    constexpr std::size_t DESPAWN = N / 10u;
    constexpr std::size_t RESPAWN = N / 20u;

    double best = std::numeric_limits<double>::infinity();
    double ck = 0.0;

    for(int run = 0; run < RUNS; ++run) {
        const double t0 = now_ns();
        double acc = 0.0;

        for(int i = 0; i < reps; ++i) {
            Reg reg;
            std::vector<entt::entity> ids;
            ids.reserve(N);

            for(std::size_t j = 0; j < N; ++j) {
                const auto e = reg.create();
                reg.template emplace<Position>(e, 0.0f, 0.0f);
                if(j < N / 2u) {
                    reg.template emplace<Velocity>(e, 1.0f, 0.5f);
                }
                ids.push_back(e);
            }

            for(std::size_t j = 0; j < DESPAWN; ++j) {
                reg.destroy(ids[j]);
            }

            for(std::size_t j = 0; j < RESPAWN; ++j) {
                const auto e = reg.create();
                reg.template emplace<Position>(e, 0.0f, 0.0f);
                reg.template emplace<Velocity>(e, 2.0f, 0.25f);
            }

            // One query so the world is not dead code.
            reg.template view<Position, Velocity>().each([](Position &p, const Velocity &v) { p.x += v.x; });

            acc += static_cast<double>(count_position(reg));
        }

        const double ns = (now_ns() - t0) / static_cast<double>(reps);
        if(ns < best) {
            best = ns;
            ck = acc;
        }
    }

    return {best, ck};
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> many_archetypes_cycles(int reps) {
    constexpr std::size_t N = 8'000;
    constexpr std::size_t ARCH = 8;

    double best = std::numeric_limits<double>::infinity();
    double ck = 0.0;

    for(int run = 0; run < RUNS; ++run) {
        Reg reg;

        for(std::size_t i = 0; i < N; ++i) {
            const auto e = reg.create();
            reg.template emplace<Position>(e, 0.0f, 0.0f);
            switch(i % ARCH) {
            case 1:
            case 3:
            case 5:
            case 7:
                reg.template emplace<Velocity>(e, 1.0f, 0.5f);
                break;
            default:
                break;
            }
            switch(i % ARCH) {
            case 2:
            case 3:
            case 6:
            case 7:
                reg.template emplace<Tag>(e, 1);
                break;
            default:
                break;
            }
            switch(i % ARCH) {
            case 4:
            case 5:
            case 6:
            case 7:
                reg.template emplace<Exact>(e);
                break;
            default:
                break;
            }
        }

        const double t0 = now_ns();
        for(int i = 0; i < reps; ++i) {
            reg.template view<Position>().each([](Position &p) { p.x += 1.0f; });
        }
        const double ns = (now_ns() - t0) / static_cast<double>(reps);

        if(ns < best) {
            best = ns;
            ck = sum_position_x(reg);
        }
    }

    return {best, ck};
}

template<typename Reg>
BENCH_NOINLINE std::pair<double, double> scale_pass(Reg reg, typename Reg::entity_type first, int reps) {
    reg.template view<Position, Velocity>().each([](Position &p, const Velocity &v) {
        p.x += v.x;
        p.y += v.y;
    });

    const double update_ns = best_of(RUNS, [&] {
        return time_reps(reps, [&] {
            reg.template view<Position, Velocity>().each([](Position &p, const Velocity &v) {
                p.x += v.x;
                p.y += v.y;
            });
        });
    });

    // hecs reads back the Position.x of the first entity its query yields, which
    // is the first entity it created.  EnTT 4.0's storage iterates newest
    // first, so read the first-created handle explicitly: the same quantity and
    // the same number, rather than an order artefact.
    const double ck = static_cast<double>(reg.template get<Position>(first).x);
    return {update_ns, ck};
}

// --------------------------------------------------------------------- reporting
void report(const std::string &scenario, double build_ns, double update_ns, double visited, double checksum) {
    const double per = (visited > 0.0) ? (update_ns / visited) : std::nan("");
    std::printf("EnTT 4.0|%s|%.1f|%.1f|%.4f|%.1f\n", scenario.c_str(), build_ns, update_ns, per, checksum);
}

int unimplemented(const std::string &scenario) {
    std::fprintf(stderr, "EnTT 4.0 driver: scenario '%s' is not implemented\n", scenario.c_str());
    return 3;
}

std::size_t hit_count(int pct) {
    return WORLD * static_cast<std::size_t>(pct) / 100u;
}

// ------------------------------------------------------------------ dispatch
int run_sparse(int pct, int reps) {
    const std::size_t hits = hit_count(pct);
    const double t0 = now_ns();
    auto reg = build_pairs<entt::registry>(WORLD, hits);
    const double build_ns = now_ns() - t0;
    const auto [update_ns, ck] = sparse_pass(std::move(reg), reps);
    report("sparse-" + std::to_string(pct), build_ns, update_ns, static_cast<double>(hits), ck);
    return 0;
}

int run_shape(const std::string &name, int lane_count, int reps) {
    const std::size_t hits = hit_count(10);
    double update_ns = 0.0;
    double ck = 0.0;

    if(lane_count == 2) {
        auto reg = build_pairs<entt::registry>(WORLD, hits);
        std::tie(update_ns, ck) = shape2_pass(std::move(reg), reps);
    } else if(lane_count == 4) {
        auto reg = build_wide<entt::registry, P4, V4, 4>(WORLD, hits);
        std::tie(update_ns, ck) = shape_wide_pass<entt::registry, P4, V4, 4>(std::move(reg), reps);
    } else {
        auto reg = build_wide<entt::registry, P8, V8, 8>(WORLD, hits);
        std::tie(update_ns, ck) = shape_wide_pass<entt::registry, P8, V8, 8>(std::move(reg), reps);
    }

    report("shapes-" + name, 0.0, update_ns, static_cast<double>(hits), ck);
    return 0;
}

int run_three(int reps) {
    const double t0 = now_ns();
    auto reg = build_three<entt::registry>(WORLD, THREE_HITS);
    const double build_ns = now_ns() - t0;
    const auto [update_ns, ck] = three_pass(std::move(reg), reps);
    report("three-components", build_ns, update_ns, static_cast<double>(THREE_HITS), ck);
    return 0;
}

int run_multi(int reps) {
    const double t0 = now_ns();
    auto reg = build_multi<entt::registry>(WORLD);
    const double build_ns = now_ns() - t0;
    const auto [update_ns, ck] = multi_pass(std::move(reg), reps);
    report("multi-query", build_ns, update_ns, static_cast<double>(4u * WORLD), ck);
    return 0;
}

int run_structural(int reps) {
    std::vector<entt::entity> first;
    const double t0 = now_ns();
    auto reg = build_structural<entt::registry>(first);
    const double build_ns = now_ns() - t0;
    const auto [update_ns, ck] = structural_pass(std::move(reg), first, reps);
    report("structural", build_ns, update_ns, 1000.0, ck);
    return 0;
}

int run_spawn(int /*reps*/) {
    const double t0 = now_ns();
    auto reg = build_spawn<entt::registry>();
    const double build_ns = now_ns() - t0;
    const double ck = static_cast<double>(count_position(reg));
    report("spawn", 0.0, build_ns, static_cast<double>(WORLD), ck);
    return 0;
}

int run_bulk_spawn(int /*reps*/) {
    const double t0 = now_ns();
    auto reg = build_bulk<entt::registry>();
    const double build_ns = now_ns() - t0;
    const double ck = static_cast<double>(count_position(reg));
    report("bulk-spawn", 0.0, build_ns, static_cast<double>(WORLD), ck);
    return 0;
}

int run_random_access(int reps) {
    std::vector<entt::entity> ents;
    auto reg = build_random<entt::registry>(ents, RA_WORLD);
    const auto order = lcg_permutation(static_cast<std::uint32_t>(RA_WORLD), 0x5EEDull);
    const auto [update_ns, ck] = random_access_pass(reg, ents, order, reps);
    report("random-access", 0.0, update_ns, static_cast<double>(RA_WORLD), ck);
    return 0;
}

int run_random_write(int reps) {
    std::vector<entt::entity> ents;
    auto reg = build_random<entt::registry>(ents, RA_WORLD);
    const auto order = lcg_permutation(static_cast<std::uint32_t>(RA_WORLD), 0x5EEDull);
    const auto [update_ns, ck] = random_write_pass(reg, ents, order, reps);
    report("random-write", 0.0, update_ns, static_cast<double>(RA_WORLD), ck);
    return 0;
}

int run_fragmentation(int reps) {
    const double t0 = now_ns();
    auto reg = build_frag<entt::registry>();
    const double build_ns = now_ns() - t0;
    const auto [update_ns, ck] = frag_pass(std::move(reg), reps);
    report("fragmentation", build_ns, update_ns, static_cast<double>(FRAG_WORLD), ck);
    return 0;
}

int run_lifecycle(int reps) {
    const auto [update_ns, ck] = lifecycle_cycles<entt::registry>(reps);
    report("lifecycle", 0.0, update_ns, static_cast<double>(WORLD), ck);
    return 0;
}

int run_many_archetypes(int reps) {
    const auto [update_ns, ck] = many_archetypes_cycles<entt::registry>(reps);
    report("many-archetypes", 0.0, update_ns, 8000.0, ck);
    return 0;
}

int run_scale(std::size_t n, int reps) {
    // 64 bit entities: the default 32 bit entt::entity tops out at 2^20 live
    // entities, below the large end of the scale sweep.
    reg64::entity_type first{};
    auto reg = build_scale<reg64>(n, first);
    const auto [update_ns, ck] = scale_pass(std::move(reg), first, reps);
    report("scale-" + std::to_string(n), 0.0, update_ns, static_cast<double>(n / 2u), ck);
    return 0;
}

int scale_reps(std::size_t n) {
    const std::size_t budget = 200'000'000u / std::max<std::size_t>(n, 1u);
    return static_cast<int>(std::max<std::size_t>(20u, std::min<std::size_t>(2000u, budget)));
}

} // namespace

int main(int argc, char **argv) {
    if(argc < 2) {
        std::fprintf(stderr, "usage: %s <scenario>\n", argv[0]);
        return 3;
    }

    const std::string scenario = argv[1];
    const int reps = update_reps();

    if(scenario == "sparse-1") {
        return run_sparse(1, reps);
    }
    if(scenario == "sparse-10") {
        return run_sparse(10, reps);
    }
    if(scenario == "sparse-50") {
        return run_sparse(50, reps);
    }
    if(scenario == "sparse-90") {
        return run_sparse(90, reps);
    }
    if(scenario == "sparse-100") {
        return run_sparse(100, reps);
    }
    if(scenario == "shapes-f32x2") {
        return run_shape("f32x2", 2, reps);
    }
    if(scenario == "shapes-f32x4") {
        return run_shape("f32x4", 4, reps);
    }
    if(scenario == "shapes-f32x8") {
        return run_shape("f32x8", 8, reps);
    }
    if(scenario == "three-components") {
        return run_three(reps);
    }
    if(scenario == "multi-query") {
        return run_multi(reps);
    }
    if(scenario == "structural") {
        return run_structural(reps);
    }
    if(scenario == "spawn") {
        return run_spawn(reps);
    }
    if(scenario == "bulk-spawn") {
        return run_bulk_spawn(reps);
    }
    if(scenario == "random-access") {
        return run_random_access(reps);
    }
    if(scenario == "random-write") {
        return run_random_write(reps);
    }
    if(scenario == "fragmentation") {
        return run_fragmentation(reps);
    }
    if(scenario == "lifecycle") {
        return run_lifecycle(reps);
    }
    if(scenario == "many-archetypes") {
        return run_many_archetypes(reps);
    }
    if(scenario.rfind("scale-", 0) == 0) {
        const std::string digits = scenario.substr(6);
        if(digits.empty() || digits.find_first_not_of("0123456789") != std::string::npos) {
            return unimplemented(scenario);
        }
        const auto n = std::stoull(digits);
        if(n == 0u) {
            return unimplemented(scenario);
        }
        return run_scale(static_cast<std::size_t>(n), scale_reps(static_cast<std::size_t>(n)));
    }

    return unimplemented(scenario);
}