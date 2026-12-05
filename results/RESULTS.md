# Results

2026-12-05。10 个实现（9 个框架 + 一个裸 `Vec` 基线），22 个场景（不含并行），
`results/table.txt` 共 **171 个数据行**（加表头 172 行）。

单位是 **ns / 每个实际被访问的实体**，越低越好。`update_ns` 是查询耗时，
`build_ns` 是建世界耗时，分开报告——一个框架可以在一项上快、在另一项上慢。

**工具链由 flake 固定：`nix develop` 提供 rustc 1.95.0
（`oxalica/rust-overlay`）与 GHC 9.14.1。**
工具链是硬约束，不是可以忽略的细节——见 §0.1。

> **这一版换了 olmecs 的采集口径，而且是全线换。** 2026-12-04 起，olmecs 的
> **所有**对比行（`sparse-*`、`shapes-*`、`random-access`、`lifecycle`、
> `many-archetypes`、`scale-*`）都走标准游戏 API：`newWorld` / `spawn` /
> `insertC` / `cmap` / `getC` / `despawn`。此前只有三条迁了；`sparse-*`、
> `shapes-*`、`many-archetypes`、`scale-*` 仍在调 `Olmecs.SimdLanes` /
> `Olmecs.BroadPhase` 这些**引擎内核**，测的是用户不会写的层。因此这几行的
> olmecs 数字整体变慢，**与旧版不可比**，详见 §0.2b。Rust 六列 + baseline
> 仍是同一套源码、同一个 rustc 1.95.0 的历史采集，未重跑；olmecs 与 apecs
> 两列是 2026-12-05 新采（load 0.21 → 1.47）。

> **apecs 这一列改成调优后的 cache 存储。** 旧的 `Map` 列测的是 apecs 的默认
> 配置，125–455 ns/entity，不能当作它的性能水平。现在按场景组件数选择
> `UCache`/`SCache` 的容量（§0.6），bulk 行降到 7–10 ns，`random-access`
> 降到 1.912（本表第一）。这不是换了 workload：组件、实体数、查询和 checksum
> 都没变，只是把存储从 `IntMap` 换成 apecs 自带的 cache。`Map` 列不再保留，
> 所以 apecs 的旧数字与这一版不可比。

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

### 0.4 两个 checksum 与一个分母问题（已修）

**`random-access` 的 legion / flecs checksum 恒为 0.0**：两者把 `OnlyPos` 初始化
为 `(0.0, 0.0)` 再求和 `p.0`。数值本身「正确」，但 0.0 无法区分「跑了并读到零」
与「被优化掉了」——而 checksum 的唯一目的就是这个。改为 `(i as f32, 0.0)` 后两者
都是 `2199023255552`。

**`many-archetypes` 的 baseline 分母不同**：旧 baseline 用 8 个各 8000 元素的缓冲、
`visited = 64000`；框架是 8000 实体、`visited = 8000`。用
`update_ns / ns_per_visited` 反推可以验证前者得 64006、后者得 8000。**两个不同的
单位放在同一行比较。** 改为 8 个各 1000 元素后，所有行反推值都是 7999–8001。

**`parse_hs` 曾把 olmecs 的 checksum 硬编码为 0**：现在把真实值取出来——
`shapes-*` 取 `after 2000: 2000` 读回值、`random-access` 取 `checksum 4999950000`、
`many-archetypes` 取 `checksum: pos[0] = 2002.0`（该行在计时行**之后**打印，
所以改在 awk 的 `END` 块输出）。`scale-*` 本来就不打印 checksum，
用 warm-up 断言代替，标 `warmup` 而不是编造一个 0。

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

结果：bulk 行从 125–455 ns 降到 **7–10 ns**，`random-access` 从 124.9 降到
**1.912**（比 olmecs 的 10.165 快 5.3 倍），`lifecycle` 31.51（olmecs 现在 26.17，更快）。
它仍然是 `sparse-*` / `shapes-*` 里最慢的之一（比 hecs 慢 2.9–10 倍），
但已经不再是「比所有框架慢一个数量级」的那一列。

`scale-*` 仍只到 1 M。原因不是库的上限，而是容量在类型里：4 M 以上的 cache 每个
组件要分配 4 M 个 tag 和组件槽，超过本套件愿意为一行付出的内存/构建时间。4 M–64 M
是真实的 `n/a`，不是没测。

`hs/apecs/ScaleBench.hs` 里写明了截断点，`run.sh` 用真实的 `n/a` 补齐 4 M–64 M，
而不是借用小尺寸的数字外推。

---

## 1. 十四个基础场景

| 场景 | baseline | **olmecs** | hecs | bevy_ecs | shipyard | legion | flecs | specs | apecs |
|---|---|---|---|---|---|---|---|---|---|
| `sparse-1` | 0.147 | 1.079 | **0.656** | 3.673 | 1.337 | 1.484 | 8.754 | 96.030 | 9.308 |
| `sparse-10` | 0.129 | 0.997 | **0.477** | 1.201 | 1.108 | 0.574 | 1.021 | 12.642 | 7.433 |
| `sparse-50` | 0.155 | 0.986 | 0.541 | 1.024 | 1.044 | 0.547 | **0.332** | 4.608 | 8.101 |
| `sparse-90` | 0.155 | 0.984 | 0.515 | 0.997 | 1.056 | 0.535 | **0.264** | 3.706 | 8.189 |
| `sparse-100` | 0.155 | 0.919 | 0.506 | 0.995 | 1.016 | 0.533 | **0.254** | 3.585 | 8.008 |
| `shapes-f32x2` | 0.821 | 0.929 | **0.482** | 1.197 | 1.089 | 0.582 | 1.030 | 12.597 | 6.754 |
| `shapes-f32x4` | 1.719 | 1.735 | **1.031** | 2.189 | 1.167 | 1.265 | 1.918 | 12.527 | 8.410 |
| `shapes-f32x8` | 3.680 | 3.320 | **1.275** | 1.880 | 1.442 | 2.398 | 2.966 | 12.434 | 10.266 |
| `three-components` | 0.163 | 1.285 | **0.764** | 1.332 | 2.602 | 1.027 | 1.544 | 12.785 | 8.269 |
| `multi-query` | 0.187 | 0.730 | **0.541** | 1.002 | 1.158 | 0.969 | 0.281 | 2.567 | 6.169 |
| `structural` | — | 19.145 | 47.019 | 87.791 | 33.070 | 148.932 | 206.521 | 3.783 | — |
| `random-access` | 0.678 | 10.165 | 16.240 | 11.071 | 36.244 | 14.936 | 64.304 | — | **1.912** |
| `lifecycle` | 0.066 | 26.17 | 29.410 | 61.033 | 56.658 | **26.377** | 664.296 | 38.369 | 31.51 |
| `many-archetypes` | 0.367 | **0.625** | 0.261 | 0.600 | **0.226** | 0.711 | — | 2.433 | 4.225 |

**调优后的 apecs 拿走了 `random-access` 第一**（1.912，olmecs 10.165、bevy 11.071、
hecs 16.240）。olmecs 现在只剩 `lifecycle` 第一（26.17 对 legion 26.38，0.8% 在
噪声里）；`sparse-*`/`shapes-*` 归 hecs 与 flecs，`many-archetypes` 归 shipyard。
其余各项的差距已经比口径刚改时小得多：

- **`sparse-*` 仍输给 hecs**（0.51–0.66 对 0.92–1.08，慢 1.4–2.1 倍）。同一 workload
  的内核层是 0.25–0.36，但那是 `SimdLanes` 的数字；标准 API 的 `cmap` 逐个读写类型化
  组件。§0.2c/§0.2d 的内部优化已经把这条从 2.6 压到 0.92–1.07。
- **`shapes-*` 输给 hecs**（0.929/1.735/3.320 对 0.482/1.031/1.275，慢 1.9/1.7/2.6 倍），
  成本随宽度近似线性上升——这是标量循环的签名，不是 SIMD。`f32x8` 只赢 specs。
- **`three-components` 第 3**（1.285；hecs 0.764、legion 1.027、bevy 1.332 更快，
  flecs 1.544、shipyard 2.60、apecs 8.30、specs 12.78 更慢）。三组件 query 在
  olmecs 走通用 group 层，本轮接上 prepared reader 和对齐缓存后从 ~7 ns 降到 1.28；
  fused 两组件仍是 0.92–1.08，这就是专用循环与通用 group 的差距。
- **`multi-query` 第 3**（0.730；flecs 0.281、hecs 0.541 更快，legion 0.969、
  bevy 1.002、shipyard 1.158、specs 2.567、apecs 6.169 更慢）。四查询一帧，
  每次查询都从用户 API 重建；olmecs 的每个 `cmap` 只做一次对齐判定（有缓存），
  所以多查询场景反而比单查询的每条更接近 hecs。
- **`structural` 第 2**（19.15；specs 3.78 更快，shipyard 33.07、hecs 47.02、
  bevy 87.79、legion 148.93、flecs 206.52 更慢；baseline/apecs 因 API 缺失为
  `n/a`）。这条只做 add/remove，不含 spawn/despawn；olmecs 的稀疏集 insert/
  delete 比 archetype 引擎的换表便宜，但比 specs 的 `Vec<Option<T>>` 赋值贵。
- **`lifecycle` 第 1**（26.17；legion 26.38 只差 0.8%，hecs 29.41、apecs 31.51、
  specs 38.37 更慢）。这条走完整 `spawn`/`despawn`：分配器发号与归还、`despawn`
  遍历世界里每一个 store。本轮把 free-flag 数组的扩容挪到「申请新号段」时，
  不再每次发号都读一次 flags IORef，生命周期从 ~29 降到 26.2。
- **`many-archetypes` 第 4**（0.625；shipyard 0.23、hecs 0.26、bevy 0.60 更快，
  legion 0.71、apecs 4.23 更慢）。olmecs 的 `Position` 只有一个稠密数组，没有
  8 个 archetype 要走；0.625 是单组件 `cmap` 的逐实体成本，不是 broad-phase 成本。
- **apecs 现在是调优后的 cache 存储**：`random-access` 第一，bulk 行 7–10 ns，
  `lifecycle` 31.51，比 olmecs 慢。它不再是一列不可讨论的下界；§0.6 说明了容量怎么定。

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
| `sparse-1` | 9.247 | **0.656** | 1.079 |
| `sparse-10` | 2.361 | **0.477** | 0.997 |
| `sparse-50` | 1.891 | **0.541** | 0.986 |
| `sparse-90` | 1.751 | **0.515** | 0.984 |
| `sparse-100` | 1.726 | **0.506** | 0.919 |
| `shapes-f32x2` | 2.425 | **0.482** | 0.929 |
| `shapes-f32x4` | 2.682 | **1.031** | 1.735 |
| `shapes-f32x8` | 3.868 | **1.275** | 3.320 |
| `three-components` | 2.375 | **0.764** | 1.285 |
| `multi-query` | 1.872 | **0.541** | 0.730 |
| `structural` | 962.6 | 47.019 | **19.145** |
| `random-access` | 23.561 | 16.240 | **10.165** |
| `lifecycle` | 841.5 | **29.410** | 26.17 |
| `many-archetypes` | 1.693 | **0.261** | 0.625 |
| `scale-1K … 1M` | 1.637–3.185 | 0.499–0.545 | 0.928–0.949 |

Why the `structural` and `lifecycle` rows are so far out: fennecs' per-entity
`Spawn().Add(...)` / `Add` / `Remove` path costs about **1 µs per entity** in
this driver, against ~20–50 ns for the archetype engines. Its own README
benchmark uses the batch `EntityTemplate` path for creation, which is a
different operation; this table measures the per-entity API every framework
uses. The build column in `results/table.txt` shows the same ~1 µs/entity.

The scale sweep stops at 1 M because 4 M would be ~4 s per build and ~100 MB
in this per-entity path; 64 M would be about a minute and several GB. The four
larger rows are `n/a` as a **driver hard cap**, not a library limit; that is
recorded in `SCENARIOS.md`.

### 命中率：olmecs 几乎没有查询建立成本

| | 1% | 10% | 50% | 90% | 100% | 摆幅 |
|---|---|---|---|---|---|---|
| **olmecs** | 1.079 | 0.997 | 0.986 | 0.984 | 0.919 | **1.17x** |
| apecs | 9.308 | 7.433 | 8.101 | 8.189 | 8.008 | **1.25x** |
| hecs | 0.656 | 0.477 | 0.541 | 0.515 | 0.506 | 1.30x |
| shipyard | 1.337 | 1.108 | 1.044 | 1.056 | 1.016 | 1.32x |
| bevy_ecs | 3.673 | 1.201 | 1.024 | 0.997 | 0.995 | 3.69x |
| legion | 1.484 | 0.574 | 0.547 | 0.535 | 0.533 | 2.78x |
| flecs | 8.754 | 1.021 | 0.332 | 0.264 | 0.254 | **34.5x** |
| specs | 96.030 | 12.642 | 4.608 | 3.706 | 3.585 | **26.8x** |

olmecs 的 1.17x 摆幅同样说明它的每次查询固定开销基本为零——变慢不是因为
查询建立，而是因为每访问一个实体要读写类型化组件（约 1.0 ns）。flecs / specs 1% 命中率的数字（8.8 / 96.0）几乎全是
查询建立与调度器开销——34.5 倍摆幅就是 archetype ECS 的签名。

### 组件宽度：标准 API 是逐字段标量，成本随宽度上升

| olmecs 游戏 API | 实测 | 相对 f32x2 | hecs | 相对 hecs |
|---|---|---|---|---|
| `f32x2` | 0.929 | 1.00x | 0.482 | 1.9x 慢 |
| `f32x4` | 1.735 | 1.87x | 1.031 | 1.7x 慢 |
| `f32x8` | 3.320 | 3.57x | 1.275 | 2.6x 慢 |

字段数翻倍时成本约翻 2 倍，与「每个 float 一次读、一次写」的标量模型一致；
这不是 SIMD 的宽度成本，因为标准 API 的 `cmap` 根本没有发 `addps`。旧表里
0.127 / 0.249 / 0.686 是 `SimdLanes.joinSimdN` 的数字——引擎内核，不是游戏 API。

---
## 2. 规模扩展：1 K → 64 M

| 实体数 | baseline | **olmecs** | hecs | bevy_ecs | shipyard | legion | flecs | specs | apecs |
|---|---|---|---|---|---|---|---|---|---|
| 1 000 | 0.129 | 0.928 | **0.499** | 1.033 | 4.878 | 0.451 | 1.973 | 21.798 | 8.792 |
| 10 000 | 0.146 | 0.949 | **0.537** | 0.554 | 4.807 | 0.304 | 0.409 | 4.628 | 8.022 |
| 100 000 | 0.194 | 0.948 | 0.547 | 0.507 | 4.862 | 0.303 | **0.260** | 2.815 | 8.046 |
| 1 000 000 | 0.191 | 0.949 | 0.545 | 0.497 | 4.857 | 0.295 | **0.233** | 2.616 | 8.111 |
| 4 000 000 | 0.254 | 1.021 | 0.592 | 0.574 | 4.903 | 0.384 | **0.317** | 2.640 | — |
| 16 000 000 | 0.555 | 1.041 | 0.882 | 0.881 | 4.970 | 0.645 | 0.689 | 2.780 | — |
| 32 000 000 | 0.677 | 1.042 | 0.767 | 0.931 | 6.248 | 0.673 | 0.735 | — | — |
| 64 000 000 | **0.644** | 1.055 | 0.924 | 0.938 | 5.099 | **0.669** | — | — | — |

**olmecs 名次（只算 ECS 框架）：1 K 第 3、10 K–32 M 第 5、64 M 第 4。**
0.928–1.055 ns/entity，比 hecs（0.50–0.92）慢 1.1–1.9 倍；大尺寸上差距收到 1.1 倍。

apecs 在这一节只走到 1 M（§0.6）：8.79 → 8.11 ns/entity，也几乎是平的
（每段 0.90–1.06x）。这是 cache 的正常形状：容量按实体数取，每次读写是 tag 检查
加数组索引，`IntMap` 的 log n 已经不在热路径上。4 M 以上是 `n/a`，原因是容量写在
类型里、4 M+ 的 cache 分配超出本套件愿意付出的内存，不是没测。

曲线几乎完全平坦：1 K → 64 M 只漂移 **1.14x**，而 hecs 漂移 1.9x、baseline 5.0x。
原因是它每个实体固定花 ~1.0 ns 在类型化组件读写上，工作集离开缓存后内存延迟被
计算掩盖。**平坦不等于快**：它只是说明 per-entity 成本不随工作集变化，并没有让 olmecs 在 16 M 以上更接近 baseline（hecs 仍更近）。

### 各段增速

| impl | 1K→10K | 10K→100K | 100K→1M | 1M→4M | 4M→16M | 16M→32M | 32M→64M |
|---|---|---|---|---|---|---|---|
| baseline | 1.14x | 1.32x | 0.99x | 1.33x | 2.18x | 1.22x | 0.95x |
| olmecs | 1.02x | 1.00x | 1.00x | 1.08x | 1.02x | 1.00x | 1.01x |
| apecs | 0.86x | 0.98x | 1.02x | — | — | — | — |
| hecs | 1.08x | 1.02x | 1.00x | 1.09x | 1.49x | 0.87x | 1.21x |
| bevy_ecs | 0.54x | 0.92x | 0.98x | 1.16x | 1.53x | 1.06x | 1.01x |
| shipyard | 0.99x | 1.01x | 1.00x | 1.01x | 1.01x | 1.26x | 0.82x |
| legion | 0.67x | 1.00x | 0.97x | 1.30x | 1.68x | 1.04x | 0.99x |
| flecs | 0.21x | 0.64x | 0.90x | 1.36x | 2.17x | 1.07x | — |
| specs | 0.21x | 0.61x | 0.93x | 1.01x | 1.05x | — | — |

### 4 M 那道坎是 baseline/hecs 的台阶，olmecs 没有

| baseline | 1 M | 4 M | 16 M | 32 M | 64 M |
|---|---|---|---|---|---|
| ns/entity | 0.191 | 0.254 | 0.555 | 0.677 | 0.644 |
| 每步增长 | — | 1.33x | 2.18x | 1.22x | 0.95x |

baseline（裸 `Vec`，无实体层）在 1 M → 4 M 之间工作集离开 L3，4 M → 16 M 再跳
2.18x；hecs 也在 4 M→16 M 涨 1.49x。这正是「内存受限」的形状。olmecs 这条曲线
没有这个台阶，因为它在每个实体上先付了 ~1.0 ns 的指令成本，内存延迟不是瓶颈。
**不要把它读成「olmecs 的缓存行为更好」**：同一条曲线在 1 K 就已经是这个高度。

总漂移（以 1 K 为 1.0）：olmecs **1.11x**、hecs 1.9x、baseline 5.0x。注意 `<1.0x`
的几项不是「大世界更快」，而是小尺寸被固定成本主导。**不要拿 1 K 做归一化基线**。

---

## 3. 并行：`cmapPar` 存在，但不进这张表

`Olmecs` 的核心 API 现在有 `cmapPar` / `cmapParWith`（`Olmecs.System`），把
`c -> c` 和两组件 join 的 fused loop 切成连续区间，交给 RTS capabilities。
本表仍然是**单核**协议（`taskset -c 6`），并行与它不是同一个测量口径，所以
22 个场景里没有 `parallel-*` 行；并行 scaling 单独放在 §9。

此前那张平行表测的是 `Olmecs.SimdLanes` 的裸 `ArchN` 分块循环——引擎层，
不是核心 API，那批数据和 bench 已删除。现在的 `cmapPar` 走的是标准
`newWorld`/`spawn`/`cmap` 同一条 fused path，只是按区间切分。

## 4. 哪些场景反转了排序

| 场景 | 谁好 | 谁差 |
|---|---|---|
| `sparse-1` | hecs 0.656 | specs 96.030（差 146 倍） |
| `sparse-100` | flecs 0.254 | specs 3.585；olmecs 0.919 只赢 specs |
| `shapes-f32x2` | hecs 0.482 | specs 12.597；olmecs 0.929 |
| `shapes-f32x4` | hecs 1.031 | specs 12.527；olmecs 1.735 |
| `shapes-f32x8` | hecs 1.275 | specs 12.434；olmecs 3.320 |
| `three-components` | hecs 0.764 | specs 12.785；olmecs 1.285 |
| `multi-query` | flecs 0.281 | specs 2.567；olmecs 0.730 |
| `structural` | **specs 3.783** | flecs 206.521；olmecs 19.145 |
| `random-access` | **apecs 1.912** | olmecs 10.165；flecs 64.304、shipyard 36.244 |
| `lifecycle` | **olmecs 26.17** / legion 26.377 | **flecs 664.296**，比次差的 shipyard(56.658) 差 11.7 倍 |
| `many-archetypes` | shipyard 0.226 / hecs 0.261 | specs 2.433；olmecs 0.625 |

- **olmecs 只剩 `lifecycle` 一个第一（0.8% 在噪声里）。** `random-access` 被调优后的 apecs 拿走（1.912
  对 10.165）；其余 bulk 场景它比 hecs 慢 1.4–2.6 倍，`shapes-f32x8` 只赢 specs。
  这不是 bench 的选择问题，是标准 API 的逐实体成本。
- **shipyard 是双面性最强的。** `many-archetypes` 第一（0.226），`random-access`
  倒数第二（36.244，比 hecs 慢 2.2 倍、比 bevy 慢 3.3 倍）。
- **bevy 的 `shapes-f32x8` 比 `f32x4` 更快**（1.880 vs 2.189）——见 §0.3，
  这是可复现的布局效应，也是唯一在多列中「加宽反而变快」的框架。
- **legion 的 `lifecycle` 是第二（26.377）**，在 64 M 也是 0.669，远快于 olmecs 的
  1.035；但 `shapes-f32x8` 是第三（2.398，比 hecs 慢 88%）。
- **specs 在 `sparse-1` 与 `many-archetypes` 上被甩开一个数量级**，但 `lifecycle`
  第四（38.369），比 bevy 与 shipyard 都快。
- **apecs 现在可以进排序讨论。** `random-access` 第一（1.912），`lifecycle` 第四
  （31.51），bulk 行 7–10 ns。它仍比 hecs 慢 2.9–10 倍，但不再是「比所有框架慢
  一个数量级」的那一列；§0.6 说明了容量怎么定。

只跑一个 `pos_vel` 会把上面每一条都藏掉。

---

## 5. 三处不是同类比较

**`baseline` 不是 ECS。** 它是裸 `Vec` 循环，显示「算术本身要多少钱」。赢它没有
标准游戏 API 相对 baseline：`sparse-*` 慢
6.1–7.3 倍、`shapes-*` 慢 0.90–1.12 倍（`f32x8` 已经快过裸 `Vec`）、
`many-archetypes` 慢 1.7 倍、`4 M` 慢 4.1 倍、`random-access` 慢 15.1 倍、
`lifecycle` **慢 443 倍**（baseline 根本没有实体句柄）。

**布局没有固定。** Rust baseline 把每个泳道放各自数组（`pos[l * WORLD + i]`）；
olmecs 把组件的 float 相邻存放（`pos[i*2]`、`pos[i*2+1]`）。交错布局是 SIMD
内核一次 `addps` 覆盖整个组件的前提，但标准 API 的 `cmap` 是标量循环，用不到它。
所以本表 olmecs 的 `shapes-*` 数字既不是「交错布局的代价」也不是「向量化的
收益」，就是逐字段读写的成本。内核层（`SimdLanes`）在同一布局上能到 0.13–0.69，
但那不在这一列。

**apecs 用的是调优后的 cache，不是默认 `Map`。** `Cache`/`SCache`/`UCache`
是 apecs 的另一套存储，容量在类型里。本表按场景的组件数量选容量（§0.6），
并逐场景选择 unboxed/storable cache——这是 apecs 自己的 benchmark 也单列的
调优轴，不是给它换了一个更简单的 workload。所以 apecs 的 7–10 ns 是**调优后**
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

- **olmecs 只剩 `lifecycle` 一个第一**（26.17 对 legion 26.377，0.8% 在噪声里）。`random-access` 被调优后的 apecs
  拿走（1.912 对 10.165），`many-archetypes` 第 4，其余 bulk
  场景排在 hecs/bevy/shipyard/legion 之后。这是标准游戏 API 的数字。
- **`structural` 第 2**（19.15；specs 3.78 更快，shipyard 33.07、hecs 47.02、
  bevy 87.79、legion 148.93、flecs 206.52 更慢）。只做 add/remove，olmecs
  的稀疏集 insert/delete 比 archetype 换表便宜。
- **olmecs 的查询建立成本基本为零**：`sparse-*` 摆幅 1.17x，对照 flecs 34.5x、
  specs 26.8x。
- **olmecs 的规模曲线几乎完全平坦**（1 K–64 M 漂移 1.14x），高度是 0.928–1.055
  ns/entity，**名次 3–5**。平坦不等于快。
- **flecs 的固定成本/命中成本权衡**：`sparse-1` 8.754 → `sparse-100` 0.254
  （34.5 倍），建世界 16.6 倍于 hecs；但 `lifecycle` 664.3 是末位。
- **4 M 台阶属于 baseline/hecs，不属于 olmecs**：baseline 1.33x 后 2.18/1.22/0.95，
  hecs 4M→16M 涨 1.49x；olmecs 每个区间都在 ±8% 内（1.00–1.08x）。
- **olmecs 的 SIMD/archetype 引擎不在本表**：它们不通过 `Olmecs` 顶层导出，
  对应 bench 已从 olmecs 仓库删除，所有 benchmark 代码现在都在 `../ecs-benchmark`。
  旧 README 里的 0.13–0.69 不能引用。
- **排序会反转**：shipyard 赢 `many-archetypes`、legion 赢 `lifecycle`、
  bevy 的 `f32x8` 快过 `f32x4`。

不要用：

- **任何非 rustc 1.95.x 构建的 bevy 数字**（§0.1，会低估 2–3 倍且不报错）。
- **把本表任何 olmecs 行和旧版对比**（§0.2/§0.2b 口径变了，§0.2c 又做了一次
  内部优化；`sparse-*` 最终是 0.95–1.08，不是 2.6）。

本文 §0.3–0.5 描述的缺陷都已修掉，对应的旧表已删除，不随仓库发布——一份已知有错、
但仍可被误读的数据集，留在仓库里弊大于利。想复现其中的问题，照着 §0.3–0.5 的描述
改代码即可。

---

## 8. 剩余项

已修：§0.3–0.5 全部；§0.1 已定位，并在 flake 与构建脚本两处固定。
2026-12-04 又改了口径（§0.2b）：所有 olmecs 行都走标准游戏 API。

仍待处理，按影响排序：

1. **标准 API 的逐实体成本是 0.99–1.13 ns，比 hecs 慢 1.2–2.0 倍。** 这是当前
   最大的性能缺口，也是唯一值得做的方向：让 `cmap` 的 join 在内核里走向量路径，
   而不是在类型化组件上逐字段读写。改它属于存储/API 设计变更，不能靠改 bench 解决。
2. **`despawn` 随 store 数量线性增长**（1 store 61 ns，7 store 74 ns），`lifecycle`
   因此排第 2；解法是实体位掩码，属于设计变更。
3. **查 `flecs` 的 64 M 段错误**（40 M 与 64 M SIGSEGV，32 M 正常）。它与
   `specs` 的 hibitset 2^24 上限都应写进 README/SCENARIOS.md。
4. **`shapes-f64x2` 与 `dense`** 在 SCENARIOS.md 里定义了但没实现。
5. **legion 在 1.95/1.100 下的 `scale-1M` 反转**（0.459 vs 0.320，新版更快）：
   影响小于 bevy，但说明这个表对工具链敏感的不止一列。
6. **apecs 的 `Map` 列已不再是主列。** 现在的主列是调优后的 cache（§0.6）。
   若还想保留「默认配置」的对照，应把 `Map` 作为第二列并存，而不是替换回去；
   两列的存储引擎不同，必须明确标注，不能混在同一个 apecs 标签下。

---

## 9. 并行（olmecs-only，不在表内）

上表每一行仍是单核、`taskset -c 6`。olmecs 现在有 `cmapPar` / `cmapParWith`，
把 `c -> c` 和两组件 join 的 fused loop 切成连续区间，交给 RTS capabilities；
它和上表不是同一个测量协议，所以单独列在这里，不混进 22 个场景。

12 capabilities、`taskset -c 0-11`、`+RTS -N12`：

| 实体数 | 串行 | `cmapPar` auto | 加速 |
|---|---|---|---|
| 10 K | 0.98 | 0.98（低于阈值，走串行） | 1.0x |
| 100 K | 0.99 | 0.34 | **2.9x** |
| 1 M | 0.99 | 0.19 | **5.1x** |
| 4 M | 1.08 | 0.41 | **2.6x** |

1 M 是 compute-bound 的最好情况；4 M 已经进入内存带宽 bound，加核不再线性。
4 worker 在 1 M 是 ~3.8x，12 worker ~5.1x；4 M 两者都 ~2.6x。默认阈值 32 768
实体、最小 chunk 8 192；显式 `cmapParWith k` 可以强制更小的世界并行。

worker 是**持久**的：第一次调用创建线程，之后每次只付每个 chunk 一次 `MVar`
put/take；调用线程自己也跑一个 chunk，所以 `k` 个 chunk 只用 `k-1` 个 worker
线程加调用 capability。之前每次调用 fork k 个线程，在 100 K（每轮只有 ~50 us
工作）上 fork 成本占 ~15%，1 M 上仍可见；换成持久池后 100 K 从 ~2.4x 到 ~2.9x、
1 M 从 ~4.0x 到 ~5.1x。共享 `Chan` 的池版本实测更差（100 K/12 worker 只有
1.4x），所以是每 worker 一个 `MVar` slot。

前提：`-threaded` + `+RTS -N`；迭代期间不能有其他线程 `insertC`/`deleteC`/
`despawn`；body 必须是纯的（`cmapM` 没有并行版本）。只有两种 fused shape 有
range 快路径；`Entity` 组和双输出组走通用 group loop，仍然并行，但每个实体多
一次 `IORef` 读。实现见 olmecs 的 `Olmecs.System.cmapPar` 与
`../ecs-benchmark/hs/bench/ParallelBench.hs`。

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
