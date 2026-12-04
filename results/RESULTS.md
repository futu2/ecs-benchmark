# Results

2026-12-04。8 个实现（7 个框架 + 一个裸 `Vec` 基线），26 个场景（含 7 个并行分块点），
`results/table.txt` 共 **161 个数据行**（加表头 162 行）。

单位是 **ns / 每个实际被访问的实体**，越低越好。`update_ns` 是查询耗时，
`build_ns` 是建世界耗时，分开报告——一个框架可以在一项上快、在另一项上慢。

**本表来自一次完整重采（load 全程 0.08 → 1.07），工具链由 flake 固定：
`nix develop` 提供 rustc 1.95.0（`oxalica/rust-overlay`）与 GHC 9.14.1。**
工具链是硬约束，不是可以忽略的细节——见 §0.1。

> **这一版换了 dynamecs 的采集口径。** `random-access`、`lifecycle`、
> `many-archetypes` 三条 bench 改走 dynamecs 的标准接口（`newWorld`/`spawn`/
> `despawn`/`getC`），不再直接测裸 store。这三行的 dynamecs 数字与旧版**不可比**，
> 详见 §0.2。其余列是同一套源码、同一个 rustc 重采的。

---

## 0. 读之前必须知道的四件事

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
  dynamecs 需要的 `vector`/`transformers`）。上一版文档还写着「flake 给的是
  1.99.1，需要换网络环境再固定」——那一步已经做完了。
- `scripts/build.sh` 仍会检查 rustc 版本，非 1.95.x 直接拒绝并说明原因
  （`ALLOW_ANY_RUSTC=1` 可放行）。历史基线也是 1.95 构建的，所以这条约束同时让
  新旧数据可比。

### 0.2 dynamecs 的三条 bench 换了采集口径（与旧版不可比）

旧版 `RandomBench` / `LifecycleBench` / `WorldBench` 直接调用裸 store
（`newSparseSet`/`insert`/`getComponent`/`cmapV`），绕过了世界、System monad
和 entity handle。测出来的数字**不是用户写的那条路径**，而且掩盖了真实问题。

2026-12-04 起它们走标准接口：`newWorld` 建世界、`spawn`/`despawn` 增删、
`getC` 读取。代价是三条 dynamecs 行整体变慢，**这是口径变化，不是实现退化**：

| 行 | 旧（裸 store） | 新（标准接口） |
|---|---|---|
| `random-access` | 5.443 | **10.405** |
| `lifecycle` | 8.110 | **36.230** |
| `many-archetypes` | 0.186 | **0.753** |

`lifecycle` 里现在包含分配器发号/归还、`despawn` 遍历全部 store；
`random-access` 里包含 `runSystem` 与 entity handle；`many-archetypes` 的旧行
早于「按实体配对」改动，本来就是另一个 benchmark。**跨版本比较这三行没有意义。**

顺带一句历史：旧表里 dynamecs 的 `scale-*` 曾整体偏高约 2 倍（`scale-1000000`
0.358 vs 实际 0.166），原因是 `ScaleBench` 的循环被优化器折叠了。已修，本表是
重采后的数据。

### 0.3 `shapes-f32x8` 有三列其实在跑 `f32x4`

`bevy` / `shipyard` / `specs` 的 `run_shape` 只对 `"f32x2"` 单独处理，`_ =>` 分支
构建并查询 4 lane 组件。旧表里 bevy 的 `f32x4` 与 `f32x8` 是同一个数就是证据。

已为三者补上真正的 `P8`/`V8`（`f32` + 七元组）与 8 lane 查询路径。修复后的比值
`f32x8 / f32x4`：

| | baseline | dynamecs | hecs | bevy_ecs | shipyard | legion | flecs | specs |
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

**`parse_hs` 曾把 dynamecs 的 checksum 硬编码为 0**：现在把真实值取出来——
`shapes-*` 取 `after 2000: 2000` 读回值、`random-access` 取 `checksum 4999950000`、
`many-archetypes` 取 `checksum: pos[0] = 2002.0`（该行在计时行**之后**打印，
所以改在 awk 的 `END` 块输出）。`scale-*` / `parallel-*` 本来就不打印 checksum，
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

---

## 1. 十一个基础场景

| 场景 | baseline | **dynamecs** | hecs | bevy_ecs | shipyard | legion | flecs | specs |
|---|---|---|---|---|---|---|---|---|
| `sparse-1` | 0.147 | **0.364** | 0.656 | 3.673 | 1.337 | 1.484 | 8.754 | 96.030 |
| `sparse-10` | 0.129 | **0.275** | 0.477 | 1.201 | 1.108 | 0.574 | 1.021 | 12.642 |
| `sparse-50` | 0.155 | **0.253** | 0.541 | 1.024 | 1.044 | 0.547 | 0.332 | 4.608 |
| `sparse-90` | 0.155 | **0.251** | 0.515 | 0.997 | 1.056 | 0.535 | 0.264 | 3.706 |
| `sparse-100` | 0.155 | **0.250** | 0.506 | 0.995 | 1.016 | 0.533 | 0.254 | 3.585 |
| `shapes-f32x2` | 0.821 | **0.127** | 0.482 | 1.197 | 1.089 | 0.582 | 1.030 | 12.597 |
| `shapes-f32x4` | 1.719 | **0.249** | 1.031 | 2.189 | 1.167 | 1.265 | 1.918 | 12.527 |
| `shapes-f32x8` | 3.680 | **0.686** | 1.275 | 1.880 | 1.442 | 2.398 | 2.966 | 12.434 |
| `random-access` | 0.678 | **10.405** | 16.240 | 11.071 | 36.244 | 14.936 | 64.304 | — |
| `lifecycle` | 0.066 | 36.230 | 29.410 | 61.033 | 56.658 | **26.377** | 664.296 | 38.369 |
| `many-archetypes` | 0.367 | 0.753 | 0.261 | 0.600 | **0.226** | 0.711 | — | 2.433 |

**dynamecs 在 11 个基础场景里第一的有 9 个**：`sparse-*` 全部、`shapes-*` 全部、
`random-access`。另外两个不是：

- **`lifecycle` 第 3**（36.23，legion 26.38、hecs 29.41 更快）。这条现在走完整
  `spawn`/`despawn`：分配器发号与归还、`despawn` 遍历世界里每一个 store。dynamecs
  的 `despawn` 随 store 数线性增长（交接 2m 有实测），这是真实代价。
- **`many-archetypes` 第 5**（0.753，shipyard 0.226、hecs 0.261、bevy 0.600、
  legion 0.711 更快）。这条走 `cmapV` 的按实体配对路径；顺序一致时它会自动走向量
  路径，这个 bench 的 8 个 archetype 顺序并不一致。

这两条是**当前实现就该输的地方**，不是测量问题，也不该靠改 bench 掩盖。

### dynamecs 对其他 ECS 框架的领先（仅列第一的 9 个）

| 场景 | 次优 | 领先 | | 场景 | 次优 | 领先 |
|---|---|---|---|---|---|---|
| `sparse-1` | hecs 0.656 | 1.80x | | `shapes-f32x4` | hecs 1.031 | **4.14x** |
| `sparse-10` | hecs 0.477 | 1.73x | | `shapes-f32x8` | hecs 1.275 | 1.86x |
| `sparse-50` | flecs 0.332 | 1.31x | | `random-access` | bevy 11.071 | 1.06x |
| `sparse-90` | flecs 0.264 | 1.05x | | | | |
| `sparse-100` | flecs 0.254 | **1.01x** | | | | |
| `shapes-f32x2` | hecs 0.482 | 3.80x | | | | |

最窄的是 `sparse-100`（1.01x）、`sparse-90`（1.05x）与 `random-access`（1.06x）。

### 命中率：dynamecs 几乎没有查询建立成本

| | 1% | 10% | 50% | 90% | 100% | 摆幅 |
|---|---|---|---|---|---|---|
| **dynamecs** | 0.364 | 0.275 | 0.253 | 0.251 | 0.250 | **1.46x** |
| hecs | 0.656 | 0.477 | 0.541 | 0.515 | 0.506 | 1.30x |
| shipyard | 1.337 | 1.108 | 1.044 | 1.056 | 1.016 | 1.32x |
| bevy_ecs | 3.673 | 1.201 | 1.024 | 0.997 | 0.995 | 3.69x |
| legion | 1.484 | 0.574 | 0.547 | 0.535 | 0.533 | 2.78x |
| flecs | 8.754 | 1.021 | 0.332 | 0.264 | 0.254 | **34.5x** |
| specs | 96.030 | 12.642 | 4.608 | 3.706 | 3.585 | **26.8x** |

dynamecs 的 1.46x 摆幅里还包含「访问的实体少 100 倍」这项真实工作量差异，所以它的
**每次查询固定开销基本为零**。flecs / specs 1% 命中率的数字（8.8 / 96.0）几乎全是
查询建立与调度器开销——34.5 倍摆幅就是 archetype ECS 的签名。

建世界成本（`sparse-100`，ms）：baseline 0.08、hecs 0.44、specs 0.39、legion 0.49、
shipyard 0.88、bevy 1.17、**flecs 7.21**；dynamecs 的建世界成本记在别处（这条 bench
不测）。flecs 是 hecs 的 **16.6 倍**。

### 组件宽度：dynamecs 的 SIMD 优势在 f32x8 上腰斩

128 位 `addps` 一次覆盖 4 个 float，2-float 组件一次、4-float 两次、8-float 四次。
按此线性模型：

| dynamecs | 实测 | 线性模型 | 偏差 |
|---|---|---|---|
| `f32x2` | 0.127 | — | — |
| `f32x4` | 0.249 | 0.254 | −2% |
| `f32x8` | 0.686 | 0.508 | **+35%** |

`f32x4` 与模型吻合到 2%，`f32x8` 高出 35%——GHC NCG 没有 256 位 SIMD、组件宽于
8 个 float 就退回标量的代价。对 hecs 的领先从 3.80x / 4.14x 掉到 **1.86x**。
baseline 的 `f32x8/f32x4` 是 2.14，说明纯算术层面加宽确实接近线性；
dynamecs 的 2.76 是叠加了它自己的交错布局成本。

---

## 2. 规模扩展：1 K → 64 M

| 实体数 | baseline | **dynamecs** | hecs | bevy_ecs | shipyard | legion | flecs | specs |
|---|---|---|---|---|---|---|---|---|
| 1 000 | 0.129 | **0.115** | 0.499 | 1.033 | 4.878 | 0.451 | 1.973 | 21.798 |
| 10 000 | 0.146 | **0.159** | 0.537 | 0.554 | 4.807 | 0.304 | 0.409 | 4.628 |
| 100 000 | 0.194 | **0.166** | 0.547 | 0.507 | 4.862 | 0.303 | 0.260 | 2.815 |
| 1 000 000 | 0.191 | **0.167** | 0.545 | 0.497 | 4.857 | 0.295 | 0.233 | 2.616 |
| 4 000 000 | **0.254** | 0.506 | 0.592 | 0.574 | 4.903 | 0.384 | **0.317** | 2.640 |
| 16 000 000 | **0.555** | **0.639** | 0.882 | 0.881 | 4.970 | 0.645 | 0.689 | 2.780 |
| 32 000 000 | 0.677 | **0.668** | 0.767 | 0.931 | 6.248 | 0.673 | 0.735 | — |
| 64 000 000 | **0.644** | 0.683 | 0.924 | 0.938 | 5.099 | **0.669** | — | — |

**dynamecs 名次（只算 ECS 框架）：1 K–1 M 第 1、4 M 第 3、16 M/32 M 第 1、
64 M 第 2。**

4 M 是低谷：flecs（0.317）与 legion（0.384）更快，dynamecs 0.506。16 M/32 M 的
领先只有 0.8%（对 legion），在噪声边缘，不该读成「明显更快」。64 M 上 legion
（0.669）反超 2%。baseline（非 ECS）从 4 M 起全面反超，16 M 领先 15%——这是交错
布局的代价，§5 展开。

### 各段增速

| impl | 1K→10K | 10K→100K | 100K→1M | **1M→4M** | 4M→16M | 16M→32M | 32M→64M |
|---|---|---|---|---|---|---|---|
| baseline | 1.14x | 1.32x | 0.99x | 1.33x | 2.18x | 1.22x | 0.95x |
| **dynamecs** | 1.38x | 1.04x | 1.01x | **3.03x** | 1.26x | 1.05x | 1.02x |
| hecs | 1.08x | 1.02x | 1.00x | 1.09x | 1.49x | 0.87x | 1.21x |
| bevy_ecs | 0.54x | 0.92x | 0.98x | 1.16x | 1.53x | 1.06x | 1.01x |
| shipyard | 0.99x | 1.01x | 1.00x | 1.01x | 1.01x | 1.26x | 0.82x |
| legion | 0.67x | 1.00x | 0.97x | 1.30x | 1.68x | 1.04x | 0.99x |
| flecs | 0.21x | 0.64x | 0.90x | 1.36x | 2.17x | 1.07x | — |
| specs | 0.21x | 0.61x | 0.93x | 1.01x | 1.05x | — | — |

### 4 M 那道坎是一个台阶，不是一条斜坡——现在确认了

| dynamecs | 1 M | 4 M | 16 M | 32 M | 64 M |
|---|---|---|---|---|---|
| ns/entity | 0.167 | 0.506 | 0.639 | 0.668 | 0.683 |
| 每步增长 | — | **3.03x** | 1.26x | 1.05x | 1.02x |

**1 M → 4 M 一步跳 3.03 倍，之后每再翻一倍只涨 1–26%。** 工作集在 1 M 到 4 M
之间离开 L3（4 M 实体 × 2 泳道 × 4 字节 = 32 MB），越过后再放大 16 倍几乎不要钱。
**是台阶，不是斜坡**，32 M/64 M 把它钉住了：64 M 比 32 M 只贵 2%，比 4 M 只贵 35%。

总漂移（以 1 K 为 1.0）：dynamecs **5.9x**、baseline 5.0x、hecs 1.9x、
bevy 0.9x、shipyard 1.0x、legion 1.5x。注意 `<1.0x` 的几项不是「大世界更快」，
而是**小尺寸被固定成本主导**（bevy / specs / flecs 的 1 K 行测的是设置开销）。
所以**不要拿 1 K 做归一化基线**——那会系统性高估 dynamecs 的漂移、同时掩盖其他
框架的真实斜率。

---

## 3. 并行

1 M 实体，`position += velocity`，连续分块。

| chunks | ns/entity | speedup |
|---|---|---|
| 1（串行） | 0.274 | 1.00x |
| 2 | 0.143 | 1.92x |
| 4 | 0.097 | 2.82x |
| 6 | 0.097 | 2.82x |
| 8 | 0.092 | 2.98x |
| **12** | **0.080** | **3.43x** |

这一版 12 块最快（3.43x），4–8 块进入 ~0.09–0.10 的平台。**峰的位置不稳定**：
上一版峰值在 6 块（2.18x），这一版单调升到 12 块。更稳的读法是「4 块起进入平台，
加速比约 2.8–3.4x」，而不是「最优块数是 N」。12 核上封顶 ~3x 是带宽受限内核的
典型形状。

### 与其他框架自带的并行 API

| | ns/entity |
|---|---|
| **dynamecs（4–12 块）** | **0.080–0.097** |
| bevy_ecs `par_iter` | 0.216 |
| rust baseline（rayon，`parallel-100`） | 0.928 |
| shipyard（rayon，`parallel-100`） | 1.186 |

dynamecs 对 bevy 领先 **2.2–2.7x**。

**bare-rayon 那行不是库间对比。** 它每个 rep 都付 `par_chunks_mut` 的切分开销，
dynamecs 却把固定区间交给常驻线程。真正可比的框架数字是 bevy 的 0.216。

---

## 4. 哪些场景反转了排序

| 场景 | 谁好 | 谁差 |
|---|---|---|
| `sparse-1` | dynamecs 0.364 | specs 96.030（差 264 倍） |
| `sparse-100` | dynamecs 0.250 / flecs 0.254 | specs 3.585 |
| `shapes-f32x2` | dynamecs 0.127 | specs 12.597 |
| `shapes-f32x4` | dynamecs 0.249 | bevy 2.189 |
| `shapes-f32x8` | dynamecs 0.686 / hecs 1.275 | flecs 2.966、legion 2.398 |
| `random-access` | dynamecs 10.405 / bevy 11.071 | flecs 64.304、shipyard 36.244 |
| `lifecycle` | legion 26.377 / hecs 29.410 | **flecs 664.296**，比次差的 shipyard(56.658) 差 11.7 倍 |
| `many-archetypes` | shipyard 0.226 / hecs 0.261 | specs 2.433（差一个数量级） |

- **flecs 的摆幅全场最大。** `sparse-100` 0.254（第 1 梯队）与 `lifecycle` 664.3
  （末位）之间差 **2615 倍**。它是「命中率高时很强，churn 下绝对末位」。
- **shipyard 是双面性最强的。** `many-archetypes` 第一（0.226），`random-access`
  倒数第二（36.244，比 hecs 慢 2.2 倍、比 bevy 慢 3.3 倍）。
- **bevy 的 `shapes-f32x8` 比 `f32x4` 更快**（1.880 vs 2.189）——见 §0.3，
  这是可复现的布局效应，也是唯一在多列中「加宽反而变快」的框架。
- **legion 是 `lifecycle` 第一（26.377）**，也是 64 M 唯一快过 dynamecs 的框架
  （0.669 vs 0.683）；但 `shapes-f32x8` 是第三（2.398，比 hecs 慢 88%）。
- **specs 在 `sparse-1` 与 `many-archetypes` 上被甩开一个数量级**，但 `lifecycle`
  第四（38.369），比 bevy 与 shipyard 都快。

只跑一个 `pos_vel` 会把上面每一条都藏掉。

---

## 5. 两处不是同类比较

**`baseline` 不是 ECS。** 它是裸 `Vec` 循环，显示「算术本身要多少钱」。赢它没有
意义；离它远，就是拥有实体的代价。dynamecs 相对 baseline：`shapes-*` 快
5.4–6.9 倍、`sparse-*` 1.6–2.5 倍、`many-archetypes` 2.05 倍、`4 M` 1.99 倍、
`64 M` 1.06 倍；反过来 `random-access` 慢 15.4 倍、`lifecycle` **慢 550 倍**
（baseline 根本没有实体句柄）。这几个数不是「dynamecs 差」，是「两个东西测的
工作量不同」。

**布局没有固定。** Rust baseline 把每个泳道放各自数组（`pos[l * WORLD + i]`）；
dynamecs 把组件的 float 相邻存放（`pos[i*2]`、`pos[i*2+1]`）。交错正是让一条
`addps` 覆盖整个组件的前提，是设计本身，但这意味着 `shapes-f32xN` 同时比较了布局
和向量化。`f32x2` 的 6.5 倍差距**关于缓存行多于关于 ECS 设计，不该当作 ECS 优势
引用**。4 M 以上的行才是交错布局付代价的地方——§2 的 3.03x 台阶就是它的成本，
也是 baseline 从 4 M 起反超的原因。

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

可以放心用：

- **dynamecs 在 11 个基础场景里第一的有 9 个**，领先 1.01x（`sparse-100`）到
  4.14x（`shapes-f32x4`）；`lifecycle` 第 3、`many-archetypes` 第 5。
- **dynamecs 的查询建立成本基本为零**：`sparse-*` 摆幅 1.46x，对照 flecs 34.5x、
  specs 26.8x。
- **dynamecs 的规模表现：1 K–1 M 第一，4 M 第三，16 M/32 M 第一（领先 <1%），
  64 M 第二（legion 快 2%）。**
- **flecs 的固定成本/命中成本权衡**：`sparse-1` 8.754 → `sparse-100` 0.254
  （34.5 倍），建世界 16.6 倍于 hecs；但 `lifecycle` 664.3 是末位。
- **4 M 台阶而非斜坡**，32 M/64 M 保持平坦（dynamecs 3.03x 后 1.26/1.05/1.02，
  baseline 1.33x 后 2.18/1.22/0.95——两个模型同形，不是单一实现的 artifact）。
- **排序会反转**：shipyard 赢 `many-archetypes`、legion 赢 `lifecycle` 与 64 M、
  bevy 的 `f32x8` 快过 `f32x4`。

不要用：

- **任何非 rustc 1.95.x 构建的 bevy 数字**（§0.1，会低估 2–3 倍且不报错）。
- **把本表的 dynamecs `random-access`/`lifecycle`/`many-archetypes` 和旧版对比**
  （§0.2，口径变了）。
- **`scale-16M`/`32M` 上 dynamecs 与 legion 的 <1% 差**：噪声边缘。
- **`parallel-*` 的「最优块数」**：峰不稳定，只能说平台约 2.8–3.4x。

本文 §0.3–0.5 描述的缺陷都已修掉，对应的旧表已删除，不随仓库发布——一份已知有错、
但仍可被误读的数据集，留在仓库里弊大于利。想复现其中的问题，照着 §0.3–0.5 的描述
改代码即可。

---

## 8. 剩余项

已修：§0.3–0.5 全部；§0.1 已定位，并在 flake 与构建脚本两处固定。

仍待处理，按影响排序：

1. **查 `flecs` 的 64 M 段错误**（40 M 与 64 M SIGSEGV，32 M 正常）。它与
   `specs` 的 hibitset 2^24 上限都应写进 README/SCENARIOS.md，与两条真正的
   API 限制并列。
2. **`shapes-f64x2` 与 `dense`** 在 SCENARIOS.md 里定义了但没实现。
3. **legion 在 1.95/1.100 下的 `scale-1M` 反转**（0.459 vs 0.320，新版更快）：
   影响小于 bevy，但说明这个表对工具链敏感的不止一列，固定版本后应复核。
4. **`lifecycle` 与 `many-archetypes` 的两处真实劣势**（见 §1）：前者是 `despawn`
   遍历所有 store，后者是配对路径。都已有实测依据，但改它们属于设计变更
   （见 dynamecs 交接文档 2m / 六-6）。
5. 之后才是扩展：`maxps`/`minps` 的标量路径、256 位 SIMD、4/8 核的并行点以定位
   带宽拐点。

---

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
  ./scripts/build.sh all   # Rust 需要网络取 crate；HS 用 DYNAMECS_SRC=../dynamecs
  ./scripts/run.sh all     # CPU=6 RUNS=5，可覆盖
'
```

两个环境注意点：

- `~/.cache/nix` 不可写时，设 `XDG_CACHE_HOME=$PWD/.nix-cache`。
- 在 nix shell 之外构建 Rust 时，把 `CARGO_HOME` 指向工作区内目录（如
  `.cargo-home`，已被 gitignore）；`nix develop` 里不需要手动设。
