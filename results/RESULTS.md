# Results

2026-12-07 14:00–14:56 一次采集。11 个实现（10 个框架 + 一个裸 `Vec` 基线），
26 个场景（18 个基础场景 + 8 个规模点，不含并行），`results/table.txt` 共
**286 个数据行**（加表头 287 行）。**所有 11 列、26 个场景在同一个窗口里测完**
（load 0.13 → 1.07，见 `results/runs.log`），没有跨窗口拼接。并行
（`results/parallel.txt`，§9）与内存（`results/memory.txt`，§10）各自是独立
协议，但也在同一个下午重采。

单位是 **ns / 每个实际被访问的实体**，越低越好。`update_ns` 是查询耗时，
`build_ns` 是建世界耗时，分开报告——一个框架可以在一项上快、在另一项上慢。
`spawn` / `bulk-spawn` 没有查询阶段，构建时间放在 `update_ns`（见 §0.7）。

**工具链由 flake 固定：`nix develop` 提供 rustc 1.95.0
（`oxalica/rust-overlay`）、GHC 9.14.1、.NET SDK 10.0.404 与 GCC 16.2 + EnTT 4.0。**
工具链是硬约束，不是可以忽略的细节——见 §0.1。

> **2026-12-07：索引穿过表示层，16 个迭代场景的几何平均 2.155 → 1.593。**
> 这一轮只改 olmecs 内部：API、workload、实体数、查询与 checksum 都没变
> （`run.sh` 逐行校验通过），12 个测试套件全过。改动是把 `Flat` 访问器从
> 「接收字节偏移、每个字段再除 4」改成「同时携带 `(bytes/4, bytes)` 两个单位」，
> 并把 `Store` 的热循环改成沿这两个单位走增量，使每次字段访问只剩一条带索引的
> load/store。逐行数字与 A/B 见 §0.2f，统一窗口的结论见 §0.9。
> **这是实现优化，不是口径变化**，与旧表可以直接比较。

> **这一版换了 olmecs 的采集口径，而且是全线换。** 2026-12-04 起，olmecs 的
> **所有**对比行（`sparse-*`、`shapes-*`、`random-access`、`lifecycle`、
> `many-archetypes`、`scale-*`）都走标准游戏 API：`newWorld` / `spawn` /
> `insertC` / `cmap` / `getC` / `despawn`。此前只有三条迁了；`sparse-*`、
> `shapes-*`、`many-archetypes`、`scale-*` 仍在调 `Olmecs.SimdLanes` /
> `Olmecs.BroadPhase` 这些**引擎内核**，测的是用户不会写的层。因此这几行的
> olmecs 数字整体变慢，**与旧版不可比**，详见 §0.2b。本轮（2026-12-06）把
> Rust 六列 + baseline、olmecs、apecs、fennecs 与 EnTT 全部在同一窗口重采
> （load 0.02 → 1.64），没有再混用旧数据。

> **apecs 这一列改成调优后的 cache 存储。** 旧的 `Map` 列测的是 apecs 的默认
> 配置，125–455 ns/entity，不能当作它的性能水平。现在按场景组件数选择
> `UCache`/`SCache` 的容量（§0.6），bulk 行降到 6.8–9.6 ns，`random-access`
> 降到 1.767（本表第一），`random-write` 4.405、`spawn` 26.078 也是第一。这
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

**结论必须重写**：olmecs 在这个口径下不再是 9/11 第一。11 个基础场景里当时只有
`random-access` 仍是第一（10.68，bevy 11.07、hecs 16.24），其余都被 hecs / bevy /
shipyard / legion 超过；2026-12-06 重采后 apecs 的调优 cache 连这一条也拿走了
（1.767，olmecs 10.577 第三，见 §1）。这是标准 API 的真实成本，不是测量错误。

**这些数字随后又被 §0.2c 的内部优化降低了约 40%**；本节表里记的是口径刚改完时
的值，最终值看 §1（2026-12-06 整表重采）。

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
2.3–3.3 倍；`many-archetypes` 从第 5 升到第 4。§1 及以下的表是 2026-12-06 整表
重采的值，与本节的这一版同量级，但不再逐位相同。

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

### 0.2f 索引穿过表示层：每个字段一条带索引的 load（2026-12-07 第七次）

§0.2c 把 `Flat` 访问器里的有符号除法换成了移位，join 从 2.6 降到 1.5
ns/visited。但每个字段仍然要做一次 `(i * stride + fieldOff) >> 2`：访问器拿到的
是一个字节偏移，再自己换算成 primop 要的单位。实测生成代码后这一点很刺眼——两
组件、每组件两个 float 的 join，每个实体约 26 条指令，其中大半是地址算术，真正
的内存操作只有 4 条 load 加 4 条 store；手写的四路展开只是把这段算术复制四份。

GHC 的 native code generator 不做 strength reduction，也不把
`(i * 8 + 4) >> 2` 化简成 `i * 2 + 1`。这一轮把「已经除过的那一份」直接传进表示
层：

```haskell
flatReadIx  :: MutableByteArray# RealWorld -> Int# -> Int# -> IO (f p)
--                                     bytes/4      bytes
flatWriteIx :: MutableByteArray# RealWorld -> Int# -> Int# -> f p -> IO ()
```

- `Float` 叶子直接把 `bytes/4` 交给 `readFloatOffAddr#` / `writeFloatOffAddr#`；
  `Int` / `Word` / `Double` / `Bool` 叶子用 `bytes >> 3`。后者每个字段付一条移位，
  但纯 float 组件完全不碰这条路径。
- product 实例把编译期常量的字段偏移同时加到两个单位上（`off/4` 在编译期折掉），
  所以嵌套记录的正确性规则一个字没变。
- `Store` 的 `mapInPlace`/`mapInPlaceRange`/`forEachJoin`/`joinAlignedRange`/
  `foldComponents`/`forEach`/`mapInPlaceWithEntityRange` 改成携带两个增量计数器：
  每行按 stride 递增，不再按行做乘法，也不再按字段做移位。
- group 层的 prepared reader/writer 用 `readFlatDense`/`writeFlatDense`。那里每行
  是一次纯函数调用，两个独立的乘法比「一个乘法 + 一条依赖它的移位」更快；这一
  点也是实测的：换回单单位版本，`three-components` 从 0.780 回到 1.019，而
  `structural` 不受影响。单实体路径（`getC`/`insertC`/`deleteC`）继续用
  `readFlat`/`writeFlat` 的单单位形式，因为那里一次调用只算一次。

下表「改前」是 2026-12-06 窗口的 olmecs 列（同机、同协议、`taskset -c 6`、
`RUNS=5` 取最好）；「改后」是 2026-12-07 窗口（load 0.36 → 0.79）。逐实体 IORef
路径另有同窗口 A/B（保存旧二进制、新旧交替跑），结论是差异在噪声内：

| 行 | 改前 | 改后 | 倍数 |
|---|---|---|---|
| `sparse-1` | 1.083 | 0.672 | 1.61x |
| `sparse-10` | 1.001 | 0.574 | 1.74x |
| `sparse-50` | 0.972 | 0.558 | 1.74x |
| `sparse-90` | 0.911 | 0.556 | 1.64x |
| `sparse-100` | 0.911 | 0.555 | 1.64x |
| `shapes-f32x2` | 0.903 | 0.687 | 1.31x |
| `shapes-f32x4` | 1.724 | 1.243 | 1.39x |
| `shapes-f32x8` | 3.315 | 2.593 | 1.28x |
| `three-components` | 1.267 | 0.780 | 1.62x |
| `multi-query` | 0.720 | 0.612 | 1.18x |
| `fragmentation` | 0.970 | 0.517 | 1.88x |
| `many-archetypes` | 0.618 | 0.453 | 1.36x |
| `scale-1000…64M` | 0.985–1.067 | 0.654–0.797 | ~1.4x |

`structural`（19.201 → 19.965）、`random-write`（16.073 → 16.339）、
`random-access`（10.600 → 10.718）、`lifecycle`（26.830 → 27.040）、`spawn`
（58.193 → 59.133）是逐实体 IORef/分配路径，不走这些循环，变化在窗口噪声内。
**16 个迭代场景的几何平均从 2.155 降到 1.593**（hecs 1.571，差 1.4%），
`spawn`/`bulk-spawn` 照旧不进几何平均。这个 1.593 来自 §0.9 的统一窗口；
上表「改后」那一列是第一次局部窗口（当时算出的几何平均是 1.583），两者相差的
0.6% 是窗口状态，不是代码。`bulk-spawn` 是这一轮新增的批量构造（`spawnMany`），
之前是 `n/a:api`。

验证：`sparse`、`component`、`flat`、`group`、`world`、`archetype`、`simd`、
`soa`、`simdarch`、`simdlanes`、`broadphase`、`reactive` 十二个测试套件全部通过；
`flat` 的混合 `Float`/`Int`/`Bool` 往返测试正好覆盖两个单位的分支。

**没有改的东西**：没有用 `-fllvm`，没有改测量协议，没有改 workload，也没有为某
一个场景加专用 API。同一个循环在 `cmap` 里更快，对所有用户代码生效。

### 0.3 `shapes-f32x8` 有三列其实在跑 `f32x4`

`bevy` / `shipyard` / `specs` 的 `run_shape` 只对 `"f32x2"` 单独处理，`_ =>` 分支
构建并查询 4 lane 组件。旧表里 bevy 的 `f32x4` 与 `f32x8` 是同一个数就是证据。

已为三者补上真正的 `P8`/`V8`（`f32` + 七元组）与 8 lane 查询路径。修复后的比值
`f32x8 / f32x4`：

| | baseline | olmecs | hecs | bevy_ecs | shipyard | legion | flecs | specs |
|---|---|---|---|---|---|---|---|---|
| 比值 | 2.14 | 2.14 | 1.22 | **0.86** | 1.26 | 1.96 | 1.53 | 1.01 |

bevy 的 0.88 是**多组重复测量均可复现**的真实现象，不是噪声：32 字节组件的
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

表里 21 个 `n/a` 单元格全部带原因（`api` 10、`config` 4、`not-measured` 4、
`crash` 3；标签由 `scripts/run.sh` 写，格式见 §0.7）。其中四个落在本轮新增的
32 M / 64 M 点上或库能力上：

| 缺口 | 行 | 实测原因 |
|---|---|---|
| `specs` 缺 32 M / 64 M | 2 行 `n/a:crash(rc=101)` | **库上限**：hibitset 2^24 实体位集。16 777 216 通过，16 777 217 即 panic（`index out of bounds: the len is 4096 but the index is 4096`），Rust 进程以 101 退出，所以记成 crash 而不是 api |
| `flecs` 缺 64 M | 1 行 `n/a:crash(rc=139)` | **崩溃**：64 M 即 SIGSEGV；32 M 正常。原因未诊断 |
| `flecs` 缺 `many-archetypes` | 1 行 `n/a:api` | 库限制：flecs 0.1.5 无法表达单组件 filter |
| `specs` 缺 `random-access` | 1 行 `n/a:api` | 库限制：公开 API 无按 id 取组件 |

前两项是新增 32 M/64 M 点后才暴露的。**不能和真正的 API 限制混在一起**：
`specs` 的 32/64 M 不是「没做」，是**做不了**（它先撞库上限，再以 panic 退出）；
`flecs` 的 64 M 是**做崩了**，退出码 139 与 panic 的 101 分开记录。

另外两处 `n/a` 不在上表：`apecs` 的 4 M–64 M 是 `n/a:config`（cache 容量写在类型
里，本套件不为 4 M+ 分配，见 §0.6），`fennecs` 的 4 M–64 M 是
`n/a:not-measured`（驱动的时间/内存上限，见 C# 一节）。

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

结果：bulk 行从 125–455 ns 降到 **6.7–9.3 ns**，`random-access` 从 124.9 降到
**1.767**（比 olmecs 的 10.577 快 6.0 倍），`random-write` 4.405（比 hecs 的
14.544 快 3.3 倍），`lifecycle` 28.240（olmecs 26.950，仍更快）。它仍然是
`sparse-*` / `shapes-*` 里最慢的之一（比 hecs 慢 8–15 倍），但已经不再是「比所有
框架慢一个数量级」的那一列。

`scale-*` 仍只到 1 M。原因不是库的上限，而是容量在类型里：4 M 以上的 cache 每个
组件要分配 4 M 个 tag 和组件槽，超过本套件愿意为一行付出的内存/构建时间。4 M–64 M
是真实的 `n/a:config`（§0.5），不是没测。

`hs/apecs/ScaleBench.hs` 里写明了截断点，`run.sh` 用真实的 `n/a` 补齐 4 M–64 M，
而不是借用小尺寸的数字外推。

---

### 0.7 本轮新增：四条场景、EnTT 一列（2026-12-06）

表从 22 个场景扩到 26 个（18 个基础场景 + 8 个规模点），实现从 10 个增到
11 个：fennecs 之后加入 **EnTT 4.0（C++）**。四条新场景的完整定义与每个 `n/a`
的原因在 `SCENARIOS.md` §10–§13；这里只记四类会直接影响读表的约定。

**`spawn` / `bulk-spawn` 是构建场景。** 它们没有查询阶段，所以构建时间放在
`update_ns` 列（与 `lifecycle` 相同），`ns/visited` 是每个实体的构建成本。两者
**不进入** overview 的几何平均——把“造实体”和“跑查询”平均成一个数没有意义。
`bulk-spawn` 只收真正的批量 API：olmecs `spawnMany`、hecs `spawn_batch`、bevy `spawn_batch`、
shipyard `bulk_add_entity`、legion `extend`、EnTT `create(range)+insert`、
fennecs `EntityTemplate.Spawn(n)`。specs 只能批量发实体号、组件仍逐实体插入，
所以这一格是 `n/a:api`，不是换一个 workload。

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

**`n/a` 一律带原因，四类不能互换。** `n/a:api`（库表达不了这个场景）、
`n/a:config`（本套件不跑这个配置）、`n/a:not-measured`（能跑但有意不跑）、
`n/a:crash(rc=N)`（二进制非零退出，见 `results/errors.log`）。本表 21 个 `n/a`
的分布是：`api` 10 个——rust baseline 的 `structural`/`spawn`/`bulk-spawn`、
specs 的 `bulk-spawn`/`random-write`/`random-access`、flecs 的
`bulk-spawn`/`many-archetypes`、apecs 的 `bulk-spawn`/`structural`；
`config` 4 个——apecs 的 4 M–64 M；`not-measured` 4 个——fennecs 的 4 M–64 M；
`crash` 3 个——specs 的 32 M/64 M（rc=101）与 flecs 的 64 M（rc=139）。崩溃不再
伪装成「库不支持」，这正是 `best_of` 把退出码写进尾行的原因。

`fragmentation` 测的是**每帧拿一次 query** 的自然路径；hecs 的 `PreparedQuery`
与 bevy 的 `QueryState` 缓存能把这行再压低，但 olmecs/apecs/specs 没有对应的
“预编译查询”对象，做成表行只会是半列 `n/a`，所以差异放在 §4 说明。

### 0.8 驱动补丁与重采（2026-12-06 晚）

这一轮改了四类驱动，改完**整表重采**：`results/table.txt` 的 286 个数据行（加表头
287 行）出自同一条采集窗口，**日期 2026-12-06，load 0.02 → 1.64**（见
`results/runs.log`），工具链 rustc 1.95.0 / GHC 9.14.1 / GCC 16.2 / .NET 10.0.404
（`nix develop`）。checksum 全部记录在 `results/checksums.txt`，任何一行对不上
`scripts/run.sh` 就不写表。

**（a）全部 olmecs / apecs 行（52 行）——Haskell 换了时钟，build / update 两列
现在有值。** 25 个 Haskell 驱动的 `timeIt` 从 `getCurrentTime` /
`utcTimeToPOSIXSeconds` 换成 `GHC.Clock.getMonotonicTimeNSec`（墙钟可被 NTP 步进
污染，只有 Haskell 侧如此），并且每个计时行现在自带 `build=` 与 `update=`：构建
一次世界、查询跑一遍的总纳秒数。旧表里这两列对 Haskell 是 **0**，与其它三列不可
比；新表已经填上，例如 olmecs `scale-1000` build 69 002 / update 327 ns、
`scale-64000000` build 2 313 373 494 / update 34 141 879 ns，apecs `sparse-1`
build 489 856 / update 947 ns。时钟换成单调源之后，这两列不再受墙钟步进影响，
`update_ns` 低位的抖动也跟着消失，行与行之间可以直接比。`random-access` /
`random-write` 的构建也顺带去掉了多余的一次 `insertC`：新世界的 id 是稠密的，
组件值就是 id，可以直接在 `spawn` 里写，不必先放占位值再覆盖。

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
API 调用、每次调用还多进一次 `System`，所以换成 A。旧表里的 54.808 在这台机器上
复现不出来（A/B/C 都在 61–71），说明那行还叠了机器状态差异；整表同窗口重采后
`spawn` 是 64.302（§1，构建行重采窗口），三种写法之间的差异仍落在噪声带内。

**顺带修掉的 harness 问题**（详见 `scripts/run.sh` 注释与 `SCENARIOS.md`）：

- 表只在**每一行都存在**且**每个已记录的 checksum 都对上**之后才写入；
  缺二进制、崩一个场景、checksum 变化都会让本次运行非零退出，旧表原样保留。
- `n/a` 带上原因（`api` / `config` / `not-measured` / `crash` / `no-output`），
  崩溃不再伪装成「库不支持」。
- checksum 一律在计时行内打印；`parse_hs` 的跨行状态（`ck_shape`、`warmup`）删除。
- `results/checksums.txt` 记录上一次可信采集的值；`RECORD_CHECKSUMS=1` 重录。
  本轮重采后已按新表整份重录，第（b）节那 21 行也在其中。
- 每次成功运行把 commit、工具链版本、CPU/RUNS、load 追加到 `results/runs.log`。

### 0.9 2026-12-07 全表统一重采：为什么整表重跑

上一轮（§0.2f）只重采了 olmecs 一列，另外 10 列留在 2026-12-06 的窗口里。两个
窗口的 load 都低于 1.5，符合协议，但 **CPU 的频率/热状态会漂移**：同一份
`SparseBench` 在两次会话之间可以差 10% 以上（`sparse-100` 在局部窗口是 0.555，
这次是 0.626；hecs 的 `scale-64M` 从 0.795 变到 0.957）。因此那次
「1.583 对 1.579」是**跨窗口**比较，虽然只差 0.3%，但可信度取决于两个窗口碰巧
同速；用户要求消除这个误差。

这一轮把 `scripts/run.sh all` 完整跑了一遍：ramp 同一台机器、`taskset -c 6`、
`RUNS=5`、一个进程一个场景、best-of-5，2026-12-07 14:00–14:56，load 0.13 → 1.07，
286 行；`results/checksums.txt` 逐行校验通过。同一窗口内 `hecs` 的 `spawn` 和
`struct` 行、`flecs` 的 `scale-*`、`apecs`/`fennecs`/EnTT 的相对关系都重新成立，
不存在“某几列来自另一个 CPU 状态”的问题。

直接后果：

- **权威的几何平均是：hecs 1.571、olmecs 1.593**（差 1.4%），而不是局部窗口的
  1.583/1.579。绝对值和上一版不能逐位比较；同一窗口内的**比值**才是可比的。
- `lifecycle` 的第一从 olmecs 换成 EnTT（25.833 对 26.950）：上一版 olmecs 只
  领先 legion 0.3%，这次两个框架的差距都在同一窗口里重测，排序不再被窗口噪声
  决定。
- 并行表（§9）与内存表（§10）也在同一个下午按各自协议整表重采
  （`parallel.txt` 18 行，`memory.txt` 80 行），三张表一起构成 2026-12-07 的
  采集集。

结论：**引用数字时用这一版的表**；§0.2c–§0.2e 里的历史对比值只说明当时的相对
变化，不要和本表的绝对值混用。

## 1. 十八个基础场景

| 场景 | baseline | **olmecs** | hecs | bevy_ecs | shipyard | legion | flecs | specs | apecs | fennecs | EnTT |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `sparse-1` | **0.147** | 0.782 | 0.690 | 3.619 | 1.324 | 1.755 | 8.741 | 95.456 | 9.215 | 9.287 | 1.740 |
| `sparse-10` | **0.129** | 0.690 | 0.482 | 1.190 | 1.076 | 0.579 | 1.017 | 12.223 | 7.265 | 2.381 | 1.731 |
| `sparse-50` | **0.155** | 0.660 | 0.523 | 1.014 | 1.026 | 0.546 | 0.333 | 4.399 | 7.510 | 1.765 | 1.693 |
| `sparse-90` | **0.155** | 0.629 | 0.533 | 0.997 | 1.032 | 0.534 | 0.263 | 3.474 | 7.425 | 1.694 | 1.723 |
| `sparse-100` | **0.155** | 0.626 | 0.528 | 0.993 | 1.010 | 0.531 | 0.254 | 3.408 | 7.376 | 1.649 | 1.448 |
| `shapes-f32x2` | 0.821 | 0.515 | **0.483** | 1.202 | 1.083 | 0.591 | 1.018 | 12.426 | 6.689 | 2.385 | 1.717 |
| `shapes-f32x4` | 1.720 | 1.120 | **1.019** | 2.182 | 1.164 | 1.092 | 1.920 | 12.199 | 8.495 | 2.467 | 1.718 |
| `shapes-f32x8` | 3.681 | 2.402 | **1.240** | 1.874 | 1.465 | 2.144 | 2.943 | 12.300 | 9.258 | 3.648 | 1.989 |
| `three-components` | **0.163** | 0.718 | 0.603 | 1.247 | 2.312 | 0.808 | 1.413 | 11.464 | 7.694 | 2.495 | 2.996 |
| `multi-query` | **0.155** | 0.589 | 0.515 | 1.002 | 1.155 | 0.987 | 0.221 | 2.552 | 5.810 | 1.505 | 1.442 |
| `structural` | — | 19.824 | 49.299 | 91.441 | 33.967 | 150.195 | 200.494 | **3.743** | — | 927.484 | 15.012 |
| `spawn` | — | 58.690 | 42.960 | 113.211 | 74.570 | 262.610 | 582.989 | 36.337 | **26.078** | 1722.163 | 31.893 |
| `bulk-spawn` | — | 30.926 | 24.171 | 57.288 | **21.963** | 48.216 | — | — | — | 361.561 | 32.250 |
| `random-write` | **0.725** | 15.998 | 14.544 | 15.164 | 23.523 | 42.514 | 61.300 | — | 4.405 | 24.113 | 15.903 |
| `fragmentation` | 0.921 | **0.518** | 1.050 | 1.434 | 1.151 | 0.873 | 2.798 | 4.428 | 5.911 | 2.709 | 1.454 |
| `random-access` | **0.689** | 10.577 | 13.840 | 11.395 | 38.522 | 16.327 | 62.072 | — | 1.767 | 23.479 | 5.824 |
| `lifecycle` | **0.067** | 26.950 | 30.371 | 61.838 | 57.269 | 27.029 | 639.783 | 37.519 | 28.240 | 807.334 | 25.833 |
| `many-archetypes` | 0.365 | 0.448 | 0.468 | 0.599 | **0.226** | 0.709 | — | 2.404 | 4.160 | 1.685 | 0.459 |


**本轮的第一名仍然分散**：apecs 拿走 `random-access`（1.767）、`random-write`
（4.405）与 `spawn`（26.078），flecs 拿走 50% 以上的 `sparse-*`（0.254–0.333），
hecs 拿走 `shapes-*` 与 `bulk-spawn` 第二（24.171），shipyard 拿走
`many-archetypes`（0.226）与 `bulk-spawn` 第一（21.963），specs 拿走 `structural`
（3.743），**EnTT 拿走 `lifecycle`（25.833）**，**olmecs 拿走 `fragmentation`
（0.518）**。几何平均：hecs 1.571、olmecs 1.593（差 1.4%）。这一版把 11 列、26
个场景全部放进**同一个采集窗口**（§0.9），不再有跨窗口拼接。

- **`sparse-*` 比 hecs 慢 1.13–1.43 倍**（0.626–0.782 对 0.482–0.690）。
  flecs 从 50% 起反超（0.254–0.333），1% 时它自己的查询建立成本是 8.741。
  这条的绝对值和上一版（0.555–0.672）不可直接比：那是另一个窗口，CPU 频率状态
  不同；同一窗口内 olmecs/hecs 的比值才是可比的。
- **`shapes-*` 与 hecs 基本打平**（0.515/1.120/2.402 对 0.483/1.019/1.240，
  1.07/1.10/1.94 倍）。`f32x2`、`f32x4` 的差距已经很小；`f32x8` 的 1.94 倍仍是
  本表最大的一处未消除差距——hecs 的查询循环被 LLVM 自动向量化，而 `cmap` 仍是
  逐字段标量 load/store。
- **`three-components` 第二**（0.718；hecs 0.603，legion 0.808、bevy 1.247、
  flecs 1.413 更慢）。group 层的 prepared reader 走双单位访问器，这条从 1.267
  （12-06 窗口）降到 0.718（不同窗口，看比值：对 hecs 1.19 倍）。
- **`multi-query` 第三**（0.589；flecs 0.221、hecs 0.515）。四个查询一帧时，
  olmecs 的每条查询成本接近单查询，因为每个 `cmap` 只做一次对齐判定且判定有缓存。
- **`structural` 第三**（19.824；specs 3.743、EnTT 15.012 更快；shipyard 33.967、
  hecs 49.299 更慢）。这条只做 add/remove，不含 spawn/despawn。
- **`spawn` / `bulk-spawn` 是构建轴**：apecs 26.078 最快，EnTT 31.893、specs
  36.337、hecs 42.960、olmecs `spawn` 58.690、shipyard 74.570、bevy 113.211、
  legion 262.610、flecs 582.989、fennecs 1722.163。`bulk-spawn` 是另一组：
  shipyard 21.963、hecs 24.171、olmecs 30.926、EnTT 32.250、legion 48.216、
  bevy 57.288、fennecs 361.561。批量收益：olmecs 58.7→30.9（1.9x）、
  hecs 43.0→24.2（1.8x）、bevy 113.2→57.3（2.0x）、shipyard 74.6→22.0（3.4x）、
  legion 262.6→48.2（5.4x）、fennecs 1722.2→361.6（4.8x）。**EnTT 31.9→32.3
  没有收益**：它的 `create(range)` 只批量发号，`insert` 仍逐实体写组件。两条
  构建行不进入几何平均。
- **`random-write` 与 `random-access` 的排序不同**：apecs 4.405 / 1.767 两项第一。
  写：hecs 14.544、bevy 15.164、EnTT 15.903、olmecs 15.998 几乎并列，shipyard
  23.523、fennecs 24.113、legion 42.514、flecs 61.300。读：EnTT 5.824、olmecs
  10.577、bevy 11.395、hecs 13.840、legion 16.327、shipyard 38.522。同框架读写
  差不是常数：legion 16.327→42.514（2.6x，写要过 `entry`），shipyard
  38.522→23.523（写反而更快）。
- **`fragmentation` 是 olmecs 第一**（0.518）：legion 0.873、baseline 0.921、
  hecs 1.050、shipyard 1.151、bevy 1.434、EnTT 1.454、fennecs 2.709、flecs
  2.798、specs 4.428、apecs 5.911。
- **`lifecycle` 第一换成了 EnTT**（25.833）：olmecs 26.950 第二、legion 27.029、
  apecs 28.240、hecs 30.371；fennecs 807.334、flecs 639.783 被逐实体 spawn 拖垮。
  olmecs 与第一差 4.3%，比上一版（对 legion 快 0.3%）更明确地处在前列但不是第一。
- **`many-archetypes` 第二**（0.448；shipyard 0.226 第一，EnTT 0.459、hecs 0.468、
  bevy 0.599 随后）。
- **规模**：olmecs 0.631（1K）→0.764（64M），1.21x；hecs 0.497→0.957（1.93x）；
  EnTT 1.674→2.107（1.26x）；baseline 0.131→0.653（5.0x）。4M 台阶仍是
  baseline/hecs 的缓存边界；64M 时 olmecs 的 0.764 已经快过 hecs 的 0.957。
- **apecs 仍是调优后的 cache 存储**（§0.6）：bulk 行 6.7–9.3，`random-access`
  1.767 第一，`spawn` 26.078 也是第一。它不再是一列不可讨论的下界。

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
| `sparse-1` | 9.287 | **0.690** | 0.782 |
| `sparse-10` | 2.381 | **0.482** | 0.690 |
| `sparse-50` | 1.765 | **0.523** | 0.660 |
| `sparse-90` | 1.694 | **0.533** | 0.629 |
| `sparse-100` | 1.649 | **0.528** | 0.626 |
| `shapes-f32x2` | 2.385 | **0.483** | 0.515 |
| `shapes-f32x4` | 2.467 | **1.019** | 1.120 |
| `shapes-f32x8` | 3.648 | **1.240** | 2.402 |
| `three-components` | 2.495 | **0.603** | 0.718 |
| `multi-query` | 1.505 | **0.515** | 0.589 |
| `structural` | 927.484 | 49.299 | **19.824** |
| `spawn` | 1722.163 | **42.960** | 58.690 |
| `bulk-spawn` | 361.561 | **24.171** | 30.926 |
| `random-write` | 24.113 | **14.544** | 15.998 |
| `fragmentation` | 2.709 | 1.050 | **0.518** |
| `random-access` | 23.479 | 13.840 | **10.577** |
| `lifecycle` | 807.334 | 30.371 | **26.950** |
| `many-archetypes` | 1.685 | 0.468 | **0.448** |
| `scale-1K … 1M` | 1.609–3.203 | 0.497–0.540 | 0.626–0.633 |


Why the `structural` and `lifecycle` rows are so far out: fennecs' per-entity
`Spawn().Add(...)` / `Add` / `Remove` path costs about **1.7 µs per entity** in
this driver (`spawn` 1722.2), against ~20–50 ns for the archetype engines. Its own README
benchmark uses the batch `EntityTemplate` path for creation, which is a
different operation; this table measures the per-entity API every framework
uses. The build column in `results/table.txt` shows the same ~1 µs/entity.

The scale sweep stops at 1 M because 4 M would be ~3 s per build and ~100 MB
in this per-entity path; 64 M would be about a minute and several GB. The four
larger rows are `n/a:not-measured` as a **driver hard cap**, not a library
limit; that is recorded in `SCENARIOS.md`.

### C++ (EnTT 4.0)

The eleventh column is EnTT 4.0, header-only C++ built with GCC 16.2 from the
same flake. It behaves like the production library it is: fast single-entity and
structural paths, a slower default two-component `view`.

| scenario | EnTT | hecs | olmecs |
|---|---|---|---|
| `sparse-1` | 1.740 | **0.690** | 0.782 |
| `sparse-10` | 1.731 | **0.482** | 0.690 |
| `sparse-50` | 1.693 | **0.523** | 0.660 |
| `sparse-90` | 1.723 | **0.533** | 0.629 |
| `sparse-100` | 1.448 | **0.528** | 0.626 |
| `shapes-f32x2` | 1.717 | **0.483** | 0.515 |
| `shapes-f32x4` | 1.718 | **1.019** | 1.120 |
| `shapes-f32x8` | 1.989 | **1.240** | 2.402 |
| `three-components` | 2.996 | **0.603** | 0.718 |
| `multi-query` | 1.442 | **0.515** | 0.589 |
| `structural` | **15.012** | 49.299 | 19.824 |
| `spawn` | **31.893** | 42.960 | 58.690 |
| `bulk-spawn` | 32.250 | **24.171** | 30.926 |
| `random-write` | 15.903 | **14.544** | 15.998 |
| `fragmentation` | 1.454 | 1.050 | **0.518** |
| `random-access` | **5.824** | 13.840 | 10.577 |
| `lifecycle` | **25.833** | 30.371 | 26.950 |
| `many-archetypes` | 0.459 | 0.468 | **0.448** |
| `scale-1K … 64M` | 1.674–2.109 | 0.497–0.957 | 0.626–0.764 |


Why the two-component `view` trails hecs: EnTT's `view<A, B>` iterates one pool
and performs a sparse-set lookup (`contains` + `get_as_tuple`) for the second
component on every entity, while hecs walks an archetype row with a precomputed
offset. At `sparse-100` that is 1.448 against 0.528, 2.7x. On single-entity
access the ordering inverts: `random-access` 5.824 (only apecs' tuned cache at
1.767 is faster) and `lifecycle` 25.833 is the fastest of any framework (olmecs
26.950, legion 27.029). EnTT's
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

`bulk-spawn` shows no gain (31.443 → 32.865): `create(range)` is a bulk id
allocation, but `insert` still writes components entity by entity.

### 命中率：olmecs 几乎没有查询建立成本

| | 1% | 10% | 50% | 90% | 100% | 摆幅 |
|---|---|---|---|---|---|---|
| **olmecs** | 0.782 | 0.690 | 0.660 | 0.629 | 0.626 | **1.25x** |
| apecs | 9.215 | 7.265 | 7.510 | 7.425 | 7.376 | **1.25x** |
| hecs | 0.690 | 0.482 | 0.523 | 0.533 | 0.528 | 1.31x |
| shipyard | 1.324 | 1.076 | 1.026 | 1.032 | 1.010 | 1.31x |
| bevy_ecs | 3.619 | 1.190 | 1.014 | 0.997 | 0.993 | 3.65x |
| legion | 1.755 | 0.579 | 0.546 | 0.534 | 0.531 | 3.30x |
| flecs | 8.741 | 1.017 | 0.333 | 0.263 | 0.254 | **34.4x** |
| specs | 95.456 | 12.223 | 4.399 | 3.474 | 3.408 | **28.0x** |
| EnTT | 1.740 | 1.731 | 1.693 | 1.723 | 1.448 | 1.20x |
| fennecs | 9.287 | 2.381 | 1.765 | 1.694 | 1.649 | 5.63x |

olmecs 的 1.25x 摆幅同样说明它的每次查询固定开销很小——变慢不是因为查询建立，
而是因为每访问一个实体要读写类型化组件（约 0.65 ns）。1% 那一格（0.782）比 100%
的固定开销多出约 0.16 ns/visited：`sparse-1` 的 join 只 visit 100 行，一次
`cmap` 调用的那些 IORef 读被摊到 100 行上。EnTT 也基本是平的（1.20x），因为它的
`view` 成本是每实体两次 sparse-set 查找，不是每次查询的建立成本。flecs / specs
1% 命中率的数字（8.7 / 95.5）几乎全是查询建立与调度器开销——34 倍 / 28 倍摆幅
就是 archetype ECS 的签名；fennecs 的 5.6 倍介于两者之间。

### 组件宽度：标准 API 是逐字段标量，成本随宽度上升

| olmecs 游戏 API | 实测 | 相对 f32x2 | hecs | 相对 hecs |
|---|---|---|---|---|
| `f32x2` | 0.515 | 1.00x | 0.483 | 1.07x 慢 |
| `f32x4` | 1.120 | 2.17x | 1.019 | 1.10x 慢 |
| `f32x8` | 2.402 | 4.66x | 1.240 | 1.94x 慢 |

字段数翻倍时成本约翻 2.1–2.2 倍，与「每个 float 一次读、一次写」的标量模型一致；
这不是 SIMD 的宽度成本，因为标准 API 的 `cmap` 根本没有发 `addps`。§0.2f 把
地址算术压掉之后，`f32x2`/`f32x4` 与 hecs 的差距只剩 7–10%，`f32x8` 的 1.94 倍
全部落在宽度上（hecs 的 LLVM 自动向量化）。旧表里 0.127 / 0.249 / 0.686 是
`SimdLanes.joinSimdN` 的数字——引擎内核，不是游戏 API。

---
## 2. 规模扩展：1 K → 64 M

| 实体数 | baseline | **olmecs** | hecs | bevy_ecs | shipyard | legion | flecs | specs | apecs | fennecs | EnTT |
|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 000 | **0.131** | 0.631 | 0.497 | 1.012 | 1.032 | 0.491 | 1.988 | 21.985 | 12.379 | 3.203 | 1.674 |
| 10 000 | **0.147** | 0.626 | 0.515 | 0.553 | 1.022 | 0.302 | 0.409 | 4.468 | 8.036 | 1.771 | 1.723 |
| 100 000 | **0.192** | 0.633 | 0.540 | 0.506 | 1.029 | 0.302 | 0.260 | 2.595 | 7.804 | 1.623 | 1.729 |
| 1 000 000 | **0.193** | 0.632 | 0.535 | 0.495 | 1.043 | 0.295 | 0.233 | 2.398 | 7.857 | 1.609 | 1.755 |
| 4 000 000 | **0.253** | 0.669 | 0.583 | 0.570 | 1.358 | 0.383 | 0.317 | 2.412 | — | — | 1.991 |
| 16 000 000 | **0.556** | 0.737 | 0.904 | 0.875 | 1.556 | 0.635 | 0.682 | 2.518 | — | — | 2.072 |
| 32 000 000 | 0.680 | 0.752 | 0.774 | 0.925 | 2.045 | **0.668** | 0.749 | — | — | — | 2.109 |
| 64 000 000 | **0.653** | 0.764 | 0.957 | 0.934 | 1.663 | 0.676 | — | — | — | — | 2.107 |

**olmecs 名次（只算 ECS 框架）：1 K 第 3、10 K 第 4、100 K–4 M 第 5、16 M/32 M
第 3、64 M 第 2。** 0.626–0.764 ns/entity（1.21x），比 hecs（0.497–0.957）慢
1.03–1.94 倍；**到 64 M 反过来快过 hecs（0.764 对 0.957）**。legion 在 1 K、
10 K、16 M 以上最快（0.302–0.676），flecs 在 100 K–4 M 最快（0.233–0.317）。

apecs 在这一节只走到 1 M（§0.6）：12.379 → 7.857 ns/entity，1 K 那点偏高，10 K
之后才是平的（每段 0.97–1.01x）。这是 cache 的正常形状：容量按实体数取，每次读写
是 tag 检查加数组索引。4 M 以上是 `n/a:config`，原因是容量写在类型里、4 M+ 的
cache 分配超出本套件愿意付出的内存，不是没测。

曲线几乎完全平坦：1 K → 64 M 只漂移 **1.21x**，而 hecs 漂移 1.93x、baseline
5.0x。原因是它每个实体固定花 ~0.65 ns 在类型化组件读写上，工作集离开缓存后内存
延迟被计算掩盖。**平坦不等于快**：它说明 per-entity 成本不随工作集变化；不过这一
版里 olmecs 的绝对高度已经降到 hecs 之下（64 M），所以“平坦但不快”这句话在后半段
不再成立。

### 各段增速

| impl | 1K→10K | 10K→100K | 100K→1M | 1M→4M | 4M→16M | 16M→32M | 32M→64M |
|---|---|---|---|---|---|---|---|
| baseline | 1.13x | 1.31x | 1.00x | 1.31x | 2.20x | 1.22x | 0.96x |
| olmecs | 0.99x | 1.01x | 1.00x | 1.06x | 1.10x | 1.02x | 1.02x |
| hecs | 1.04x | 1.05x | 0.99x | 1.09x | 1.55x | 0.86x | 1.24x |
| bevy_ecs | 0.55x | 0.92x | 0.98x | 1.15x | 1.54x | 1.06x | 1.01x |
| shipyard | 0.99x | 1.01x | 1.01x | 1.30x | 1.15x | 1.31x | 0.81x |
| legion | 0.62x | 1.00x | 0.97x | 1.30x | 1.66x | 1.05x | 1.01x |
| flecs | 0.21x | 0.64x | 0.89x | 1.36x | 2.15x | 1.10x | — |
| specs | 0.20x | 0.58x | 0.92x | 1.01x | 1.04x | — | — |
| apecs | 0.65x | 0.97x | 1.01x | — | — | — | — |
| fennecs | 0.55x | 0.92x | 0.99x | — | — | — | — |
| EnTT | 1.03x | 1.00x | 1.01x | 1.13x | 1.04x | 1.02x | 1.00x |

### 4 M 那道坎是 baseline/hecs 的台阶，olmecs 没有

| baseline | 1 M | 4 M | 16 M | 32 M | 64 M |
|---|---|---|---|---|---|
| ns/entity | 0.193 | 0.253 | 0.556 | 0.680 | 0.653 |
| 每步增长 | — | 1.31x | 2.20x | 1.22x | 0.96x |

baseline（裸 `Vec`，无实体层）在 1 M → 4 M 之间工作集离开 L3，4 M → 16 M 再跳
2.20x；hecs 也在 4 M → 16 M 涨 1.55x。这正是「内存受限」的形状。olmecs 这条曲线
没有这个台阶，因为它在每个实体上先付了 ~0.65 ns 的指令成本，内存延迟不是瓶颈。
**不要把它读成「olmecs 的缓存行为更好」**：同一条曲线在 1 K 就已经是这个高度。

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
| `sparse-1` | hecs 0.690 / olmecs 0.782 第二 | specs 95.456（差 138 倍）；EnTT 1.740 |
| `sparse-100` | flecs 0.254 | specs 3.408；olmecs 0.626 |
| `shapes-f32x2` | hecs 0.483 / olmecs 0.515 第二 | specs 12.426；fennecs 2.385 |
| `shapes-f32x4` | hecs 1.019 | specs 12.199；olmecs 1.120 |
| `shapes-f32x8` | hecs 1.240 | specs 12.300；olmecs 2.402 |
| `three-components` | hecs 0.603 / olmecs 0.718 第二 | specs 11.464；EnTT 2.996 |
| `multi-query` | flecs 0.221 | specs 2.552；olmecs 0.589 |
| `structural` | **specs 3.743** | fennecs 927.484；flecs 200.494；olmecs 19.824 第三 |
| `spawn` | **apecs 26.078** | fennecs 1722.163；flecs 582.989；olmecs 58.690 |
| `bulk-spawn` | **shipyard 21.963** | fennecs 361.561；bevy 57.288；hecs 24.171 第二，olmecs 30.926 第三 |
| `random-write` | **apecs 4.405** | flecs 61.300；legion 42.514；olmecs 15.998 |
| `fragmentation` | **olmecs 0.518** | apecs 5.911；specs 4.428；legion 0.873 第二 |
| `random-access` | **apecs 1.767** | flecs 62.072、shipyard 38.522；EnTT 5.824 第二，olmecs 10.577 第三 |
| `lifecycle` | **EnTT 25.833** / olmecs 26.950 | fennecs 807.334、flecs 639.783；legion 27.029 第三 |
| `many-archetypes` | shipyard 0.226 / **olmecs 0.448** 第二 | specs 2.404；EnTT 0.459 第三 |

- **olmecs 这一版只有一条第一：`fragmentation`**（0.518，快过 legion 0.873
  1.7x）。`lifecycle` 让给了 EnTT（25.833 对 olmecs 26.950，差 4.3%）；此外
  `shapes-f32x2`（0.515 对 hecs 0.483）、`three-components`（0.718 对 0.603）与
  `many-archetypes`（0.448 对 shipyard 0.226）是第二。几何平均 hecs 1.571、
  olmecs 1.593（差 1.4%）。
- **shipyard 是双面性最强的。** `many-archetypes` 第一（0.226）、`bulk-spawn`
  第一（21.963），但 `random-access` 是倒数第二（38.522，比 hecs 慢 2.8 倍、
  比 apecs 慢 21.8 倍）。
- **bevy 的 `shapes-f32x8` 比 `f32x4` 更快**（1.874 vs 2.182，1.16x）——见
  §0.3，这是可复现的布局效应，也是唯一在多列中「加宽反而变快」的框架。
- **legion 在 `fragmentation` 第二（0.873）**、`lifecycle` 第三（27.029），
  64 M 最快（0.676）；但 `shapes-f32x8` 是 2.144，比 hecs 慢 73%。
- **specs 在 `sparse-1` 被甩开一个数量级**（95.456），但 `structural` 第一
  （3.743），`lifecycle` 37.519 也快过 bevy 与 shipyard。
- **apecs 现在可以进排序讨论。** `random-access` 第一（1.767）、`spawn` 第一
  （26.078）、`random-write` 第一（4.405），`lifecycle` 第四（28.240）。
  它在 `sparse-*` / `shapes-*` 上仍比 hecs 慢 8–15 倍，但不再是「比所有框架慢
  一个数量级」的那一列。
- **EnTT 拿走了 `lifecycle` 第一**（25.833，比 olmecs 26.950 快 4.3%），
  `random-access` 5.824 第二（只输 apecs 的调优 cache）、`structural` 15.012
  第二（只输 specs 的 `Vec<Option<T>>`）、`many-archetypes` 0.459 第三
  （shipyard 0.226、olmecs 0.448 更快）。它的两组件 `view` 在 `sparse-100`
  是 1.448，比 hecs 慢 2.7 倍——见 C++ 一节。

只跑一个 `pos_vel` 会把上面每一条都藏掉。

---

## 5. 三处不是同类比较

**`baseline` 不是 ECS。** 它是裸 `Vec` 循环，显示「算术本身要多少钱」。赢它没有
意义；离它远是拥有实体的代价。标准游戏 API 相对 baseline：`sparse-*` 慢
4.0–5.3 倍、`shapes-*` **快 1.5–1.6 倍**（baseline 反而慢过 olmecs）、
`many-archetypes` 慢 1.23 倍、`4 M` 慢 2.64 倍、`random-access` 慢 15.4 倍、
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
调优轴，不是给它换了一个更简单的 workload。所以 apecs 的 6.7–9.3 ns 是**调优后**
的水平；它仍比 hecs 慢，但那是同样的 `pos+vel` 查询在不同存储实现上的差距。
反过来，也不能因为 apecs 在 `random-access` 上更快就推断 olmecs 的 bulk 设计
不如 apecs：两列比的是不同的存储策略。

---

## 6. 测量陷阱（每条都先给出过错误答案）

**rustc 版本。** §0.1：1.99.1 / 1.100.1 让 bevy 的查询场景慢 1.5–3.5 倍，
其他六个框架不受影响。已加构建期检查，并用 flake 固定 1.95.0。

**`panic = "abort"`** 让 hecs 在同一份源码上测出 0.921 而不是 0.518。

**`#[inline(never)]` 且 world 作为参数传入**，两者都必需，否则 LLVM 把循环计数器
溢出到栈：`hecs::World` 作为参数 0.516，作为 `main` 局部变量 0.921。

**结果被丢弃的循环会被删除。** 第一版 `ScaleBench` 打印 0.000 ns/entity——join 被
整体折叠；第一版 `ParallelBench` 只跑一次再除以 reps，打印 **0.005 ns/entity**
处理一百万个实体。这就是为什么 §0.4 那个 checksum=0 必须修。

**`-fno-code` 会抑制 GHC RULE 触发**，曾让整条调查线得出错误结论。

**不绑核，同一二进制最多差 4 倍。** 本次也验证：load 升到 5.3 时同一条
`scale-64000000` 三次给出 0.739 / 1.439 / 0.724，**差 2 倍**。

**一次只跑一个场景。** 同一二进制里装多个场景，测出来比单场景慢约 1.8 倍。

---

## 7. 哪些能引用，哪些不能

- **olmecs 这一版只有一条第一：`fragmentation`**（0.518，快过 legion 0.873
  1.7x）。`lifecycle` 第二（26.950；EnTT 25.833 第一，legion 27.029 第三），
  `shapes-f32x2` 0.515、`three-components` 0.718、`many-archetypes` 0.448 也都是
  第二，`random-access` 第三（10.577；apecs 1.767、EnTT 5.824 更快）。bulk 场景
  比 hecs 慢 1.07–1.94 倍（`sparse-*` 1.13–1.43 倍，`shapes-f32x2/f32x4` 1.07/
  1.10 倍，差距集中在 `shapes-f32x8` 的 1.94 倍）。这是标准游戏 API 的数字。
- **`structural` 第三**（19.824；specs 3.743、EnTT 15.012 更快，shipyard 33.967
  更慢）。只做 add/remove，olmecs 的稀疏集 insert/delete 比 archetype 换表便宜。
- **查询建立成本很小**：`sparse-*` 摆幅 1.25x，对照 flecs 34.4x、specs 28.0x。
- **规模曲线几乎完全平坦**（1 K–64 M 漂移 1.21x），高度 0.626–0.764 ns/entity，
  名次 2–5；64 M 时已经快过 hecs（0.764 对 0.957）。
- **`spawn` / `bulk-spawn` 是构建轴**：olmecs `spawn` 58.690 / `bulk-spawn`
  30.926；apecs 26.078 第一，批量收益 olmecs 1.9x、hecs 1.8x、bevy 2.0x、
  shipyard 3.4x、legion 5.4x、fennecs 4.8x。两条构建行不进入几何平均。
- **flecs 的固定成本/命中成本权衡**：`sparse-1` 8.741 → `sparse-100` 0.254
  （34x），建世界 582.989 是 hecs（42.960）的 13.6 倍；但 `lifecycle` 639.783 是末位。
- **4 M 台阶属于 baseline/hecs，不属于 olmecs**：baseline 1.31x 后 2.20/1.22/0.96，
  hecs 4 M→16 M 涨 1.55x；olmecs 每个区间都在 0.99–1.10x。
- **olmecs 的 SIMD/archetype 引擎不在本表**：它们不通过 `Olmecs` 顶层导出，
  对应 bench 已从 olmecs 仓库删除，所有 benchmark 代码现在都在 `../ecs-benchmark`。

---

## 8. 剩余项

已修：§0.3–0.5 全部；§0.1 由 flake 与构建脚本固定；§0.2b 口径迁移；本轮补上
`spawn` / `bulk-spawn` / `random-write` / `fragmentation` 与 EnTT 列（§0.7），并把
全表统一到一个窗口（§0.9）。

仍待处理，按影响排序：

1. **`shapes-f32x8` 的 1.94 倍**：`sparse-*` 与 `f32x2/f32x4` 已经和 hecs 同档，
   唯一还差一倍的是八车道。根因是 hecs 的查询循环被 LLVM 自动向量化而 `cmap` 仍是
   逐字段标量 load/store。下一层要么让 join 走 SIMD 算术（API/存储设计变更），要么
   改用 GHC 的 LLVM 后端（测量协议变更）——两者都不是改 bench 能解决的。
2. **`despawn` 随 store 数量线性增长**；`lifecycle` 26.950 是第二（EnTT 25.833
   第一），差距 4.3%，解法是实体位掩码，属于设计变更。
3. **`fragmentation` 0.518 是第一**，是 `many-archetypes`（0.448）的 1.16 倍：
   多出来的不是 archetype 数（稀疏集不随它变），而是 9 个组件 store 的缓存足迹。
   prepared query 对象能再压，但需要新 API。
4. **`spawn` 58.690、`bulk-spawn` 30.926**：批量构造已经有了，但 apecs 的 26.078
   说明纯函数式构造还能更快；这是 API 取舍，不是测量问题。
5. **查 `flecs` 的 64 M 段错误**（64 M 即 SIGSEGV、退出码 139，32 M 正常）；它与
   `specs` 的 hibitset 2^24 上限（panic、退出码 101）都应写进 README/SCENARIOS.md。
6. **`shapes-f64x2` 与 `dense`** 在 SCENARIOS.md 里定义了但没实现。
7. **EnTT 的 `group<...>` 路径未测**（它要求组件所有权，是不同 API，见 C++
   一节）；tags/filters、change detection、memory footprint 仍是覆盖矩阵的空白，
   原因在 BENCHMARK_SURVEY.md。

---

## 9. 并行：8 workers，独立协议

![Speedup of the same loop with 8 workers](charts/parallel.svg)

`results/parallel.txt` 是**另一套协议**：进程钉在 8 个核（`taskset -c 0-7`），
每个框架用自己的并行 API，serial 与 parallel 在**同一进程、同一世界**上测量。
表里的数字是**对该框架自己 serial pass 的加速比**，不是跨框架的 ns/entity；
绝对时间（每次 pass 的总 ns）在 `parallel.txt`。这张表也在 2026-12-07 的统一窗口
里整表重采。

| 框架 | 100 K | 1 M | 4 M |
|---|---|---|---|
| olmecs `cmapPar` | 1.58 | 3.41 | 1.79 |
| bevy_ecs `par_iter` | **3.58** | **8.45** | 1.90 |
| shipyard `par_iter` | 1.54 | 2.71 | 1.32 |
| specs `par_join` | 2.62 | 3.61 | **3.19** |
| legion `par_for_each_mut` | 1.40 | 4.23 | 1.79 |
| bare `Vec` + rayon | 0.43 | 1.63 | 1.15 |

- **bevy 1 M 的 8.45x 是真实的并行吞吐**，但 4 M 掉到 1.90x：32 MB 组件工作集
  离开 L3，8 个核一起等内存。它的 serial 每 pass 重建 query，parallel 复用
  `QueryState`，speedup 里包含这部分口径差异（见下）。
- **specs 跨尺寸最稳**（2.62/3.61/3.19）；100 K 的回落是分块开销，4 M 仍领先
  （3.19x）。它的 `par_join` 按存储分块，每块的数据局部性好。
- **olmecs 1.58/3.41/1.79**：`cmapParWith 8` 把 fused loop 切成 8 段；4 M 时同样
  受带宽限制（serial 0.058/0.554/2.690 ms，parallel 0.037/0.162/1.499 ms）。
  旧版 olmecs-only 表（100 K 2.9x / 1 M 5.1x / 4 M 2.6x）测的是不同 hits 与采集
  口径，已删除，不与本表混用。
- **bare floor 在 100 K 是 0.43x**：rayon 的唤醒/分块成本高于 100 K 实体的
  并行收益；它在 1 M 是 1.63x，4 M 1.15x——floor 本身已在 L3 带宽上，能并行化的
  余量本来就小。这不是 ECS 的错，也不是 rayon 的错，是工作集大小的形状。

三处口径必须记住：

1. **speedup 是对自家 serial pass**，不是跨框架比较 `parallel_ns`。跨框架比绝对
   并行时间会把线程池默认值和查询重建策略当成框架性能。
2. **8 workers 是固定的**（`taskset -c 0-7`，olmecs `+RTS -N8`；rayon/bevy 读
   `available_parallelism`）。换 N 或去掉绑核会改变排序，这一列不可外推。
3. **未实现的框架是 `n/a`，不是代理**：hecs 0.11 按设计是单线程；flecs 0.1.5 的
   Rust binding 没暴露 C 的 worker API；apecs、fennecs、EnTT 在锁定版本里没有
   并行迭代 API。

并行套件是一个**独立的 `ecs-benchmark-par` 二进制**，与单核二进制分开构建。
整表在 2026-12-07 的统一窗口里按同一协议（同一台机器、`taskset -c 0-7`、
`RUNS=5`）重采，18 行全部来自同一个采集批次，checksum 与上一版逐行一致。
它和单核表协议不同，不能混读。

## 10. 内存：世界本身占多少

![Peak resident memory of the built world](charts/memory.svg)

`results/memory.txt`，由 `scripts/run-memory.sh` 采集（2026-12-07 15:00–15:04，与时间表同一窗口）。
口径是**进程峰值常驻内存 `VmHWM`**，从外部用 `GNU time -f %M` 读取，一个尺寸
一个进程，不做绑核（内存不随负载变化）。它**包含语言运行时**：.NET 与 GHC 在
建出第一个实体之前就有几十 MiB 的底噪，所以小尺寸测的是运行时，大尺寸测的才是
世界。`specs` 超过 16 M panic、`flecs` 64 M SIGSEGV，这两格是
`n/a:crash(rc=N)`，与时间表同一套 cause 字符串。

| 框架 | 1 M | 4 M | 16 M | 32 M | 64 M | 最大尺寸下的 B/entity |
|---|---|---|---|---|---|---|
| rust baseline | 10 | 33 | 125 | 247 | 491 | 8.0（64 M） |
| specs 0.20 | 27 | 97 | 377 | — | — | 24.7（16 M） |
| hecs 0.11 | 33 | 124 | 454 | 863 | 1724 | 28.2（64 M） |
| shipyard 0.11 | 46 | 175 | 691 | 1380 | 2757 | 45.2（64 M） |
| olmecs | 56 | 197 | 757 | 1505 | 3000 | 49.2（64 M） |
| EnTT 4.0 | 54 | 203 | 798 | 1593 | 3181 | 52.1（64 M） |
| legion 0.4 | 56 | 214 | 846 | 1688 | 3374 | 55.3（64 M） |
| apecs 0.10.1 | 55 | — | — | — | — | 57.4（1 M） |
| bevy_ecs 0.20 | 73 | 282 | 1119 | 2236 | 4469 | 73.2（64 M） |
| fennecs 0.7.3 | 101 | — | — | — | — | 106.2（1 M，其中约 47 MiB 是 .NET 运行时） |
| flecs 0.1 | 215 | 822 | 3249 | 6483 | — | 212.4（32 M；64 M SIGSEGV） |

单位是 MiB。读这张表要注意三件事：

- **时间上的排序不等于空间上的排序。** olmecs 在时间上几乎是平的，在空间上是
  中位：49.2 B/entity，介于 hecs 的 28.2 与 bevy 的 73.2 之间，是 hecs 的 1.74x、
  bevy 的 0.67x。稀疏集在每个组件上多付一份 dense + 一份 sparse 索引，这正是它
  迭代时与尺寸无关、而存储时比 archetype 更重的原因。
- **flecs 是异常值**：212.4 B/entity，是 hecs 的 7.5x、bevy 的 2.9x，也是唯一
  建不出 64 M 的列（32 M 已用 6.5 GiB）。
- **fennecs 的 106.2 不能直接和 64 M 的列比**：1 M 世界里约 47 MiB 是 .NET 运行时
  的最低驻留，扣掉之后世界本身约 56 B/entity，与 EnTT/legion 同档。这不是给
  fennecs 开脱，而是说这个数在小尺寸上测的是运行时。

bare baseline 的 8.0 B/entity 正好是两条 f32 lane 的 8 字节，没有别的结构——它是
这张表的零点。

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
