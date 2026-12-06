# Results

2026-12-06。11 个实现（10 个框架 + 一个裸 `Vec` 基线），26 个场景（18 个基础
场景 + 8 个规模点，不含并行），`results/table.txt` 共 **286 个数据行**（加表头
287 行）。本轮采集窗口 load 0.16 → 1.09。并行是另一套协议与另一张表
(`results/parallel.txt`，§9)，不计入这 286 行。

单位是 **ns / 每个实际被访问的实体**，越低越好。`update_ns` 是查询耗时，
`build_ns` 是建世界耗时，分开报告——一个框架可以在一项上快、在另一项上慢。
`spawn` / `bulk-spawn` 没有查询阶段，构建时间放在 `update_ns`（见 §0.7）。

**工具链由 flake 固定：`nix develop` 提供 rustc 1.95.0
（`oxalica/rust-overlay`）、GHC 9.14.1、.NET SDK 10.0.404 与 GCC 16.2 + EnTT 4.0。**
工具链是硬约束，不是可以忽略的细节——见 §0.1。

> **这一版换了 olmecs 的采集口径，而且是全线换。** 2026-12-04 起，olmecs 的
> **所有**对比行（`sparse-*`、`shapes-*`、`random-access`、`lifecycle`、
> `many-archetypes`、`scale-*`）都走标准游戏 API：`newWorld` / `spawn` /
> `insertC` / `cmap` / `getC` / `despawn`。此前只有三条迁了；`sparse-*`、
> `shapes-*`、`many-archetypes`、`scale-*` 仍在调 `Olmecs.SimdLanes` /
> `Olmecs.BroadPhase` 这些**引擎内核**，测的是用户不会写的层。因此这几行的
> olmecs 数字整体变慢，**与旧版不可比**，详见 §0.2b。本轮（2026-12-06）把
> Rust 六列 + baseline、olmecs、apecs、fennecs 与 EnTT 全部在同一窗口重采
> （load 0.16 → 1.09），没有再混用旧数据。

> **apecs 这一列改成调优后的 cache 存储。** 旧的 `Map` 列测的是 apecs 的默认
> 配置，125–455 ns/entity，不能当作它的性能水平。现在按场景组件数选择
> `UCache`/`SCache` 的容量（§0.6），bulk 行降到 5.7–9.4 ns，`random-access`
> 降到 1.814（本表第一），`random-write` 4.270、`spawn` 26.287 也是第一。这
> 不是换了 workload：组件、实体数、查询和 checksum 都没变，只是把存储从
> `IntMap` 换成 apecs 自带的 cache。`Map` 列不再保留，所以 apecs 的旧数字与
> 这一版不可比。

> **2026-12-05 API 重设计。** `mapC` 拆成 `cmap`（纯）和 `cmapM`（effectful）；
> tuple 现在是组件组，`Entity` 是虚拟组件。所有 olmecs bench 已迁移，§1/§2
> 的数字是重设计后重采的。热路径（`c -> c`、`(a,b) -> a`/`b`）仍走原来的
> fused loop，所以数字与重设计前同量级；`(Entity, c)` 和双输出组是新路径。

---

## 0. 读之前必须知道的事

### 0.1 rustc 版本会单独打垮 bevy_ecs 这一列

这是本次最深的问题，也是唯一一个会**静默污染单列**而不改变其他列的效应。

同一个源码、同一台机器、同一 load 窗口，只换编译器：

| rustc | bevy `scale-1M` | bevy `sparse-100` | 其他 6 个框架 |
|---|---|---|---|
| **1.95.0** | **0.533** | 1.100 | 基准 |
| 1.99.1 | 1.838 | 1.408 | 不变 |
| 1.100.1 | 1.731 | 1.516 | 不变 |

bevy 的查询类场景慢 **1.5–3.5 倍**，而 `random-access` 与 `lifecycle` 完全不变
（11.30 vs 11.19、60.33 vs 61.02）。也就是说这不是整体代码生成退化，而是
**bevy 查询迭代这一条路径被编译坏了**——`scale-*` 与 `sparse-*` 正好共用它。

其他六个框架在两套工具链之间差异全部在噪声内（hecs 0.585/0.586、shipyard
4.868/4.894、flecs 0.241/0.242、baseline 0.193/0.193）。唯一另一处明显的是
legion 的 `scale-1M`：1.95 是 0.459、1.100 是 0.320，**方向相反**（新版更快）。

这件事的后果是：**用新版 rustc 采集，bevy 一列会被系统性低估 2–3 倍，而其他列
看起来完全正常**，从表上看不出任何异常。我最初把它误判成「改代码导致布局漂移」，
靠三步排除才定位：

1. 把 bevy 的 `shape8` 改动完全撤销重编 → 仍是 1.73（不是我的改动）
2. 加一个从不调用的函数重编 → 仍是 1.84（不是普通代码布局抖动）
3. 用 rustc 1.95.0 重编同一份源码 → **0.533**（是编译器）

**已固定两处**：

- `flake.nix` 通过 `oxalica/rust-overlay` 锁死 `rust-bin.stable."1.95.0"`，
  所以 `nix develop` 现在**就是**采集用的环境（GHC 9.14.1 + rustc 1.95.0 +
  olmecs 需要的 `vector`/`transformers`）。上一版文档还写着「flake 给的是
  1.99.1，需要换网络环境再固定」——那一步已经做完了。
- `scripts/build.sh` 仍会检查 rustc 版本，非 1.95.x 直接拒绝并说明原因
  （`ALLOW_ANY_RUSTC=1` 可放行）。历史基线也是 1.95 构建的，所以这条约束同时让
  新旧数据可比。

### 0.2 olmecs 的三条 bench 换了采集口径（与旧版不可比）

旧版 `RandomBench` / `LifecycleBench` / `WorldBench` 直接调用裸 store
（`newSparseSet`/`insert`/`getComponent`/`cmapV`），绕过了世界、System monad
和 entity handle。测出来的数字**不是用户写的那条路径**，而且掩盖了真实问题。

2026-12-04 起它们走标准接口：`newWorld` 建世界、`spawn`/`despawn` 增删、
`getC` 读取。代价是三条 olmecs 行整体变慢，**这是口径变化，不是实现退化**：

| 行 | 旧（裸 store） | 新（标准接口） |
|---|---|---|
| `random-access` | 5.443 | **10.405** |
| `lifecycle` | 8.110 | **36.230** |
| `many-archetypes` | 0.186 | **0.753** |

`lifecycle` 里现在包含分配器发号/归还、`despawn` 遍历全部 store；
`random-access` 里包含 `runSystem` 与 entity handle；`many-archetypes` 的旧行
早于「按实体配对」改动，本来就是另一个 benchmark。**跨版本比较这三行没有意义。**

顺带一句历史：旧表里 olmecs 的 `scale-*` 曾整体偏高约 2 倍（`scale-1000000`
0.358 vs 实际 0.166），原因是 `ScaleBench` 的循环被优化器折叠了。已修，本表是
重采后的数据。

### 0.2b 其余 olmecs 行也改成了游戏 API（2026-12-04 第二次）

§0.2 只迁了三条。`sparse-*`、`shapes-*`、`many-archetypes`、`scale-*` 当时仍然
绕过 `World`，直接调 `Olmecs.SimdLanes.joinSimdN`、`Olmecs.BroadPhase` 和裸
`SparseSet`。这些是**引擎内核**，不是 `Olmecs` 顶层导出的游戏 API；`examples/Asteroids.hs`
和 README 的入门代码用的都是后者。把内核数字放进 olmecs 那一列，等于让读者以为
`spawn`/`cmap` 能跑出 0.25 ns/visited。

现在四条都改成 `newWorld` / `spawn`+`insertC` / `cmap` / `getC`。数字变化如下：

| 行 | 旧（内核层） | 新（游戏 API） | 倍数 |
|---|---|---|---|
| `sparse-1` | 0.147 | 1.076 | 7.3x |
| `sparse-10` | 0.129 | 0.995 | 7.7x |
| `sparse-50` | 0.155 | 0.985 | 6.4x |
| `sparse-90` | 0.155 | 0.983 | 6.3x |
| `sparse-100` | 0.155 | 0.946 | 6.1x |
| `shapes-f32x2` | 0.821 | 0.925 | 1.13x |
| `shapes-f32x4` | 1.719 | 1.813 | 1.05x |
| `shapes-f32x8` | 3.680 | 3.674 | 1.00x |
| `random-access` | 0.678 | 10.155 | 15.0x |
| `lifecycle` | 0.066 | 31.20 | 473x |
| `many-archetypes` | 0.367 | 0.628 | 1.71x |

**这不是实现退化，是口径变化。** 游戏 API 的 `cmap` 作用在**类型化的组件值**上
（`Position`/`Velocity` 的 Generic 表示，读出来是值、写回去也是值），内核层直接对
float 泳道发 `addps`。后者快一个数量级，但普通用户拿不到——除非自己 import
`Olmecs.SimdLanes` 并手工搭 archetype 数组，那是另一个引擎。

**这次改动本身也带来一个真实优化**：`cmap` 的两组件 join 以前无条件按实体查稀疏
槽位，即使两个 store 的 dense 顺序完全相同（同一次 `spawn` 写入的常见情况）。
`forEachJoin` 现在先做一次线性同序检查，同序时走连续 zip。两 store 全满时
2.82 → 2.63 ns/visited（7%）；不同序时行为不变。这条有两条定向测试
（同序、反序各一），并用变异测试确认同序分支真的被执行。

**结论必须重写**：olmecs 在这个口径下不再是 9/11 第一。11 个基础场景里只有
`random-access` 仍是第一（10.68，bevy 11.07、hecs 16.24），其余都被 hecs / bevy /
shipyard / legion 超过。这是标准 API 的真实成本，不是测量错误。

**这些数字随后又被 §0.2c 的内部优化降低了约 40%**；下面表格用的是 §0.2c 的最终值，
不是本节的 2.6。

---

### 0.2c 同轮内部优化：Flat 访问器里的除法（2026-12-04 第三次）

口径改完后，`cmap` 的 join 是 2.5–2.7 ns，比 hecs 慢 5 倍。查 Core 发现每个字段
访问都在做一次 **有符号除法**：`Flat` 的 Float/Int 访问器把字节偏移换算成 primop
需要的元素索引时用了 `quotInt#`。偏移永远是非负且按 4/8 对齐的，移位等价：

```haskell
idx4 (I# o) = uncheckedIShiftRL# o 2#
idx8 (I# o) = uncheckedIShiftRL# o 3#
```

隔离探针（同一循环，只换索引算法）：`quot/4` 1.230、`shift` 0.736、
`direct 2i` 0.615 ns/entity。**除法本身占 0.5 ns/实体**，比存储布局（AoS 0.982
vs SoA 0.614）还大。

改完后（`mapInPlace` 同时也做了 4 路展开）：

| 行 | 改前（2.6 口径） | 改后（最终） |
|---|---|---|
| `sparse-1` … `sparse-100` | 2.521–2.646 | **1.497–1.599** |
| `shapes-f32x2/4/8` | 2.592 / 4.507 / 8.164 | **1.494 / 2.395 / 4.138** |
| `many-archetypes` | 1.487 | **0.680** |
| `random-access` | 10.677 | **10.483** |
| `lifecycle` | 37.81 | **40.37**（不受影响，瓶颈是 despawn） |
| `scale-1K…64M` | 2.497–2.693 | **1.497–1.762** |

**这是完全内部的优化：API 没变，用户代码没变。** 与 hecs 的差距从 5–6 倍收到
2.3–3.3 倍；`many-archetypes` 从第 5 升到第 4。下面所有表用的都是这一版数字。

### 0.2d join 的同序检查改成版本缓存（2026-12-04 第四次）

`cmap` 的 join 每次调用都走一遍两个 dense entity 数组，判断能否用连续 zip。
10 000 实体上这次检查是 **0.51 ns/visited**，占 join 的三分之一；而 store 的
dense 顺序只在 insert/delete 时变，固定步长的游戏里重复 join 完全不需要重查。

`SparseSet` 现在带一个 dense-order 版本号（insert/insertWith/delete/insertMany
时 +1）、一个全局唯一 id，以及目标 store 上的一格缓存
`(源 id, 源版本, 自身版本, aligned)`。版本没变就直接复用；任何变更都会让缓存失效。

强制跳过检查的测量是 0.982，加上缓存后也是 0.982——**检查成本被完全摊掉**：

| 行 | §0.2c 后 | 版本缓存后 |
|---|---|---|
| join | 1.49 | **0.982** |
| `sparse-1` … `sparse-100` | 1.497–1.599 | **0.983–1.049** |
| `shapes-f32x2/4/8` | 1.494 / 2.395 / 4.138 | **0.995 / 1.856 / 3.558** |
| `scale-1K…64M` | 1.497–1.762 | **0.980–1.078** |
| `many-archetypes` | 0.680 | 0.680（单组件，不走 join） |
| `random-access` / `lifecycle` | 10.483 / 40.37 | 不变 |

新增一条测试：join → 删除一个 Velocity → 再 join，按实体校验结果；把 delete 的
版本 +1 去掉，这条测试立即失败。

下一步的存储泳道化（SoA）在同一探针上还能把裸循环从 0.736 压到 0.614，
但那是改 `FlatStore` 布局，风险和工作量都比这次大得多；先记录，不在这一轮做。

### 0.2e `spawn` 漏了 INLINE：一个 pragma 值 8.5 ns（2026-12-04 第五次）

`lifecycle` 拆解显示瓶颈不是 `despawn`，而是 `spawn`（36.8 of 42.6 ns）。
再拆：`allocEntity` 5.2、`spawnWith`（alloc + 直接 insert）13.9、`spawn`（走
`InsertAll` 类）22.4。**同一个工作量，类方法路径多 8.5 ns。**

原因是 `spawn` 没有 `INLINE`：跨模块调用保留 `InsertAll` 字典，实例从不特化。
加上 `{-# INLINE spawn #-}` 后：

| | 改前 | 改后 |
|---|---|---|
| spawn 1 组件 | 22.4 | **13.4** |
| spawn 2 元组 | 36.9 | **28.6** |
| `lifecycle` | 40.37 | **33.0** ns/entity/cycle |

`lifecycle` 从第 4 升到第 3（legion 26.4、hecs 29.4、olmecs 33.0、specs 38.4）。

给 `despawn` 加 INLINE 反而让 lifecycle 变慢（32.7 → 34.4，A/B 四轮一致），已不加。

后续：join 的同序缓存原先用「每次 insert 都 +1」的版本号。改成
`(live count, delete count)` 作为 key 后，insert 不再做任何记录，lifecycle 再降到
**30.5**（33.0 → 30.5），join 保持 0.983 不变。

### 0.3 `shapes-f32x8` 有三列其实在跑 `f32x4`

`bevy` / `shipyard` / `specs` 的 `run_shape` 只对 `"f32x2"` 单独处理，`_ =>` 分支
构建并查询 4 lane 组件。旧表里 bevy 的 `f32x4` 与 `f32x8` 是同一个数就是证据。

已为三者补上真正的 `P8`/`V8`（`f32` + 七元组）与 8 lane 查询路径。修复后的比值
`f32x8 / f32x4`：

| | baseline | olmecs | hecs | bevy_ecs | shipyard | legion | flecs | specs |
|---|---|---|---|---|---|---|---|---|
| 比值 | 2.14 | 2.76 | 1.24 | **0.86** | 1.24 | 1.90 | 1.55 | 0.99 |

bevy 的 0.86 是**多组重复测量均可复现**的真实现象，不是噪声：32 字节组件的
archetype 布局让它比 16 字节的更快命中缓存行边界。这恰好说明这个场景值得测——
「更宽的组件更慢」不是一条定律。

### 0.4 两个 checksum 与一个分母问题（已修；checksum 部分 2026-12-06 二次修正）

**`random-access` 的 legion / flecs checksum 恒为 0.0**：两者把 `OnlyPos` 初始化
为 `(0.0, 0.0)` 再求和 `p.0`。数值本身「正确」，但 0.0 无法区分「跑了并读到零」
与「被优化掉了」——而 checksum 的唯一目的就是这个。改成非零初始值后，两者都
报 `2199023255552`。**本版纠正：这个数不是 checksum，是 2^41。** 它们把 f32
累加器跨 reps 累加 2×10^8 次，超过 2^24 后 `acc += 1.0` 取整到偶数，最终卡在
2 的幂上；同表其它列报 5 146 807。现在 legion/flecs 与其它 Rust 列一致：每个 rep
用 f32 累加并 `black_box`，循环结束后在**前 100 个被访问实体**上以 f64 读回，所以
六列应得到同一个值（`results/checksums.txt` 会校验它）。旧表里那两格是产物，
不是测量。

**`many-archetypes` 的 baseline 分母不同**：旧 baseline 用 8 个各 8000 元素的缓冲、
`visited = 64000`；框架是 8000 实体、`visited = 8000`。用
`update_ns / ns_per_visited` 反推可以验证前者得 64006、后者得 8000。**两个不同的
单位放在同一行比较。** 改为 8 个各 1000 元素后，所有行反推值都是 7999–8001。

**`parse_hs` 曾把 olmecs 的 checksum 硬编码为 0**：现在把真实值取出来——
`random-access` 取 `checksum 4999950000`、`many-archetypes` 取
`checksum: pos[0] = 2002.0`（该行在计时行**之后**打印，所以改在 awk 的 `END` 块输
出）。`shapes-*` 与 `scale-*` 过去靠跨行继承（`[0,0]=1`、`warmup`）；本版让两条
驱动在计时行里直接打印 `(checksum=…)`，解析器只认同一行的值，那条跨行状态被删除。

### 0.5 四个缺口，两类性质

| 缺口 | 行 | 实测原因 |
|---|---|---|
| `specs` 缺 32 M / 64 M | 2 行 `n/a` | **库上限**：hibitset 2^24 实体位集。16 777 216 通过，16 777 217 即 panic（`index out of bounds: the len is 4096 but the index is 4096`） |
| `flecs` 缺 64 M | 1 行 `n/a` | **崩溃**：40 M 与 64 M 都 SIGSEGV；32 M 正常。原因未诊断 |
| `flecs` 缺 `many-archetypes` | 1 行 `n/a` | 库限制：flecs 0.1.5 无法表达单组件 filter |
| `specs` 缺 `random-access` | 1 行 `n/a` | 库限制：公开 API 无按 id 取组件 |

前两项是新增 32 M/64 M 点后才暴露的。**不能和真正的 API 限制混在一起**：
`specs` 的 32/64 M 不是「没做」，是**做不了**；`flecs` 的 64 M 是**做崩了**。

### 0.6 apecs 这一列：调优后的 cache 存储

apecs 0.10.1 是这批 Haskell ECS 里最成熟的对照。它的组件存储是可替换的：

- `Map`（默认）：`Data.IntMap.Strict`，O(log n)，永远正确；
- `Cache` / `SCache` / `UCache`：带一个容量固定的缓存层，容量在**类型里**写死。

旧版这一列全部用 `Map`，读出来是 125–455 ns/entity——这是**未调优默认值**的成本，
不是 apecs 能跑出的水平。现在改为 cache 存储，容量按场景的组件数量取下一个 2 的
幂：100 个组件用 128，1000 用 1024，5000 用 8192，10000 用 16384，100000 用
131072，1 M 用 1048576。这不是隐藏优势，而是 cache 的正常用法：`explMembers`
遍历整个 cache，容量远大于组件数就会变成在测 tag 数组，而不是在测查询。

具体选择：

| 场景 | 存储 | 原因 |
|---|---|---|
| `sparse-*`、`scale-*`、`random-access`、`lifecycle`、`many-archetypes` | `UCache` | 组件是 1–2 个 `Float` / `Bool` / `Int`，可直接放进 unboxed vector |
| `shapes-f32x2` / `f32x4` | `UCache` | 二元组 / 四元组有 `U.Unbox` 实例 |
| `shapes-f32x8` | `SCache` | `vector` 没有八元组的 `U.Unbox`；改用手写 `Storable` 的扁平记录，可用 storable vector |

结果：bulk 行从 125–455 ns 降到 **5.7–9.4 ns**，`random-access` 从 124.9 降到
**1.814**（比 olmecs 的 10.003 快 5.5 倍），`random-write` 4.270（比 hecs 快
3.6 倍），`lifecycle` 28.330（olmecs 26.680，仍更快）。它仍然是 `sparse-*` /
`shapes-*` 里最慢的之一（比 hecs 慢 7–15 倍），但已经不再是「比所有框架慢一个
数量级」的那一列。

`scale-*` 仍只到 1 M。原因不是库的上限，而是容量在类型里：4 M 以上的 cache 每个
组件要分配 4 M 个 tag 和组件槽，超过本套件愿意为一行付出的内存/构建时间。4 M–64 M
是真实的 `n/a`，不是没测。

`hs/apecs/ScaleBench.hs` 里写明了截断点，`run.sh` 用真实的 `n/a` 补齐 4 M–64 M，
而不是借用小尺寸的数字外推。

---

### 0.7 本轮新增：四条场景、EnTT 一列（2026-12-06）

表从 22 个场景扩到 26 个（18 个基础场景 + 8 个规模点），实现从 10 个增到
11 个：fennecs 之后加入 **EnTT 4.0（C++）**。四条新场景的完整定义与每个 `n/a`
的原因在 `SCENARIOS.md` §10–§13；这里只记三类会直接影响读表的约定。

**`spawn` / `bulk-spawn` 是构建场景。** 它们没有查询阶段，所以构建时间放在
`update_ns` 列（与 `lifecycle` 相同），`ns/visited` 是每个实体的构建成本。两者
**不进入** overview 的几何平均——把“造实体”和“跑查询”平均成一个数没有意义。
`bulk-spawn` 只收真正的批量 API：hecs `spawn_batch`、bevy `spawn_batch`、
shipyard `bulk_add_entity`、legion `extend`、EnTT `create(range)+insert`、
fennecs `EntityTemplate.Spawn(n)`。specs 只能批量发实体号、组件仍逐实体插入，
所以这一格是 `n/a`，不是换一个 workload。

**Haskell 与 Rust 的 shuffle 不是同一个排列。** Rust 侧的 `random-access` /
`random-write` 用 `state >> 33` 取随机位，olmecs/apecs 驱动用
`div 2097152`（即 `state >> 21`）。两者的分布、工作量与访问模式相同，但读到的
id 不同，所以 checksum 不能跨侧比较；olmecs 与 apecs 彼此一致（`random-write`
都是 4723583），Rust 六列彼此一致（6146807）。这是本轮核对 checksum 时发现的，
旧文档“三个驱动读同样的 id”那句话是错的。

**EnTT 的两处配置。** (1) 场景入口加了
`__attribute__((noinline, flatten))`：整套场景在同一 TU 里时，GCC 会因 inline
单元增长上限把 EnTT 的 `contains()`/`get_as_tuple()` 调用出线化，同一个循环慢
2.2 倍（`sparse-100` 3.44 对 1.55 ns/visited）；`flatten` 只把它恢复到“单场景
一个 TU”的代码生成，算法与数据都没有变。(2) `scale-4M…64M` 用
`basic_registry<std::uint64_t>`：EnTT 默认实体是 32 位、索引 20 位（最多 2^20
个存活实体），4M 起默认实体寻址不到；其它场景仍用默认 32 位实体。两处都写在
数字旁边，不藏在脚注里。

`fragmentation` 测的是**每帧拿一次 query** 的自然路径；hecs 的 `PreparedQuery`
与 bevy 的 `QueryState` 缓存能把这行再压低，但 olmecs/apecs/specs 没有对应的
“预编译查询”对象，做成表行只会是半列 `n/a`，所以差异放在 §4 说明。

### 0.8 驱动补丁（2026-12-06 晚）：表未重采，两列 Haskell 整列作废

这一轮改了四类驱动。**`results/table.txt` 没有重新采集**——本轮只做了驱动改动
与 harness 校验，没有在这台机器上跑完整采集（环境要求见 README“Requirements”），
所以下面这些行**与当前代码不对应**，重跑之前不要引用：

**（a）全部 olmecs / apecs 行（52 行）——两列的时间学与两列的值都变了。**
25 个 Haskell 驱动的 `timeIt` 从 `getCurrentTime` / `utcTimeToPOSIXSeconds`
换成 `GHC.Clock.getMonotonicTimeNSec`（墙钟可被 NTP 步进污染，只有 Haskell 侧
如此），并且每个计时行现在自带 `build=` 与 `update=`：构建一次世界、查询跑一遍
的总纳秒数。旧表里这两列对 Haskell 是 **0**，与其它三列不可比；新表现在会填。
`random-access` / `random-write` 的构建也顺带去掉了多余的一次 `insertC`：新世界
的 id 是稠密的，组件值就是 id，可以直接在 `spawn` 里写，不必先放占位值再覆盖。
因此这 52 行的 `build_ns`/`update_ns` 作废，`ns_per_visited` 的低位数也可能
因时钟变化而变。这部分改动不修的话，**旧表是在声称 Haskell 构建和查询耗时为零**。

**（b）下列 21 行的操作口径变了：**

| 框架 | 行 | 改了什么 |
|---|---|---|
| olmecs | `spawn` | 改为元组 `spawn (Position, Velocity)` + 循环外一次 `runSystem`；旧驱动是 per-entity 两次调用（`spawn` 然后 `insertC`），与其它列的一次构造不可比 |
| olmecs | `shapes-f32x2/4/8` | 世界从 1000 实体（全部带两个组件）改为 10000 实体、前 1000 带 `Velocity`，即 Rust/C#/C++ 的同一世界；除数改为 visited=1000 |
| olmecs | `scale-1000 … scale-64000000` | 前 n/2 带 `Velocity`，除 n/2（此前全部带两个组件、除 n，工作集是别的列的两倍） |
| apecs 0.10.1 | `shapes-f32x2/4/8` | 同上；缓存容量按新的组件数改为 16384（Position）/ 1024（Velocity） |
| apecs 0.10.1 | `scale-1000 … scale-1000000` | 同上 |
| legion 0.4 / flecs 0.1 | `random-access` | f32 跨 rep 累加改为每 rep 一次 f32 + `black_box`，读回前 100 个访问实体、f64（见 §0.4）；种子从 `42` 统一为 `0x5EED`，与其它 Rust 列同一个排列 |

**`spawn` 的三种写法实测（2026-12-06，core 6 pinned，load 0.33–0.44，各三次，
进程内 best-of-5）**：

| 写法 | ns/entity |
|---|---|
| A：`spawn (P, V)`，一次 `runSystem`（新驱动） | 64.8 / 65.0 / 70.9 |
| B：`spawn (P)` + `insertC V`，一次 `runSystem` | 64.9 / 65.1 / 66.3 |
| C：`spawn (P)` + `insertC V`，每实体一次 `runSystem`（旧驱动） | 60.4 / 61.2 / 61.2 |

三者相差在 5% 以内，属于本仓库自己写明的噪声带（README“How to measure”：
同一二进制换布局可达 2×）。**结论是可比性，不是速度**：旧驱动比其它列多一次
API 调用、每次调用还多进一次 `System`，所以换成 A。旧表里的 54.808 今天在这台
机器上复现不出来（A/B/C 都在 61–71），说明那行还叠了机器状态差异；重采时要
整表同窗口采。

**顺带修掉的 harness 问题**（详见 `scripts/run.sh` 注释与 `SCENARIOS.md`）：

- 表只在**每一行都存在**且**每个已记录的 checksum 都对上**之后才写入；
  缺二进制、崩一个场景、checksum 变化都会让本次运行非零退出，旧表原样保留。
- `n/a` 带上原因（`api` / `config` / `not-measured` / `crash` / `no-output`），
  崩溃不再伪装成「库不支持」。
- checksum 一律在计时行内打印；`parse_hs` 的跨行状态（`ck_shape`、`warmup`）删除。
- `results/checksums.txt` 记录上一次可信采集的值；`RECORD_CHECKSUMS=1` 重录。
  本轮未改动的行沿用 2026-12-06 表里的值；**上面作废的 21 行没有记录**，
  重采后用 `RECORD_CHECKSUMS=1` 补齐。
- 每次成功运行把 commit、工具链版本、CPU/RUNS、load 追加到 `results/runs.log`。

## 1. 十八个基础场景

| 场景 | baseline | **olmecs** | hecs | bevy_ecs | shipyard | legion | flecs | specs | apecs | fennecs | EnTT |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `sparse-1` | **0.147** | 0.976 | 0.656 | 3.768 | 1.317 | 1.648 | 8.943 | 96.523 | 9.112 | 9.228 | 1.599 |
| `sparse-10` | **0.130** | 0.905 | 0.471 | 1.286 | 1.069 | 0.592 | 1.028 | 11.760 | 7.173 | 2.384 | 1.583 |
| `sparse-50` | **0.155** | 0.917 | 0.549 | 1.101 | 1.028 | 0.546 | 0.336 | 4.099 | 7.440 | 1.762 | 1.651 |
| `sparse-90` | **0.154** | 0.913 | 0.523 | 1.095 | 1.035 | 0.533 | 0.265 | 3.162 | 7.476 | 1.692 | 1.681 |
| `sparse-100` | **0.155** | 0.912 | 0.525 | 1.079 | 1.015 | 0.531 | 0.255 | 2.991 | 7.333 | 1.648 | 1.553 |
| `shapes-f32x2` | 0.821 | 0.901 | **0.483** | 1.234 | 1.086 | 0.591 | 1.039 | 11.719 | 6.578 | 2.379 | 1.608 |
| `shapes-f32x4` | 1.720 | 1.727 | **1.028** | 2.366 | 1.175 | 1.261 | 1.931 | 11.886 | 8.246 | 2.453 | 1.887 |
| `shapes-f32x8` | 3.680 | 3.314 | **1.276** | 2.040 | 1.458 | 2.389 | 2.959 | 11.970 | 9.356 | 3.624 | 2.017 |
| `three-components` | **0.163** | 1.248 | 0.602 | 1.399 | 2.322 | 0.948 | 1.442 | 11.298 | 7.763 | 2.493 | 2.936 |
| `multi-query` | **0.155** | 0.725 | 0.502 | 1.105 | 1.161 | 0.946 | 0.229 | 2.402 | 5.693 | 1.502 | 1.548 |
| `structural` | — | 19.038 | 47.452 | 98.904 | 33.489 | 147.558 | 210.110 | **3.320** | — | 936.820 | 14.758 |
| `spawn` | — | 54.808 | 42.826 | 118.479 | 73.906 | 262.459 | 598.674 | 37.614 | **26.287** | 1697.768 | 30.348 |
| `bulk-spawn` | — | — | 24.487 | 58.282 | **22.296** | 46.133 | — | — | — | 364.596 | 31.801 |
| `random-write` | **0.647** | 15.447 | 15.371 | 14.910 | 23.387 | 40.769 | 61.345 | — | 4.270 | 23.876 | 15.869 |
| `fragmentation` | 0.914 | 0.912 | 1.060 | 1.538 | 1.151 | **0.889** | 2.801 | 3.954 | 5.768 | 2.688 | 1.571 |
| `random-access` | **0.673** | 10.003 | 14.337 | 11.221 | 36.372 | 14.910 | 63.746 | — | 1.814 | 23.304 | 5.745 |
| `lifecycle` | **0.066** | 26.680 | 31.781 | 60.481 | 55.538 | 25.987 | 650.800 | 37.704 | 28.330 | 818.619 | 25.838 |
| `many-archetypes` | 0.354 | 0.616 | 0.263 | 0.602 | **0.226** | 0.707 | — | 2.459 | 4.159 | 1.687 | 0.459 |

**本轮的第一名是分散的**：apecs 拿走 `random-access`（1.814），flecs 拿走 50% 以上
的 `sparse-*`（0.255–0.336），hecs 拿走 `shapes-*` 与 `bulk-spawn` 第二，shipyard
拿走 `many-archetypes`（0.226），legion 拿走 `fragmentation`（0.889），EnTT 拿走
`lifecycle`（25.838，只比 legion 25.987 快 0.6%，在噪声内）。**olmecs 不再是
`lifecycle` 第一**：26.680 排第三，EnTT 与 legion 分别快 2.7%/2.9%。这是本轮重跑
最直接的结论变化。

- **`sparse-*` 输给 hecs 与 flecs**（0.905–0.976 对 hecs 0.471–0.656、flecs
  0.255–1.028）。flecs 从 50% 起反超，1% 时它自己的查询建立成本是 8.943。
  olmecs 在这组是 0.9–0.98，仍比 hecs 慢 1.4–1.7 倍；内核层的 0.25–0.36 不是
  用户 API 的数字。
- **`shapes-*` 输给 hecs**（0.901/1.727/3.314 对 0.483/1.028/1.276），成本随
  宽度近似线性上升——标量循环的签名。EnTT 的 `f32x8` 是 2.017，比 olmecs 快。
- **`three-components` 在 ECS 列中第 3**（1.248；hecs 0.602、legion 0.948 更快，
  bevy 1.399、flecs 1.442 更慢）。EnTT 2.936 在这条明显落后：它的 `view` 对
  第二组件逐实体做 sparse-set 查找，两组件 join 越宽越吃亏（见 C++ 一节）。
- **`multi-query` 在 ECS 列中第 3**（0.725；flecs 0.229、hecs 0.502）。四个查询
  一帧时，olmecs 的每条查询成本反而接近单查询，因为每个 `cmap` 只做一次对齐
  判定且判定有缓存。
- **`structural` 在 ECS 列中第 3**（19.038；specs 3.320、EnTT 14.758 更快；
  shipyard 33.489、hecs 47.452、bevy 98.904、legion 147.558、flecs 210.110、
  fennecs 936.820 更慢）。这条只做 add/remove，不含 spawn/despawn。
- **`spawn` / `bulk-spawn` 是构建轴**：apecs 26.287 最快，EnTT 30.348、specs
  37.614、hecs 42.826、olmecs 54.808、shipyard 73.906、bevy 118.479、legion
  262.459、flecs 598.674、fennecs 1697.768。批量路径的收益按框架差别很大：
  hecs 42.8→24.5（1.7x）、bevy 118.5→58.3（2.0x）、shipyard 73.9→22.3（3.3x）、
  legion 262.5→46.1（5.7x）、fennecs 1697.8→364.6（4.7x）。**EnTT 30.3→31.8
  没有收益**：它的 `create(range)` 只批量发号，`insert` 仍逐实体写组件。
- **`random-write` 与 `random-access` 的排序不同**：apecs 4.270 第一（UCache 的
  tag+数组写），bevy 14.910、hecs 15.371、olmecs 15.447、EnTT 15.869 几乎并列，
  shipyard 23.387、fennecs 23.876、legion 40.769、flecs 61.345。同框架读写差
  不是常数：hecs 14.337→15.371，legion 14.910→40.769（2.7x，写要过 `entry`），
  shipyard 36.372→23.387（写反而更快）。这就是把这条单独测的理由。
- **`fragmentation`**：legion 0.889、olmecs 0.912、baseline 0.914 几乎并列，
  hecs 1.060、shipyard 1.151；EnTT 1.571、bevy 1.538、fennecs 2.688、flecs
  2.801、specs 3.954、apecs 5.768。hecs 从 `many-archetypes` 的 0.263 涨到
  1.060（4.0x），100 个小 archetype 的缓存与换表代价；olmecs 从 0.616 到 0.912
  （1.5x），因为它的存储不随 archetype 数变化。
- **`lifecycle`**：EnTT 25.838、legion 25.987、olmecs 26.680、apecs 28.330、
  hecs 31.781；fennecs 818.619、flecs 650.800 被逐实体 spawn 拖垮。
- **`many-archetypes`**：shipyard 0.226、hecs 0.263、EnTT 0.459、bevy 0.602、
  olmecs 0.616。
- **规模**：olmecs 0.899（1K）→1.009（64M），1.12x；hecs 0.515→0.939（1.82x）；
  EnTT 1.605→2.068（1.29x）；baseline 0.127→0.647（5.1x）。4M 台阶仍是
  baseline/hecs 的缓存边界，olmecs 的线最平。
- **apecs 仍是调优后的 cache 存储**（§0.6）：bulk 行 5.7–9.4，`random-access`
  1.814 第一，`spawn` 26.287 也是第一。它不再是一列不可讨论的下界。

这些是**当前标准 API 的真实成本**，不是测量问题。内核层（`SimdLanes`/`SimdArch`）
仍然快，但它不在 `Olmecs` 顶层，用户要自己搭 archetype 数组才能拿到；把它写进
这一列就是把内核当成产品。想看内核数字，见 olmecs 仓库 README 的
「 specialised engines」一节，两组数分开列。

### C# (fennecs 0.7.3)

The tenth column is a C# archetype ECS, built with .NET SDK 10 in the same
flake. It is split out of the main table because its **build/spawn path is an
order of magnitude slower** than the Rust and Haskell columns, and because its
scale sweep stops at 1 M; putting it in the same wide table would bury both
facts. Update rows are directly comparable.

| scenario | fennecs | hecs | olmecs |
|---|---|---|---|
| `sparse-1` | 9.228 | **0.656** | 0.976 |
| `sparse-10` | 2.384 | **0.471** | 0.905 |
| `sparse-50` | 1.762 | **0.549** | 0.917 |
| `sparse-90` | 1.692 | **0.523** | 0.913 |
| `sparse-100` | 1.648 | **0.525** | 0.912 |
| `shapes-f32x2` | 2.379 | **0.483** | 0.901 |
| `shapes-f32x4` | 2.453 | **1.028** | 1.727 |
| `shapes-f32x8` | 3.624 | **1.276** | 3.314 |
| `three-components` | 2.493 | **0.602** | 1.248 |
| `multi-query` | 1.502 | **0.502** | 0.725 |
| `structural` | 936.820 | 47.452 | **19.038** |
| `spawn` | 1697.768 | 42.826 | **54.808** |
| `bulk-spawn` | 364.596 | **24.487** | — |
| `random-write` | 23.876 | **15.371** | 15.447 |
| `fragmentation` | 2.688 | 1.060 | **0.912** |
| `random-access` | 23.304 | 14.337 | **10.003** |
| `lifecycle` | 818.619 | 31.781 | **26.680** |
| `many-archetypes` | 1.687 | 0.263 | 0.616 |
| `scale-1K … 1M` | 1.609–3.181 | 0.515–0.595 | 0.899–0.919 |

Why the `structural` and `lifecycle` rows are so far out: fennecs' per-entity
`Spawn().Add(...)` / `Add` / `Remove` path costs about **1.7 µs per entity** in
this driver (`spawn` 1697.8), against ~20–50 ns for the archetype engines. Its own README
benchmark uses the batch `EntityTemplate` path for creation, which is a
different operation; this table measures the per-entity API every framework
uses. The build column in `results/table.txt` shows the same ~1 µs/entity.

The scale sweep stops at 1 M because 4 M would be ~4 s per build and ~100 MB
in this per-entity path; 64 M would be about a minute and several GB. The four
larger rows are `n/a` as a **driver hard cap**, not a library limit; that is
recorded in `SCENARIOS.md`.

### C++ (EnTT 4.0)

The eleventh column is EnTT 4.0, header-only C++ built with GCC 16.2 from the
same flake. It behaves like the production library it is: fast single-entity and
structural paths, a slower default two-component `view`.

| scenario | EnTT | hecs | olmecs |
|---|---|---|---|
| `sparse-1` | 1.599 | **0.656** | 0.976 |
| `sparse-10` | 1.583 | **0.471** | 0.905 |
| `sparse-50` | 1.651 | **0.549** | 0.917 |
| `sparse-90` | 1.681 | **0.523** | 0.913 |
| `sparse-100` | 1.553 | **0.525** | 0.912 |
| `shapes-f32x2` | 1.608 | **0.483** | 0.901 |
| `shapes-f32x4` | 1.887 | **1.028** | 1.727 |
| `shapes-f32x8` | 2.017 | **1.276** | 3.314 |
| `three-components` | 2.936 | **0.602** | 1.248 |
| `multi-query` | 1.548 | **0.502** | 0.725 |
| `structural` | 14.758 | 47.452 | 19.038 |
| `spawn` | **30.348** | 42.826 | 54.808 |
| `bulk-spawn` | 31.801 | **24.487** | — |
| `random-write` | 15.869 | 15.371 | 15.447 |
| `fragmentation` | 1.571 | **1.060** | 0.912 |
| `random-access` | **5.745** | 14.337 | 10.003 |
| `lifecycle` | **25.838** | 31.781 | 26.680 |
| `many-archetypes` | 0.459 | **0.263** | 0.616 |
| `scale-1K … 64M` | 1.605–2.068 | 0.515–0.939 | 0.899–1.009 |

Why the two-component `view` trails hecs: EnTT's `view<A, B>` iterates one pool
and performs a sparse-set lookup (`contains` + `get_as_tuple`) for the second
component on every entity, while hecs walks an archetype row with a precomputed
offset. At `sparse-100` that is 1.553 against 0.525, 3.0x. On single-entity
access and lifecycle the ordering inverts: `random-access` 5.745 (only apecs'
tuned cache at 1.814 is faster) and `lifecycle` 25.838 first. EnTT's
`group<...>` can own both components and make the dense loop contiguous, but it
changes storage ownership and is a different API; it is not measured here, and
this column is the default `view` a user writes first.

Two configuration notes, kept next to the numbers rather than hidden:

- Scenario entry points are `__attribute__((noinline, flatten))`. Without
  `flatten`, GCC refuses to inline EnTT's small storage accessors because the
  binary carries every scenario and hits its inline-unit-growth cap; the
  identical loop measures 3.44 instead of 1.55 at `sparse-100` (2.2x). `flatten`
  restores one-scenario-TU code generation; it changes no algorithm or data.
- `scale-4M … 64M` uses `basic_registry<std::uint64_t>`. EnTT's default entity
  is 32-bit with a 20-bit index, so more than 2^20 live entities cannot be
  addressed at all; other scenarios use the default entity. The scale checksums
  match hecs exactly (10001 / 1001 / 251 / 101), so the widened handle did not
  change the workload.

`bulk-spawn` shows no gain (30.348 → 31.801): `create(range)` is a bulk id
allocation, but `insert` still writes components entity by entity.

### 命中率：olmecs 几乎没有查询建立成本

| | 1% | 10% | 50% | 90% | 100% | 摆幅 |
|---|---|---|---|---|---|---|
| **olmecs** | 0.976 | 0.905 | 0.917 | 0.913 | 0.912 | **1.07x** |
| apecs | 9.112 | 7.173 | 7.440 | 7.476 | 7.333 | **1.24x** |
| hecs | 0.656 | 0.471 | 0.549 | 0.523 | 0.525 | 1.39x |
| shipyard | 1.317 | 1.069 | 1.028 | 1.035 | 1.015 | 1.30x |
| bevy_ecs | 3.768 | 1.286 | 1.101 | 1.095 | 1.079 | 3.49x |
| legion | 1.648 | 0.592 | 0.546 | 0.533 | 0.531 | 3.10x |
| flecs | 8.943 | 1.028 | 0.336 | 0.265 | 0.255 | **35.1x** |
| specs | 96.523 | 11.760 | 4.099 | 3.162 | 2.991 | **32.3x** |
| EnTT | 1.599 | 1.583 | 1.651 | 1.681 | 1.553 | 1.08x |
| fennecs | 9.228 | 2.384 | 1.762 | 1.692 | 1.648 | 5.60x |

olmecs 的 1.07x 摆幅同样说明它的每次查询固定开销基本为零——变慢不是因为
查询建立，而是因为每访问一个实体要读写类型化组件（约 1.0 ns）。EnTT 也是平
（1.08x），因为它的 `view` 成本是每实体两次 sparse-set 查找，不是每次查询的
建立成本。flecs / specs 1% 命中率的数字（8.9 / 96.5）几乎全是查询建立与调度器
开销——35 倍 / 32 倍摆幅就是 archetype ECS 的签名；fennecs 的 5.6 倍介于两者之间。

### 组件宽度：标准 API 是逐字段标量，成本随宽度上升

| olmecs 游戏 API | 实测 | 相对 f32x2 | hecs | 相对 hecs |
|---|---|---|---|---|
| `f32x2` | 0.901 | 1.00x | 0.483 | 1.9x 慢 |
| `f32x4` | 1.727 | 1.92x | 1.028 | 1.7x 慢 |
| `f32x8` | 3.314 | 3.68x | 1.276 | 2.6x 慢 |

字段数翻倍时成本约翻 2 倍，与「每个 float 一次读、一次写」的标量模型一致；
这不是 SIMD 的宽度成本，因为标准 API 的 `cmap` 根本没有发 `addps`。旧表里
0.127 / 0.249 / 0.686 是 `SimdLanes.joinSimdN` 的数字——引擎内核，不是游戏 API。

---
## 2. 规模扩展：1 K → 64 M

| 实体数 | baseline | **olmecs** | hecs | bevy_ecs | shipyard | legion | flecs | specs | apecs | fennecs | EnTT |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 000 | **0.127** | 0.899 | 0.515 | 1.029 | 1.037 | 0.674 | 1.970 | 21.31 | 8.242 | 3.181 | 1.605 |
| 10 000 | **0.147** | 0.916 | 0.557 | 0.556 | 1.021 | 0.483 | 0.408 | 4.086 | 7.514 | 1.771 | 1.665 |
| 100 000 | **0.189** | 0.920 | 0.598 | 0.517 | 1.039 | 0.464 | 0.259 | 2.223 | 7.337 | 1.620 | 1.697 |
| 1 000 000 | **0.185** | 0.919 | 0.595 | 0.505 | 1.038 | 0.459 | 0.233 | 2.026 | 7.461 | 1.609 | 1.710 |
| 4 000 000 | **0.255** | 0.996 | 0.635 | 0.574 | 1.355 | 0.496 | 0.320 | 2.039 | — | — | 1.953 |
| 16 000 000 | **0.555** | 1.007 | 0.899 | 0.884 | 1.553 | 0.664 | 0.686 | 2.200 | — | — | 2.035 |
| 32 000 000 | **0.676** | 1.008 | 0.783 | 0.932 | 2.043 | 0.688 | 0.752 | — | — | — | 2.052 |
| 64 000 000 | **0.647** | 1.009 | 0.939 | 0.939 | 1.666 | 0.704 | — | — | — | — | 2.068 |

**olmecs 名次（只算 ECS 框架）：1 K 第 3、10 K 第 4、100 K–32 M 第 5、64 M 第 4。**
0.899–1.009 ns/entity（1.12x），比 hecs（0.515–0.939）慢 1.1–1.7 倍；到 64 M 只剩
1.07 倍。legion 在 16 M 以上第一（0.664–0.704），flecs 在 100 K–4 M 最快（0.233–0.320）。

apecs 在这一节只走到 1 M（§0.6）：8.24 → 7.46 ns/entity，也几乎是平的
（每段 0.91–1.02x）。这是 cache 的正常形状：容量按实体数取，每次读写是 tag 检查
加数组索引。4 M 以上是 `n/a`，原因是容量写在类型里、4 M+ 的 cache 分配超出本套件
愿意付出的内存，不是没测。

曲线几乎完全平坦：1 K → 64 M 只漂移 **1.12x**，而 hecs 漂移 1.82x、baseline 5.1x。
原因是它每个实体固定花 ~1.0 ns 在类型化组件读写上，工作集离开缓存后内存延迟被
计算掩盖。**平坦不等于快**：它只是说明 per-entity 成本不随工作集变化，并没有让
olmecs 在 16 M 以上更接近 baseline（hecs 仍更近）。

### 各段增速

| impl | 1K→10K | 10K→100K | 100K→1M | 1M→4M | 4M→16M | 16M→32M | 32M→64M |
|---|---|---|---|---|---|---|---|
| baseline | 1.15x | 1.28x | 0.98x | 1.38x | 2.18x | 1.22x | 0.96x |
| olmecs | 1.02x | 1.00x | 1.00x | 1.08x | 1.01x | 1.00x | 1.00x |
| hecs | 1.08x | 1.07x | 1.00x | 1.07x | 1.42x | 0.87x | 1.20x |
| bevy_ecs | 0.54x | 0.93x | 0.98x | 1.14x | 1.54x | 1.05x | 1.01x |
| shipyard | 0.98x | 1.02x | 1.00x | 1.30x | 1.15x | 1.32x | 0.82x |
| legion | 0.72x | 0.96x | 0.99x | 1.08x | 1.34x | 1.04x | 1.02x |
| flecs | 0.21x | 0.64x | 0.90x | 1.37x | 2.15x | 1.10x | — |
| specs | 0.19x | 0.54x | 0.91x | 1.01x | 1.08x | — | — |
| apecs | 0.91x | 0.98x | 1.02x | — | — | — | — |
| fennecs | 0.56x | 0.91x | 0.99x | — | — | — | — |
| EnTT | 1.04x | 1.02x | 1.01x | 1.14x | 1.04x | 1.01x | 1.01x |

### 4 M 那道坎是 baseline/hecs 的台阶，olmecs 没有

| baseline | 1 M | 4 M | 16 M | 32 M | 64 M |
|---|---|---|---|---|---|
| ns/entity | 0.185 | 0.255 | 0.555 | 0.676 | 0.647 |
| 每步增长 | — | 1.38x | 2.18x | 1.22x | 0.96x |

baseline（裸 `Vec`，无实体层）在 1 M → 4 M 之间工作集离开 L3，4 M → 16 M 再跳
2.18x；hecs 也在 1 M→4 M 涨 1.07x、4 M→16 M 涨 1.42x。这正是「内存受限」的形状。
olmecs 这条曲线没有这个台阶，因为它在每个实体上先付了 ~1.0 ns 的指令成本，内存
延迟不是瓶颈。**不要把它读成「olmecs 的缓存行为更好」**：同一条曲线在 1 K 就已经
是这个高度。

## 3. 并行：`cmapPar` 存在，但不进这张表

`Olmecs` 的核心 API 现在有 `cmapPar` / `cmapParWith`（`Olmecs.System`），把
`c -> c` 和两组件 join 的 fused loop 切成连续区间，交给 RTS capabilities。
本表仍然是**单核**协议（`taskset -c 6`），并行与它不是同一个测量口径，所以
26 个场景里没有 `parallel-*` 行；并行 scaling 单独放在 §9。

此前那张平行表测的是 `Olmecs.SimdLanes` 的裸 `ArchN` 分块循环——引擎层，
不是核心 API，那批数据和 bench 已删除。现在的 `cmapPar` 走的是标准
`newWorld`/`spawn`/`cmap` 同一条 fused path，只是按区间切分。

## 4. 哪些场景反转了排序

| 场景 | 谁好 | 谁差 |
|---|---|---|
| `sparse-1` | hecs 0.656 | specs 96.523（差 147 倍）；EnTT 1.599 |
| `sparse-100` | flecs 0.255 | specs 2.991；olmecs 0.912 |
| `shapes-f32x2` | hecs 0.483 | specs 11.719；olmecs 0.901 |
| `shapes-f32x4` | hecs 1.028 | specs 11.886；olmecs 1.727 |
| `shapes-f32x8` | hecs 1.276 | specs 11.970；olmecs 3.314 |
| `three-components` | hecs 0.602 | specs 11.298；olmecs 1.248 |
| `multi-query` | flecs 0.229 | specs 2.402；olmecs 0.725 |
| `structural` | **specs 3.320** | fennecs 936.820；flecs 210.110；olmecs 19.038 第三 |
| `spawn` | **apecs 26.287** | fennecs 1697.768；flecs 598.674；olmecs 54.808 |
| `bulk-spawn` | **shipyard 22.296** | fennecs 364.596；bevy 58.282；hecs 24.487 第二 |
| `random-write` | **apecs 4.270** | flecs 61.345；legion 40.769；olmecs 15.447 |
| `fragmentation` | **legion 0.889** | apecs 5.768；specs 3.954；olmecs 0.912 第二 |
| `random-access` | **apecs 1.814** | flecs 63.746、shipyard 36.372；EnTT 5.745 第二，olmecs 10.003 |
| `lifecycle` | **EnTT 25.838** / legion 25.987 | flecs 650.800、fennecs 818.619；olmecs 26.680 第三 |
| `many-archetypes` | shipyard 0.226 / hecs 0.263 | specs 2.459；olmecs 0.616 |

- **olmecs 在本窗口没有任何第一。** 最接近的是 `fragmentation` 第二（0.912，
  比 legion 0.889 慢 2.6%）和 `lifecycle` 第三（26.680，比 EnTT 25.838 慢
  3.3%、比 legion 25.987 慢 2.7%）。其余 bulk 场景比 hecs 慢 1.4–2.6 倍，
  `shapes-f32x8` 只赢 specs 与 apecs。这不是 bench 的选择问题，是标准 API 的
  逐实体成本。
- **shipyard 是双面性最强的。** `many-archetypes` 第一（0.226）、`bulk-spawn`
  第一（22.296），但 `random-access` 是倒数第三（36.372，比 hecs 慢 2.5 倍、
  比 apecs 慢 20 倍）。
- **bevy 的 `shapes-f32x8` 比 `f32x4` 更快**（2.040 vs 2.366，1.16x）——见
  §0.3，这是可复现的布局效应，也是唯一在多列中「加宽反而变快」的框架。
- **legion 拿走 `fragmentation` 第一（0.889）**、`lifecycle` 第二（25.987），
  64 M 仍快（0.704）；但 `shapes-f32x8` 是 2.389，比 hecs 慢 87%。
- **specs 在 `sparse-1` 被甩开一个数量级**（96.523），但 `structural` 第一
  （3.320），`lifecycle` 37.704 也快过 bevy 与 shipyard。
- **apecs 现在可以进排序讨论。** `random-access` 第一（1.814）、`spawn` 第一
  （26.287）、`random-write` 第一（4.270），`lifecycle` 第四（28.330）。
  它仍比 hecs 慢 2.1–7.0 倍，但不再是「比所有框架慢一个数量级」的那一列。
- **EnTT 的第一在单实体与生命周期上。** `lifecycle` 25.838 第一、
  `random-access` 5.745 第二（只输 apecs 的调优 cache）、`structural` 14.758
  第二（只输 specs 的 `Vec<Option<T>>`）。但它的两组件 `view` 在
  `sparse-100` 是 1.553，比 hecs 慢 3.0 倍——见 C++ 一节。

只跑一个 `pos_vel` 会把上面每一条都藏掉。

---

## 5. 三处不是同类比较

**`baseline` 不是 ECS。** 它是裸 `Vec` 循环，显示「算术本身要多少钱」。赢它没有
意义；离它远是拥有实体的代价。标准游戏 API 相对 baseline：`sparse-*` 慢
5.8–7.0 倍、`shapes-*` 慢 0.90–1.10 倍（`f32x8` 已经快过裸 `Vec`）、
`many-archetypes` 慢 1.7 倍、`4 M` 慢 3.9 倍、`random-access` 慢 14.9 倍、
`lifecycle` **慢 404 倍**（baseline 根本没有实体句柄）。

**布局没有固定。** Rust baseline 把每个泳道放各自数组（`pos[l * WORLD + i]`）；
olmecs 把组件的 float 相邻存放（`pos[i*2]`、`pos[i*2+1]`）。交错布局是 SIMD
内核一次 `addps` 覆盖整个组件的前提，但标准 API 的 `cmap` 是标量循环，用不到它。
所以本表 olmecs 的 `shapes-*` 数字既不是「交错布局的代价」也不是「向量化的
收益」，就是逐字段读写的成本。内核层（`SimdLanes`）在同一布局上能到 0.13–0.69，
但那不在这一列。

**apecs 用的是调优后的 cache，不是默认 `Map`。** `Cache`/`SCache`/`UCache`
是 apecs 的另一套存储，容量在类型里。本表按场景的组件数量选容量（§0.6），
并逐场景选择 unboxed/storable cache——这是 apecs 自己的 benchmark 也单列的
调优轴，不是给它换了一个更简单的 workload。所以 apecs 的 5.7–9.4 ns 是**调优后**
的水平；它仍比 hecs 慢，但那是同样的 `pos+vel` 查询在不同存储实现上的差距。
反过来，也不能因为 apecs 在 `random-access` 上更快就推断 olmecs 的 bulk 设计
不如 apecs：两列比的是不同的存储策略。

---

## 6. 测量陷阱（每条都先给出过错误答案）

**rustc 版本。** §0.1：1.99.1 / 1.100.1 让 bevy 的查询场景慢 1.5–3.5 倍，
其他六个框架不受影响。已加构建期检查，并用 flake 固定 1.95.0。

**`panic = "abort"`** 让 hecs 在同一份源码上测出 0.921 而不是 0.518。

**`#[inline(never)]` 且 world 作为参数传入**，两者都必需，否则 LLVM 把循环计数器
溢出到栈：`hecs::World` 作为参数 0.515，作为 `main` 局部变量 0.921。

**结果被丢弃的循环会被删除。** 第一版 `ScaleBench` 打印 0.000 ns/entity——join 被
整体折叠；第一版 `ParallelBench` 只跑一次再除以 reps，打印 **0.005 ns/entity**
处理一百万个实体。这就是为什么 §0.4 那个 checksum=0 必须修。

**`-fno-code` 会抑制 GHC RULE 触发**，曾让整条调查线得出错误结论。

**不绑核，同一二进制最多差 4 倍。** 本次也验证：load 升到 5.3 时同一条
`scale-64000000` 三次给出 0.739 / 1.439 / 0.724，**差 2 倍**。

**一次只跑一个场景。** 同一二进制里装多个场景，测出来比单场景慢约 1.8 倍。

---

## 7. 哪些能引用，哪些不能

- **olmecs 在本窗口没有任何第一。** 最接近的是 `fragmentation` 第二（0.912，
  比 legion 0.889 慢 2.6%）与 `lifecycle` 第三（26.680，比 EnTT 25.838 慢 3.3%）；
  `random-access` 第三（10.003；apecs 1.814、EnTT 5.745 更快）。其余 bulk 场景
  排在 hecs/bevy/shipyard/legion 之后。这是标准游戏 API 的数字。
- **`structural` 第三**（19.038；specs 3.320、EnTT 14.758 更快，shipyard 33.489
  更慢）。只做 add/remove，olmecs 的稀疏集 insert/delete 比 archetype 换表便宜。
- **查询建立成本基本为零**：`sparse-*` 摆幅 1.07x，对照 flecs 35x、specs 32x。
- **规模曲线几乎完全平坦**（1 K–64 M 漂移 1.12x），高度 0.899–1.009 ns/entity，
  名次 3–5。平坦不等于快。
- **`spawn` / `bulk-spawn` 是构建轴**：olmecs 54.808 / `n/a`；apecs 26.287 第一，
  批量收益 hecs 1.7x、bevy 2.0x、shipyard 3.3x、legion 5.7x、fennecs 4.7x。
  olmecs 没有批量 API，所以这一轴的上限是 54.8。
- **flecs 的固定成本/命中成本权衡**：`sparse-1` 8.943 → `sparse-100` 0.255
  （35x），建世界 598.674 是 hecs（42.826）的 14 倍；但 `lifecycle` 650.800 是末位。
- **4 M 台阶属于 baseline/hecs，不属于 olmecs**：baseline 1.38x 后 2.18/1.22/0.96，
  hecs 4 M→16 M 涨 1.42x；olmecs 每个区间都在 ±8% 内（1.00–1.08x）。
- **olmecs 的 SIMD/archetype 引擎不在本表**：它们不通过 `Olmecs` 顶层导出，
  对应 bench 已从 olmecs 仓库删除，所有 benchmark 代码现在都在 `../ecs-benchmark`。

---

## 8. 剩余项

已修：§0.3–0.5 全部；§0.1 由 flake 与构建脚本固定；§0.2b 口径迁移；本轮补上
`spawn` / `bulk-spawn` / `random-write` / `fragmentation` 与 EnTT 列（§0.7）。

仍待处理，按影响排序：

1. **标准 API 的逐实体 bulk 成本**：sparse/shape 行 0.90–1.01 ns（`f32x8` 3.31），
   比 hecs 慢 1.4–2.6 倍。唯一值得做的方向仍是让 `cmap` 的 join 在内核里走向量
   路径，属于存储/API 设计变更，不能靠改 bench 解决。
2. **`despawn` 随 store 数量线性增长**；`lifecycle` 26.680 已跌到第三（EnTT
   25.838、legion 25.987，差 2.7–3.3%）。解法是实体位掩码，属于设计变更。
3. **`fragmentation` 0.912 第二**，只比 legion 慢 2.6%，但仍是 `many-archetypes`
   （0.616）的 1.5 倍：多出来的不是 archetype 数（稀疏集不随它变），而是 9 个组件
   store 的缓存足迹。prepared query 对象能再压，但需要新 API。
4. **`spawn` 54.808、`bulk-spawn` n/a**：标准 API 没有批量构造，逐实体
   `spawn` + 每个组件一次 `insertC` 就是上限。apecs 的 26.287 说明纯函数式
   构造可以更快；这是 API 取舍，不是测量问题。
5. **查 `flecs` 的 64 M 段错误**（40 M 与 64 M SIGSEGV，32 M 正常）；它与
   `specs` 的 hibitset 2^24 上限都应写进 README/SCENARIOS.md。
6. **`shapes-f64x2` 与 `dense`** 在 SCENARIOS.md 里定义了但没实现。
7. **EnTT 的 `group<...>` 路径未测**（它要求组件所有权，是不同 API，见 C++
   一节）；tags/filters、change detection、memory footprint 仍是覆盖矩阵的空白，
   原因在 BENCHMARK-SURVEY.md。

---

## 9. 并行：8 workers，独立协议

![Speedup of the same loop with 8 workers](charts/parallel.svg)

`results/parallel.txt` 是**另一套协议**：进程钉在 8 个核（`taskset -c 0-7`），
每个框架用自己的并行 API，serial 与 parallel 在**同一进程、同一世界**上测量。
表里的数字是**对该框架自己 serial pass 的加速比**，不是跨框架的 ns/entity；
绝对时间（每次 pass 的总 ns）在 `parallel.txt`。

| 框架 | 100 K | 1 M | 4 M |
|---|---|---|---|
| olmecs `cmapPar` | 2.32 | 3.97 | 2.94 |
| bevy_ecs `par_iter` | **4.46** | **7.91** | 1.88 |
| shipyard `par_iter` | 1.44 | 2.65 | 1.28 |
| specs `par_join` | 3.57 | 4.74 | **3.74** |
| legion `par_for_each_mut` | 1.35 | 4.41 | 1.84 |
| bare `Vec` + rayon | 0.42 | 1.75 | 1.27 |

- **bevy 1 M 的 7.91x 是真实的并行吞吐**，但 4 M 掉到 1.88x：32 MB 组件工作集
  离开 L3，8 个核一起等内存。它的 serial 每 pass 重建 query，parallel 复用
  `QueryState`，speedup 里包含这部分口径差异（见下）。
- **specs 最稳**（3.57/4.74/3.74），4 M 仍接近 4x；它的 `par_join` 按存储分块，
  每块的数据局部性好。
- **olmecs 2.32/3.97/2.94**：`cmapParWith 8` 把 fused loop 切成 8 段；4 M 时同样
  受带宽限制。旧版 olmecs-only 表（100 K 2.9x / 1 M 5.1x / 4 M 2.6x）测的是
  不同 hits 与采集口径，已删除，不与本表混用。
- **bare floor 在 100 K 是 0.42x**：rayon 的唤醒/分块成本高于 100 K 实体的
  并行收益；它在 1 M 是 1.75x，4 M 1.27x——floor 本身已在 L3 带宽上，能并行化的
  余量本来就小。这不是 ECS 的错，也不是 rayon 的错，是工作集大小的形状。

三处口径必须记住：

1. **speedup 是对自家 serial pass**，不是跨框架比较 `parallel_ns`。跨框架比绝对
   并行时间会把线程池默认值和查询重建策略当成框架性能。
2. **8 workers 是固定的**（`taskset -c 0-7`，olmecs `+RTS -N8`；rayon/bevy 读
   `available_parallelism`）。换 N 或去掉绑核会改变排序，这一列不可外推。
3. **未实现的框架是 `n/a`，不是代理**：hecs 0.11 按设计是单线程；flecs 0.1.5 的
   Rust binding 没暴露 C 的 worker API；apecs、fennecs、EnTT 在锁定版本里没有
   并行迭代 API。

本轮并行套件是一个**独立的 `ecs-benchmark-par` 二进制**，主二进制因此重新编译。
对单核表做过交替 A/B（旧/新二进制各 best of 5，同一分钟）：hecs +0.1%、
bevy −0.3%、shipyard +2.5%、baseline +4.4%、specs −6.8%；同一时刻用旧二进制重测，
与表内数字本身已差 4–15%（机器状态），所以没有重采单核表。

## 附：`nix flake check` 与工具链

flake 现在固定了采集用的工具链：

```
$ nix develop --command bash -c 'rustc --version; ghc --version'
rustc 1.95.0 (59807616e 2026-04-14)
cargo 1.95.0 (f2d3ce0bd 2026-03-21)
The Glorious Glasgow Haskell Compilation System, version 9.14.1
```

`nix flake check --all-systems` 通过。注意它只验证求值；真正的保证是上面这条
版本输出——**采集前必须确认 rustc 是 1.95.x**，否则 bevy 那一列会被静默污染。

完整重采（rust + hs）的命令：

```bash
nix develop --command bash -c '
  ./scripts/build.sh all   # Rust 需要网络取 crate；HS 用 OLMECS_SRC=../olmecs
  ./scripts/run.sh all     # CPU=6 RUNS=5，可覆盖
'
```

两个环境注意点：

- `~/.cache/nix` 不可写时，设 `XDG_CACHE_HOME=$PWD/.nix-cache`。
- 在 nix shell 之外构建 Rust 时，把 `CARGO_HOME` 指向工作区内目录（如
  `.cargo-home`，已被 gitignore）；`nix develop` 里不需要手动设。
