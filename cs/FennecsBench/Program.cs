using System.Diagnostics;
using System.Globalization;
using fennecs;

// Cross-framework ECS benchmark: fennecs driver.
// One scenario per process; prints the same six columns as the Rust and Haskell
// drivers.

const int WORLD = 10_000;
const int RA_WORLD = 100_000;
const int FRAG_WORLD = 5_000;
const int FRAG_ARCH = 100;
const int RUNS = 5;

var reps = int.TryParse(Environment.GetEnvironmentVariable("UPDATE_REPS"), out var r) ? r : 2000;
var scenario = args.Length > 0 ? args[0] : "sparse-10";
Warm();
var report = scenario switch
{
    var s when s.StartsWith("sparse-") => RunSparse(s, reps),
    var s when s.StartsWith("shapes-") => RunShape(s, reps),
    "three-components" => RunThree(reps),
    "multi-query" => RunMulti(reps),
    "structural" => RunStructural(reps),
    "spawn" => RunSpawn(reps),
    "bulk-spawn" => RunBulkSpawn(reps),
    "random-write" => RunRandomWrite(reps),
    "fragmentation" => RunFragmentation(reps),
    "random-access" => RunRandom(reps),
    "lifecycle" => RunLifecycle(reps),
    "many-archetypes" => RunMany(reps),
    var s when s.StartsWith("scale-") => RunScale(s, reps),
    _ => null,
};

if (report is null)
{
    Console.Error.WriteLine($"n/a: fennecs/{scenario}");
    Environment.Exit(3);
}

Console.WriteLine(report.Line());

static double TimeNs(Action action)
{
    var t0 = Stopwatch.GetTimestamp();
    action();
    var dt = Stopwatch.GetTimestamp() - t0;
    return dt * 1e9 / Stopwatch.Frequency;
}

static double BestOf(int runs, Action action)
{
    var best = double.PositiveInfinity;
    for (var i = 0; i < runs; i++) best = Math.Min(best, TimeNs(action));
    return best;
}

static Report Make(string scenario, double buildNs, double updateNs, double visited, double checksum)
    => new("fennecs 0.7.3", scenario, buildNs, updateNs, visited, checksum);

static Report? RunSparse(string scenario, int reps)
{
    if (!int.TryParse(scenario.AsSpan("sparse-".Length), out var pct)) return null;
    var hits = WORLD * pct / 100;
    World? world = null;
    var buildNs = TimeNs(() => world = BuildPairs(WORLD, hits));
    var w = world!;
    UpdatePairs(w);
    var updateNs = BestOf(RUNS, () =>
    {
        for (var i = 0; i < reps; i++) UpdatePairs(w);
    }) / reps;
    var ck = ChecksumPos(w);
    return Make(scenario, buildNs, updateNs, hits, ck);
}

static World BuildPairs(int n, int hits)
{
    var w = new World(n + 1);
    for (var i = 0; i < n; i++)
    {
        var e = w.Spawn();
        e.Add(new Pos(0, 0));
        if (i < hits) e.Add(new Vel(1.0f + i, 0.5f));
    }
    return w;
}

static void UpdatePairs(World w)
    => w.Stream<Vel, Pos>().For(static (ref Vel v, ref Pos p) =>
    {
        p.X += v.X;
        p.Y += v.Y;
    });

static double ChecksumPos(World w)
{
    var ck = 0.0;
    w.Stream<Pos>().For((ref Pos p) => ck += p.X);
    return ck;
}

static Report? RunShape(string scenario, int reps)
{
    var hits = WORLD / 10;
    var name = scenario["shapes-".Length..];
    World? world = null;
    var buildNs = TimeNs(() =>
    {
        var w = new World(WORLD + 1);
        switch (name)
        {
            case "f32x2":
                for (var i = 0; i < WORLD; i++)
                {
                    var e = w.Spawn();
                    e.Add(new Pos(0, 0));
                    if (i < hits) e.Add(new Vel(1.0f + i, 0.5f));
                }
                break;
            case "f32x4":
                for (var i = 0; i < WORLD; i++)
                {
                    var e = w.Spawn();
                    e.Add(new P4(0, 0, 0, 0));
                    if (i < hits) e.Add(new V4(1.0f + i, 0.5f, 0.25f, 0.125f));
                }
                break;
            case "f32x8":
                for (var i = 0; i < WORLD; i++)
                {
                    var e = w.Spawn();
                    e.Add(new P8(0, 0, 0, 0, 0, 0, 0, 0));
                    if (i < hits) e.Add(new V8(1.0f + i, 0.5f, 0.25f, 0.125f, 0.0625f, 0.03125f, 0.015625f, 0.0078125f));
                }
                break;
            default:
                return;
        }
        world = w;
    });
    var w = world!;
    double updateNs;
    double ck;
    switch (name)
    {
        case "f32x2":
            UpdatePairs(w);
            updateNs = BestOf(RUNS, () => { for (var i = 0; i < reps; i++) UpdatePairs(w); }) / reps;
            ck = ChecksumPos(w);
            break;
        case "f32x4":
            w.Stream<V4, P4>().For(static (ref V4 v, ref P4 p) =>
            {
                p.A += v.A; p.B += v.B; p.C += v.C; p.D += v.D;
            });
            updateNs = BestOf(RUNS, () =>
            {
                for (var i = 0; i < reps; i++)
                    w.Stream<V4, P4>().For(static (ref V4 v, ref P4 p) =>
                    {
                        p.A += v.A; p.B += v.B; p.C += v.C; p.D += v.D;
                    });
            }) / reps;
            ck = 0;
            w.Stream<P4>().For((ref P4 p) => ck += p.A);
            break;
        default:
            w.Stream<V8, P8>().For(static (ref V8 v, ref P8 p) =>
            {
                p.A += v.A; p.B += v.B; p.C += v.C; p.D += v.D;
                p.E += v.E; p.F += v.F; p.G += v.G; p.H += v.H;
            });
            updateNs = BestOf(RUNS, () =>
            {
                for (var i = 0; i < reps; i++)
                    w.Stream<V8, P8>().For(static (ref V8 v, ref P8 p) =>
                    {
                        p.A += v.A; p.B += v.B; p.C += v.C; p.D += v.D;
                        p.E += v.E; p.F += v.F; p.G += v.G; p.H += v.H;
                    });
            }) / reps;
            ck = 0;
            w.Stream<P8>().For((ref P8 p) => ck += p.A);
            break;
    }
    return Make(scenario, buildNs, updateNs, hits, ck);
}

static Report RunThree(int reps)
{
    const int hits = WORLD / 10;
    World? world = null;
    var buildNs = TimeNs(() =>
    {
        var w = new World(WORLD + 1);
        for (var i = 0; i < WORLD; i++)
        {
            var e = w.Spawn();
            e.Add(new Pos(0, 0));
            if (i < hits)
            {
                e.Add(new Vel(1, 0.5f));
                e.Add(new Health(1.0f));
            }
        }
        world = w;
    });
    var w = world!;
    var updateNs = BestOf(RUNS, () =>
    {
        for (var i = 0; i < reps; i++)
            w.Stream<Vel, Pos, Health>().For(static (ref Vel v, ref Pos p, ref Health h) =>
            {
                p.X += v.X;
                p.Y += v.Y + h.H * 0.5f;
            });
    }) / reps;
    var ck = 0.0;
    w.Stream<Pos, Vel, Health>().For((ref Pos p, ref Vel v, ref Health h) => ck += p.X + v.X + h.H);
    return Make("three-components", buildNs, updateNs, hits, ck);
}

static Report RunMulti(int reps)
{
    World? world = null;
    var buildNs = TimeNs(() =>
    {
        var w = new World(WORLD + 1);
        for (var i = 0; i < WORLD; i++)
        {
            var e = w.Spawn();
            e.Add(new Qa(0, 0));
            e.Add(new Qb(1, 0.5f));
            e.Add(new Qc(2, 0.25f));
            e.Add(new Qd(3, 0.125f));
        }
        world = w;
    });
    var w = world!;
    var updateNs = BestOf(RUNS, () =>
    {
        for (var i = 0; i < reps; i++)
        {
            w.Stream<Qb, Qa>().For(static (ref Qb b, ref Qa a) => { a.X = b.X + 1; a.Y = b.Y + 0.5f; });
            w.Stream<Qc, Qb>().For(static (ref Qc c, ref Qb b) => { b.X = c.X + 1; b.Y = c.Y + 0.5f; });
            w.Stream<Qd, Qc>().For(static (ref Qd d, ref Qc c) => { c.X = d.X + 1; c.Y = d.Y + 0.5f; });
            w.Stream<Qa, Qd>().For(static (ref Qa a, ref Qd d) => { d.X = a.X + 1; d.Y = a.Y + 0.5f; });
        }
    }) / reps;
    var ck = 0.0;
    w.Stream<Qa, Qb, Qc, Qd>().For((ref Qa a, ref Qb b, ref Qc c, ref Qd d) => ck += a.X + b.X + c.X + d.X);
    return Make("multi-query", buildNs, updateNs, 4 * WORLD, ck);
}

static Report RunStructural(int reps)
{
    const int hits = 1000;
    World? world = null;
    Entity[] first = [];
    var buildNs = TimeNs(() =>
    {
        var w = new World(WORLD + 1);
        var ents = new Entity[WORLD];
        for (var i = 0; i < WORLD; i++) ents[i] = w.Spawn().Add(new Pos(0, 0));
        first = ents[..hits];
        world = w;
    });
    var w = world!;
    var updateNs = BestOf(RUNS, () =>
    {
        for (var i = 0; i < reps; i++)
        {
            foreach (var e in first) e.Add(new Vel(1, 0.5f));
            foreach (var e in first) e.Remove<Vel>();
        }
    }) / reps;
    foreach (var e in first) e.Add(new Vel(1, 0.5f));
    var ck = w.Query<Vel>().Stream().Count;
    foreach (var e in first) e.Remove<Vel>();
    return Make("structural", buildNs, updateNs, hits, ck);
}

static Report RunRandom(int reps)
{
    World? world = null;
    Entity[] ents = [];
    var buildNs = TimeNs(() =>
    {
        var w = new World(RA_WORLD + 1);
        ents = new Entity[RA_WORLD];
        for (var i = 0; i < RA_WORLD; i++) ents[i] = w.Spawn().Add(new OnlyPos(i));
        world = w;
    });
    var order = Permutation(RA_WORLD, 0x5EED);
    var updateNs = BestOf(RUNS, () =>
    {
        for (var i = 0; i < reps; i++)
        {
            var acc = 0.0;
            foreach (var j in order) acc += ents[j].Ref<OnlyPos>().X;
            if (acc < -1) Console.Write("");
        }
    }) / reps;
    var ck = 0.0;
    for (var i = 0; i < 100; i++) ck += ents[order[i]].Ref<OnlyPos>().X;
    return Make("random-access", buildNs, updateNs, RA_WORLD, ck);
}

static Report RunLifecycle(int reps)
{
    const int N = 10_000;
    const int despawn = N / 10;
    const int respawn = N / 20;
    var best = double.PositiveInfinity;
    var ck = 0.0;
    for (var run = 0; run < RUNS; run++)
    {
        var t = TimeNs(() =>
        {
            var acc = 0.0;
            for (var rep = 0; rep < reps; rep++)
            {
                using var w = new World(N * 2);
                var ents = new Entity[N];
                for (var i = 0; i < N; i++)
                {
                    var e = w.Spawn().Add(new Pos(0, 0));
                    if (i < N / 2) e.Add(new Vel(1, 0.5f));
                    ents[i] = e;
                }
                for (var i = 0; i < despawn; i++) ents[i].Despawn();
                for (var i = 0; i < respawn; i++) w.Spawn().Add(new Pos(0, 0)).Add(new Vel(2, 0.25f));
                w.Stream<Vel, Pos>().For(static (ref Vel v, ref Pos p) => { p.X += v.X; p.Y += v.Y; });
                acc += w.Count;
            }
            ck = acc;
        });
        best = Math.Min(best, t / reps);
    }
    return Make("lifecycle", 0, best, N, ck);
}

static Report RunMany(int reps)
{
    const int N = 8000;
    World? world = null;
    var buildNs = TimeNs(() =>
    {
        var w = new World(N + 1);
        for (var i = 0; i < N; i++)
        {
            var e = w.Spawn().Add(new Pos(0, 0));
            switch (i % 8)
            {
                case 0: break;
                case 1: e.Add(new Vel(1, 0.5f)); break;
                case 2: e.Add(new Tag(1)); break;
                case 3: e.Add(new Vel(1, 0.5f)); e.Add(new Tag(1)); break;
                case 4: e.Add(new Exact(true)); break;
                case 5: e.Add(new Vel(1, 0.5f)); e.Add(new Exact(true)); break;
                case 6: e.Add(new Tag(1)); e.Add(new Exact(true)); break;
                default: e.Add(new Vel(1, 0.5f)); e.Add(new Tag(1)); e.Add(new Exact(true)); break;
            }
        }
        world = w;
    });
    var w = world!;
    var updateNs = BestOf(RUNS, () =>
    {
        for (var i = 0; i < reps; i++)
            w.Stream<Pos>().For(static (ref Pos p) => p.X += 1);
    }) / reps;
    var ck = 0.0;
    w.Stream<Pos>().For((ref Pos p) => ck += p.X);
    return Make("many-archetypes", buildNs, updateNs, N, ck);
}

static Report RunScale(string scenario, int reps)
{
    if (!int.TryParse(scenario.AsSpan("scale-".Length), out var n)) return Make(scenario, 0, 0, 0, 0);
    var half = n / 2;
    World? world = null;
    var buildNs = TimeNs(() =>
    {
        var w = new World(n + 1);
        for (var i = 0; i < n; i++)
        {
            var e = w.Spawn().Add(new Pos(0, 0));
            if (i < half) e.Add(new Vel(1, 0.5f));
        }
        world = w;
    });
    var w = world!;
    var r = Math.Max(20, Math.Min(2000, 200_000_000 / Math.Max(1, n)));
    var updateNs = BestOf(RUNS, () =>
    {
        for (var i = 0; i < r; i++)
            w.Stream<Vel, Pos>().For(static (ref Vel v, ref Pos p) => { p.X += v.X; p.Y += v.Y; });
    }) / r;
    var ck = 0.0;
    w.Stream<Pos>().For((ref Pos p) => ck += p.X);
    return Make(scenario, buildNs, updateNs, half, ck);
}

static Report RunSpawn(int reps)
{
    World? world = null;
    var buildNs = TimeNs(() => { world = BuildPairs(WORLD, WORLD); });
    var w = world!;
    return Make("spawn", 0, buildNs, WORLD, w.Count);
}

static Report RunBulkSpawn(int reps)
{
    World? world = null;
    var buildNs = TimeNs(() =>
    {
        var w = new World(WORLD + 1);
        using var template = w.Template();
        template.Add(new Pos(0, 0));
        template.Add(new Vel(1, 0.5f));
        template.Spawn(WORLD);
        world = w;
    });
    var w = world!;
    return Make("bulk-spawn", 0, buildNs, WORLD, w.Count);
}

static Report RunRandomWrite(int reps)
{
    World? world = null;
    Entity[] ents = [];
    var buildNs = TimeNs(() =>
    {
        var w = new World(RA_WORLD + 1);
        ents = new Entity[RA_WORLD];
        for (var i = 0; i < RA_WORLD; i++) ents[i] = w.Spawn().Add(new OnlyPos(i));
        world = w;
    });
    var order = Permutation(RA_WORLD, 0x5EED);
    var updateNs = BestOf(RUNS, () =>
    {
        for (var i = 0; i < reps; i++)
            foreach (var j in order) ents[j].Ref<OnlyPos>().X += 1.0f;
    }) / reps;
    var ck = 0.0;
    for (var i = 0; i < 100; i++) ck += ents[order[i]].Ref<OnlyPos>().X;
    return Make("random-write", 0, updateNs, RA_WORLD, ck);
}

static Report RunFragmentation(int reps)
{
    World? world = null;
    var buildNs = TimeNs(() =>
    {
        var w = new World(FRAG_WORLD + 1);
        for (var i = 0; i < FRAG_WORLD; i++)
        {
            var a = i % FRAG_ARCH;
            var e = w.Spawn().Add(new Pos(0, 0)).Add(new Vel(1, 0.5f));
            if ((a & 1) != 0) e.Add(new T0(0));
            if ((a & 2) != 0) e.Add(new T1(0));
            if ((a & 4) != 0) e.Add(new T2(0));
            if ((a & 8) != 0) e.Add(new T3(0));
            if ((a & 16) != 0) e.Add(new T4(0));
            if ((a & 32) != 0) e.Add(new T5(0));
            if ((a & 64) != 0) e.Add(new T6(0));
        }
        world = w;
    });
    var w = world!;
    var updateNs = BestOf(RUNS, () =>
    {
        for (var i = 0; i < reps; i++)
            w.Stream<Vel, Pos>().For(static (ref Vel v, ref Pos p) =>
            {
                p.X += v.X;
                p.Y += v.Y;
            });
    }) / reps;
    var ck = 0.0;
    w.Stream<Pos>().For((ref Pos p) => ck += p.X);
    return Make("fragmentation", buildNs, updateNs, FRAG_WORLD, ck);
}

static int[] Permutation(int n, ulong seed)
{
    var v = new int[n];
    for (var i = 0; i < n; i++) v[i] = i;
    var state = seed;
    for (var i = n - 1; i > 0; i--)
    {
        state = state * 6364136223846793005UL + 1442695040888963407UL;
        var j = (int)((state >> 33) % (ulong)(i + 1));
        (v[i], v[j]) = (v[j], v[i]);
    }
    return v;
}

// JIT warm-up. Without this the first scenario's build time includes compiling
// every generic Spawn/Add/Stream/For instantiation, which is C#-specific
// startup cost, not ECS work. Rust and GHC are compiled ahead of time.
static void Warm()
{
    using var w = new World(64);
    var e = w.Spawn()
        .Add(new Pos(0, 0)).Add(new Vel(1, 0.5f)).Add(new Health(1))
        .Add(new OnlyPos(0)).Add(new Tag(1)).Add(new Exact(true))
        .Add(new P4(0, 0, 0, 0)).Add(new V4(1, 1, 1, 1))
        .Add(new P8(0, 0, 0, 0, 0, 0, 0, 0)).Add(new V8(1, 1, 1, 1, 1, 1, 1, 1))
        .Add(new Qa(0, 0)).Add(new Qb(1, 1)).Add(new Qc(2, 2)).Add(new Qd(3, 3))
        .Add(new T0(0)).Add(new T1(0)).Add(new T2(0)).Add(new T3(0))
        .Add(new T4(0)).Add(new T5(0)).Add(new T6(0));
    w.Stream<Vel, Pos>().For(static (ref Vel v, ref Pos p) => { p.X += v.X; p.Y += v.Y; });
    w.Stream<Pos>().For(static (ref Pos p) => p.X += 1);
    w.Stream<Vel, Pos, Health>().For(static (ref Vel v, ref Pos p, ref Health h) => p.X += v.X + h.H);
    w.Stream<Qb, Qa>().For(static (ref Qb b, ref Qa a) => a.X = b.X);
    w.Stream<Qc, Qb>().For(static (ref Qc c, ref Qb b) => b.X = c.X);
    w.Stream<Qd, Qc>().For(static (ref Qd d, ref Qc c) => c.X = d.X);
    w.Stream<Qa, Qd>().For(static (ref Qa a, ref Qd d) => d.X = a.X);
    w.Stream<Qa, Qb, Qc, Qd>().For(static (ref Qa a, ref Qb b, ref Qc c, ref Qd d) => a.X += b.X + c.X + d.X);
    w.Stream<V4, P4>().For(static (ref V4 v, ref P4 p) => p.A += v.A);
    w.Stream<V8, P8>().For(static (ref V8 v, ref P8 p) => p.A += v.A);
    e.Remove<Vel>();
    e.Add(new Vel(1, 0.5f));
    var _ = e.Ref<OnlyPos>().X;
    e.Ref<OnlyPos>().X += 1;
    using (var tpl = w.Template())
    {
        tpl.Add(new Pos(0, 0));
        tpl.Add(new Vel(1, 0.5f));
        tpl.Spawn(4);
    }
    var __ = w.Query<Vel>().Stream().Count;
}
record Report(string Framework, string Scenario, double BuildNs, double UpdateNs, double Visited, double Checksum)
{
    public string Line() => string.Create(CultureInfo.InvariantCulture,
        $"{Framework}|{Scenario}|{BuildNs:F1}|{UpdateNs:F1}|{UpdateNs / Visited:F4}|{Checksum:F1}");
}

record struct Pos(float X, float Y);
record struct Vel(float X, float Y);
record struct Health(float H);
record struct OnlyPos(float X);
record struct Tag(int V);
record struct Exact(bool V);
record struct P4(float A, float B, float C, float D);
record struct V4(float A, float B, float C, float D);
record struct P8(float A, float B, float C, float D, float E, float F, float G, float H);
record struct V8(float A, float B, float C, float D, float E, float F, float G, float H);
record struct Qa(float X, float Y);
record struct Qb(float X, float Y);
record struct Qc(float X, float Y);
record struct Qd(float X, float Y);
record struct T0(int V);
record struct T1(int V);
record struct T2(int V);
record struct T3(int V);
record struct T4(int V);
record struct T5(int V);
record struct T6(int V);

