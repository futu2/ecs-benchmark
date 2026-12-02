# Results

2026-12-01。8 个实现（7 个框架 + 一个裸 `Vec` 基线），23 个场景，
`results/table.txt` 共 **161 个数据行**（加表头 162 行）。

单位是 **ns / 每个实际被访问的实体**，越低越好。`update_ns` 是查询耗时，
`build_ns` 是建世界耗时，分开报告——一个框架可以在一项上快、在另一项上慢。

**本表来自一次完整重采（load 全程 0.45 → 1.12），用 rustc 1.95.0 构建。**
工具链是硬约束，不是可以忽略的细节——见 §0.1。

---

## 0. 读之前必须知道的四件事

### 0.1 rustc 版本会单独打垮 bevy_ecs 这一列

这是本次最深的问题，也是唯一一个会**静默污染单列**而不改变其他列的效应。

同一个源码、同一台机器、同一 load 窗口，只换编译器：

| rustc | bevy `scale-1M` | bevy `sparse-100` | 其他 6 个框架 |
|---|---|---|---|
| **1.95.0** | **0.533** | 1.100 | 基准 |
| 1.99.1（flake 当前） | 1.838 | 1.408 | 不变 |
| 1.100.1（当前 shell） | 1.731 | 1.516 | 不变 |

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

**已固定**：`scripts/build.sh` 现在会检查 rustc 版本，非 1.95.x 直接拒绝并说明原因
（`ALLOW_ANY_RUSTC=1` 可放行）。历史基线也是 1.95 构建的，所以这条约束同时让新旧
数据可比。

`nix flake check` 通过，但**flake 的 devShell 提供的是 rustc 1.99.1**，也就是有问题的
那个版本。我没有在 flake 里换掉它，因为需要 `oxalica/rust-overlay` 拉到 1.95，而本机
网络取 tarball 会截断（`Truncated tar archive`）。所以现在的防线是构建脚本的版本
检查，不是 flake。**如果要让 `nix develop` 直接可用，需要先在能联网的环境里把
rust-overlay 加进 `flake.nix` 并锁到 1.95.0。**

### 0.2 `table.txt` 里 dynamecs 的 `scale-*` / `lifecycle` 曾整体偏高约 2 倍

旧表里 dynamecs 的规模行比实测高约 2 倍（`scale-1000000` 0.358 vs 实际 0.166），
其余行逐位复现。同一二进制在三个时刻给出两倍差距，用 load 解释不通。

它内部还自相矛盾：`ScaleBench` 的 1 M 是 0.358，而 `ParallelBench` 的单线程
`parallel-1`（同一个 `joinSimdN`、同样 1 M、同样 2 lane）是 0.179。**差 2 倍的两个
harness 不可能都对。** 重测后是 0.166 与 0.179，差 8%，矛盾消失。

旧表由此得出的「dynamecs 4 M 以上掉到第六」是错的。**实际是：1 K–1 M、16 M、
32 M、64 M 全场第一，只有 4 M 第三。**

### 0.3 `shapes-f32x8` 有三列其实在跑 `f32x4`

`bevy` / `shipyard` / `specs` 的 `run_shape` 只对 `"f32x2"` 单独处理，`_ =>` 分支
构建并查询 4 lane 组件。旧表里 bevy 的 `f32x4` 与 `f32x8` 是同一个数（2.1894）
就是证据。

已为三者补上真正的 `P8`/`V8`（`f32` + 七元组）与 8 lane 查询路径。修复后的比值
`f32x8 / f32x4`：

| | baseline | dynamecs | hecs | bevy_ecs | shipyard | legion | flecs | specs |
|---|---|---|---|---|---|---|---|---|
| 比值 | 2.00 | 2.76 | 1.22 | **0.92** | 1.26 | 1.87 | 1.53 | 1.02 |

bevy 的 0.92 是**三组重复测量均可复现**的真实现象，不是噪声：32 字节组件的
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
| `sparse-1` | 0.147 | **0.374** | 0.676 | 4.084 | 1.363 | 1.531 | 8.968 | 92.493 |
| `sparse-10` | 0.130 | **0.276** | 0.482 | 1.239 | 1.083 | 0.563 | 1.034 | 11.862 |
| `sparse-50` | 0.155 | **0.254** | 0.544 | 1.016 | 1.031 | 0.550 | 0.336 | 4.092 |
| `sparse-90` | 0.155 | **0.251** | 0.521 | 0.987 | 1.149 | 0.538 | 0.265 | 3.439 |
| `sparse-100` | 0.154 | **0.250** | 0.520 | 0.984 | 1.113 | 0.537 | 0.258 | 3.252 |
| `shapes-f32x2` | 0.821 | **0.127** | 0.489 | 1.235 | 1.083 | 0.567 | 1.045 | 11.959 |
| `shapes-f32x4` | 1.721 | **0.249** | 1.019 | 2.227 | 1.176 | 1.265 | 1.940 | 11.941 |
| `shapes-f32x8` | 3.681 | **0.686** | 1.300 | 1.820 | 1.485 | 2.378 | 2.959 | 11.844 |
| `random-access` | 0.688 | **5.443** | 16.527 | 11.089 | 35.228 | 14.776 | 59.421 | — |
| `lifecycle` | 0.073 | **8.110** | 29.136 | 57.921 | 60.173 | 27.258 | 648.633 | 34.711 |
| `many-archetypes` | 0.371 | **0.186** | 0.260 | 0.604 | 0.226 | 0.708 | — | 2.323 |

### dynamecs 的批量接口（不在上表，不可横向比较）

2026-12-02，dynamecs 加了两个批量入口（`getManyInto`、`insertMany`），本仓库的
`RandomBench` / `LifecycleBench` 现在各多打印一行。**这两行不能与其他框架对比**：
表里其他 7 个实现都没有"按一批 id 读/写"的入口，横向比较就变成比较 API 形状而
不是存储设计。它们的用途是回答"同样的工作换成批量接口要多少钱"。

| 场景 | 逐条接口 | 批量接口 | 变化 |
|---|---|---|---|
| `random-access` | 5.0 | **1.43** | **3.5x 更快** |
| `lifecycle` | 8.78 | 7.82 | 1.12x |

`random-access` 的 3.5x 几乎全部来自一件事：`getComponent` 先读稀疏槽位、再依赖
该值读稠密组件，两次读有依赖，循环里没有任何加载能同时在飞。批量版先把所有槽位
解析完（彼此独立），再读所有值，硬件就能重叠。100000 次乱序读取的拆解：

| 路径 | ns/lookup |
|---|---|
| `getComponent` 逐条 | 5.0 |
| 冻结稠密数组按 id 直读（下界，不是等价接口） | 0.73 |

也就是说 5.0 里约 **4.2 是那两次依赖的随机访存**，不是算术。批量接口拿回了其中的
3.5，剩下的差距是稀疏集设计的固有代价（要一次 id→slot 间接）。

`lifecycle` 只有 1.12x，因为那个 cycle 里 spawn 只占一半，despawn 是 `delete`
（已有 swap-remove，本来就便宜）。这个数字照实给出，不作整数美化。

`insertMany` 有个值得记的坑：它必须带 `INLINE`。不带时是多态的，调用点无法特化，
每次读写都走 `Unbox` 字典（装箱）——同一份源码 **21.5 ns/entity 而不是 4.8**，
而结果完全正确，只有计时能发现。已写进 haddock。

**dynamecs 十一个场景全部第一。** 对全场次优的领先：

| 场景 | 次优 | 领先 | | 场景 | 次优 | 领先 |
|---|---|---|---|---|---|---|
| `sparse-1` | hecs 0.676 | 1.81x | | `shapes-f32x4` | hecs 1.019 | **4.09x** |
| `sparse-10` | hecs 0.482 | 1.75x | | `shapes-f32x8` | hecs 1.300 | 1.89x |
| `sparse-50` | flecs 0.336 | 1.32x | | `random-access` | bevy 11.089 | 2.04x |
| `sparse-90` | flecs 0.265 | 1.05x | | `lifecycle` | legion 27.258 | 3.36x |
| `sparse-100` | flecs 0.258 | **1.03x** | | `many-archetypes` | shipyard 0.226 | **1.22x** |
| `shapes-f32x2` | hecs 0.489 | 3.85x | | | | |

最窄的是 `sparse-100`（1.03x）、`sparse-90`（1.05x）与 `many-archetypes`（1.22x）。

### 命中率：dynamecs 几乎没有查询建立成本

| | 1% | 10% | 50% | 90% | 100% | 摆幅 |
|---|---|---|---|---|---|---|
| **dynamecs** | 0.374 | 0.276 | 0.254 | 0.251 | 0.250 | **1.5x** |
| hecs | 0.676 | 0.482 | 0.544 | 0.521 | 0.520 | 1.3x |
| shipyard | 1.363 | 1.083 | 1.031 | 1.149 | 1.113 | 1.3x |
| bevy_ecs | 4.084 | 1.239 | 1.016 | 0.987 | 0.984 | 4.2x |
| legion | 1.531 | 0.563 | 0.550 | 0.538 | 0.537 | 2.9x |
| flecs | 8.968 | 1.034 | 0.336 | 0.265 | 0.258 | **35x** |
| specs | 92.493 | 11.862 | 4.092 | 3.439 | 3.252 | **28x** |

dynamecs 的 1.5x 摆幅里还包含「访问的实体少 100 倍」这项真实工作量差异，所以它的
**每次查询固定开销基本为零**。flecs / specs 1% 命中率的数字（9.0 / 92.5）几乎全是
查询建立与调度器开销——35 倍摆幅就是 archetype ECS 的签名。

建世界成本（`sparse-100`，ms）：baseline 0.06、hecs 0.45、legion 0.47、
specs 0.52、shipyard 0.76、bevy 1.12、**flecs 6.86**。flecs 是 hecs 的 **15 倍**。

### 组件宽度：dynamecs 的 SIMD 优势在 f32x8 上腰斩

128 位 `addps` 一次覆盖 4 个 float，2-float 组件一次、4-float 两次、8-float 四次。
按此线性模型：

| dynamecs | 实测 | 线性模型 | 偏差 |
|---|---|---|---|
| `f32x2` | 0.127 | — | — |
| `f32x4` | 0.249 | 0.254 | −2% |
| `f32x8` | 0.686 | 0.508 | **+35%** |

`f32x4` 与模型吻合到 2%，`f32x8` 高出 35%——GHC NCG 没有 256 位 SIMD、组件宽于
8 个 float 就退回标量的代价。对 hecs 的领先从 3.85x / 4.09x 掉到 **1.89x**。
baseline 的 `f32x8/f32x4` 恰好是 2.00，说明纯算术层面加宽确实是线性的；
dynamecs 的 2.76 是叠加了它自己的交错布局成本。

---

## 2. 规模扩展：1 K → 64 M

| 实体数 | baseline | **dynamecs** | hecs | bevy_ecs | shipyard | legion | flecs | specs |
|---|---|---|---|---|---|---|---|---|
| 1 000 | 0.126 | **0.118** | 0.503 | 1.103 | 4.863 | 0.653 | 1.978 | 20.555 |
| 10 000 | 0.147 | **0.158** | 0.537 | 0.564 | 4.812 | 0.478 | 0.413 | 4.217 |
| 100 000 | 0.192 | **0.166** | 0.542 | 0.508 | 4.859 | 0.464 | 0.261 | 2.394 |
| 1 000 000 | 0.195 | **0.166** | 0.535 | 0.496 | 4.859 | 0.459 | 0.234 | 2.200 |
| 4 000 000 | **0.254** | 0.499 | 0.585 | 0.572 | 4.902 | 0.496 | 0.318 | 2.204 |
| 16 000 000 | **0.553** | 0.627 | 0.890 | 0.803 | 5.090 | 0.651 | 0.684 | 2.197 |
| 32 000 000 | **0.631** | 0.660 | 0.772 | 0.842 | 4.908 | 0.661 | 0.727 | — |
| 64 000 000 | **0.649** | 0.665 | 0.928 | 0.857 | 4.929 | 0.675 | — | — |

**dynamecs 名次（只算 ECS 框架）：1 K 第 1、10 K 第 1、100 K 第 1、1 M 第 1、
4 M 第 3、16 M 第 1、32 M 第 1、64 M 第 1。**

唯一低谷是 4 M，被 flecs（0.318）与 legion（0.496）超过。16 M/32 M/64 M 领先
legion 4–5%，在噪声边缘，不该读成「dynamecs 明显更快」。baseline（非 ECS）从
4 M 起反超并在 64 M 领先 2.4%——这是交错布局的代价，§5 展开。

### 各段增速

| impl | 1K→10K | 10K→100K | 100K→1M | **1M→4M** | 4M→16M | 16M→32M | 32M→64M |
|---|---|---|---|---|---|---|---|
| baseline | 1.17x | 1.30x | 1.02x | 1.30x | 2.18x | 1.14x | 1.03x |
| **dynamecs** | 1.34x | 1.05x | 1.00x | **3.01x** | 1.26x | 1.05x | 1.01x |
| hecs | 1.07x | 1.01x | 0.99x | 1.09x | 1.52x | 0.87x | 1.20x |
| bevy_ecs | 0.51x | 0.90x | 0.98x | 1.15x | 1.41x | 1.05x | 1.02x |
| shipyard | 0.99x | 1.01x | 1.00x | 1.01x | 1.04x | 0.96x | 1.00x |
| legion | 0.73x | 0.97x | 0.99x | 1.08x | 1.31x | 1.02x | 1.02x |
| flecs | 0.21x | 0.63x | 0.90x | 1.36x | 2.15x | 1.06x | — |
| specs | 0.21x | 0.57x | 0.92x | 1.00x | 1.00x | — | — |

### 4 M 那道坎是一个台阶，不是一条斜坡——现在确认了

| dynamecs | 1 M | 4 M | 16 M | 32 M | 64 M |
|---|---|---|---|---|---|
| ns/entity | 0.166 | 0.499 | 0.627 | 0.660 | 0.665 |
| 每步增长 | — | **3.01x** | 1.26x | 1.05x | **1.01x** |

**1 M → 4 M 一步跳 3.01 倍，之后每再翻一倍只涨 1–26%。** 工作集在 1 M 到 4 M
之间离开 L3（4 M 实体 × 2 泳道 × 4 字节 = 32 MB），越过后再放大 16 倍几乎不要钱。
**是台阶，不是斜坡**，32 M/64 M 把它钉住了：64 M 比 32 M 只贵 1%，比 4 M 只贵 33%。

总漂移（以 1 K 为 1.0）：dynamecs **5.6x**、baseline 5.2x、hecs 1.8x、
bevy 0.8x、shipyard 1.0x、legion 1.0x。注意 `<1.0x` 的几项不是「大世界更快」，
而是**小尺寸被固定成本主导**（bevy / specs / flecs 的 1 K 行测的是设置开销）。
所以**不要拿 1 K 做归一化基线**——那会系统性高估 dynamecs 的漂移、同时掩盖其他
框架的真实斜率。

---

## 3. 并行

1 M 实体，`position += velocity`，连续分块。

| chunks | ns/entity | speedup |
|---|---|---|
| 1（串行） | 0.179 | 1.00x |
| 2 | 0.160 | 1.12x |
| 4 | 0.093 | 1.92x |
| **6** | **0.082** | **2.18x** |
| 8 | 0.104 | 1.72x |
| 12 | 0.100 | 1.79x |

峰值在 6 块（2.18x）。但**这条曲线的峰不稳定**：三次采集里 6 块分别是
0.077 / 0.083 / 0.082 而 8 块是 0.101 / 0.101 / 0.104——注意 6 块**低于** 8 块，
这在加速比曲线上本不该出现（更少的分块、更快）。更稳的读法是「4 块起进入
~0.09–0.10 的平台，加速比封顶约 1.7–2.2x」，而不是「最优块数是 6」。
12 核上封顶 ~2x 是带宽受限内核的典型形状：核数不再是限制。

### 与其他框架自带的并行 API

| | ns/entity |
|---|---|
| **dynamecs（4–12 块）** | **0.082–0.104** |
| bevy_ecs `par_iter` | 0.219 |
| rust baseline（rayon，`parallel-100`） | 0.933 |
| shipyard（rayon，`parallel-100`） | 1.178 |

dynamecs 对 bevy 领先 **2.1–2.7x**。

**bare-rayon 那行不是库间对比。** 它每个 rep 都付 `par_chunks_mut` 的切分开销，
dynamecs 却把固定区间交给常驻线程。真正可比的框架数字是 bevy 的 0.219。

---

## 4. 哪些场景反转了排序

| 场景 | 谁好 | 谁差 |
|---|---|---|
| `sparse-1` | hecs 0.676 | specs 92.493（差 137 倍） |
| `sparse-100` | dynamecs 0.250 / flecs 0.258 | specs 3.252 |
| `shapes-f32x2` | dynamecs 0.127 | specs 11.959 |
| `shapes-f32x4` | dynamecs 0.249 | bevy 2.227 |
| `shapes-f32x8` | dynamecs 0.686 / hecs 1.300 | flecs 2.959、legion 2.378 |
| `random-access` | bevy 11.089 / legion 14.776 | flecs 59.421、shipyard 35.228 |
| `lifecycle` | dynamecs 8.110 / legion 27.258 | **flecs 648.633**，比次差的 shipyard(60.173) 差 10.8 倍 |
| `many-archetypes` | dynamecs 0.186 / shipyard 0.226 | specs 2.323（差一个数量级） |

- **flecs 的摆幅全场最大。** `sparse-100` 0.258（第 1 梯队）与 `lifecycle` 648.6
  （末位）之间差 **2514 倍**。它是「命中率高时很强，churn 下绝对末位」。
- **shipyard 是双面性最强的。** `many-archetypes` 第二（0.226），`random-access`
  倒数第二（35.228，比 hecs 慢 2.1 倍、比 bevy 慢 3.2 倍）。
- **bevy 的 `shapes-f32x8` 比 `f32x4` 更快**（1.820 vs 2.227）——见 §0.3，
  这是可复现的布局效应，也是唯一在多列中「加宽反而变快」的框架。
- **legion 的 `lifecycle` 第二（27.258）**，仅次于 dynamecs；但 `shapes-f32x8`
  第三（2.378，比 hecs 慢 83%）。
- **specs 在 `sparse-1` 与 `many-archetypes` 上被甩开一个数量级**，但 `lifecycle`
  第三（34.711），比 bevy 与 shipyard 都快 40%。

只跑一个 `pos_vel` 会把上面每一条都藏掉。

---

## 5. 两处不是同类比较

**`baseline` 不是 ECS。** 它是裸 `Vec` 循环，显示「算术本身要多少钱」。赢它没有
意义；离它远，就是拥有实体的代价。dynamecs 相对 baseline：`shapes-*` 0.19–0.22
（**快 4.6–5.3 倍**）、`many-archetypes` 0.50、`sparse-*` 1.62–2.54、
`random-access` 7.91、`lifecycle` **111 倍**、`4 M` 1.96、`64 M` 1.02。

**布局没有固定。** Rust baseline 把每个泳道放各自数组（`pos[l * WORLD + i]`）；
dynamecs 把组件的 float 相邻存放（`pos[i*2]`、`pos[i*2+1]`）。交错正是让一条
`addps` 覆盖整个组件的前提，是设计本身，但这意味着 `shapes-f32xN` 同时比较了布局
和向量化。`f32x2` 的 5.3 倍差距**关于缓存行多于关于 ECS 设计，不该当作 ECS 优势
引用**。4 M 以上的行才是交错布局付代价的地方——§2 的 3.01x 台阶就是它的成本，
也是 baseline 从 4 M 起反超的原因。

---

## 6. 测量陷阱（每条都先给出过错误答案）

**rustc 版本。** §0.1：1.99.1 / 1.100.1 让 bevy 的查询场景慢 1.5–3.5 倍，
其他六个框架不受影响。已加构建期检查。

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

- **dynamecs 在全部 11 个基础场景第一**，领先 1.03x（`sparse-100`）到
  4.09x（`shapes-f32x4`）。
- **dynamecs 的查询建立成本基本为零**：`sparse-*` 摆幅 1.5x，对照 flecs 35x、specs 28x。
- **dynamecs 除 4 M 外全部规模档第一**（4 M 被 flecs、legion 超过）。
- **flecs 的固定成本/命中成本权衡**：`sparse-1` 8.968 → `sparse-100` 0.258
  （35 倍），建世界 15 倍于 hecs；但 `lifecycle` 648.6 是末位。
- **4 M 台阶而非斜坡**，32 M/64 M 保持平坦（dynamecs 3.01x 后 1.26/1.05/1.01，
  baseline 1.30x 后 2.18/1.14/1.03——两个模型同形，不是单一实现的 artifact）。
- **排序会反转**：shipyard 赢 `many-archetypes`、bevy 赢 `random-access`、
  legion 与 specs 在 `lifecycle` 上胜过大半框架。

不要用：

- **任何非 rustc 1.95.x 构建的 bevy 数字**（§0.1，会低估 2–3 倍且不报错）。
- **`scale-16M`/`32M`/`64M` 上 dynamecs 与 legion 的 1–5% 差**：噪声边缘。
- **`parallel-*` 的「最优块数」**：峰不稳定，只能说平台约 1.7–2.2x。

本文 §0.2–0.5 描述的缺陷都已修掉，对应的旧表已删除，不随仓库发布——一份已知有错、
但仍可被误读的数据集，留在仓库里弊大于利。想复现其中的问题，照着 §0.2–0.5 的描述
改代码即可。

---

## 8. 剩余项

已修：§0.2–0.5 全部；§0.1 已定位并加构建期检查。

仍待处理，按影响排序：

1. **把 rustc 1.95.0 固定进 flake**。当前 `nix develop` 给 1.99.1，也就是会让 bevy
   变慢的那个版本；防线只在 `scripts/build.sh` 里。办法是加 `oxalica/rust-overlay`
   锁 1.95.0，本机网络取 tarball 会截断，需要换环境。
2. **查 `flecs` 的 64 M 段错误**（40 M 与 64 M SIGSEGV，32 M 正常）。它与
   `specs` 的 hibitset 2^24 上限都应写进 README/SCENARIOS.md，与两条真正的
   API 限制并列。
3. **`shapes-f64x2` 与 `dense`** 在 SCENARIOS.md 里定义了但没实现。
4. **legion 在 1.95/1.100 下的 `scale-1M` 反转**（0.459 vs 0.320，新版更快）：
   影响小于 bevy，但说明这个表对工具链敏感的不止一列，固定版本后应复核。
5. 之后才是扩展：`maxps`/`minps` 的标量路径、256 位 SIMD、4/8 核的并行点以定位
   带宽拐点。

---

## 附：`nix flake check`

通过（默认与 `--all-systems`）。

```
$ nix flake check --all-systems
checking flake output 'devShells'...
  devShells.x86_64-linux.default    → /nix/store/k4phmk87…-nix-shell.drv
  devShells.aarch64-linux.default   → /nix/store/iw6yszys…-nix-shell.drv
checking flake output 'formatter'...
  formatter.x86_64-linux            → /nix/store/nwf78hyd…-alejandra-4.1.0.drv
  formatter.aarch64-linux           → /nix/store/jwjyf64h…-alejandra-4.1.0.drv
all checks passed!
```

注意 flake 检查通过**不代表工具链可用**：它只验证求值，而 devShell 里是 rustc
1.99.1（§0.1 的问题版本）。

两个环境注意点：

- `~/.cache/nix` 不可写，直接跑会失败于
  `error: opening lock file ".../fetcher-locks/….lock": Read-only file system`。
  设 `XDG_CACHE_HOME=$PWD/.nix-cache` 绕过（该目录未留在仓库中）。
- 构建 Rust 侧需要把 `CARGO_HOME` 指向工作区内的 `.cargo`（`~/.cargo` 只读），
  并把 `cc` 与 `ar` 放进 `PATH`：

```bash
export CARGO_HOME=$PWD/.cargo
export PATH=<rust-1.95>/bin:<gcc-wrapper>/bin:<binutils-wrapper>/bin:$PATH
rustc --version    # 必须是 1.95.x，否则 scripts/build.sh 会拒绝
cargo build --release --offline --manifest-path rust/Cargo.toml
```
