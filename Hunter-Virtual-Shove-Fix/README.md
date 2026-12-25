# 修复 Hunter 被虚推秒杀的 BUG

**l4d2_virtual_shove_guard — Hunter/Jockey 虚推硬直守卫**

[English](English/) | [简体中文](简体中文版/)

---

## 项目简介

本修复包开源 `l4d2_virtual_shove_guard`（v1.1.0）：修复高 tick 服务器上，Hunter 在落地/飞扑收尾阶段被生还者右键“虚推”连续命中，最终累计触发 250 伤害而秒杀的引擎 BUG。

同时保留一个实验性实现 `（没必要使用）l4d2_hunter_lunge_shove_fix`（v1.0.1）作为技术参考；它从更底层的 `OnLungedInto` 调用点做去重，但最终没有采用，原因见下文。

> 推荐使用：**`l4d2_virtual_shove_guard`**。  
> 它不需要 gamedata，也不直接使用 DHook detour，只依赖 Left4DHooks；效果与底层去重方案几乎一致，部署和维护都更简单。

---

## 插件清单

| 插件 | 版本 | 状态 | 说明 |
|---|---|---|---|
| [l4d2_virtual_shove_guard](<简体中文版/l4d2_virtual_shove_guard/>) | 1.1.0 | **最终采用** | 在 `OnShovedBySurvivor` 入口拦截硬直期重复虚推；放行第一次虚推、实推与营救；提供播报信号 forward；无 gamedata / DHook。 |
| [（没必要使用）l4d2_hunter_lunge_shove_fix](<（没必要使用）l4d2_hunter_lunge_shove_fix/>) | 1.0.1 | 技术参考，不推荐 | DHook `OnLungedInto` 去重 + Post latch；需要 gamedata 和 DHook；本包只验证了 Linux gamedata。 |

---

## BUG 原理

这个 BUG 是纯引擎逻辑问题：即使服务器不安装任何插件，在高 tick 下也已经可以复现。核心在于 **`IsLunging()` 的语义把“实际正在 lunge”与“落地后的冷却计时”混在了一起**。

### 1. `CLunge::IsActive()` 把冷却计时计入 `IsLunging()`

`z_lunge_cooldown` 默认值 `0.1` 秒。Hunter 的 lunge 结束时，`CLunge::UpdateAbility()` 会执行：

```cpp
EndLunge();                                // m_isLunging = false
m_cooldownTimer.Start(ZombieLungeCooldown); // 开始 0.1s 冷却
owner->OnLungeEnd();                       // m_isAttemptingToPounce = false
```

但服务端的 `CLunge::IsActive()` 是：

```cpp
return m_isLunging || (m_cooldownTimer.HasStarted() && !m_cooldownTimer.IsElapsed());
```

`CTerrorPlayer::IsLunging()` 直接返回这个结果。于是 Hunter 落地、`EndLunge` 之后：

| 状态 | 值 |
|---|---|
| 实际 `m_isLunging` | `false` |
| `m_isAttemptingToPounce` | `false` |
| 服务端 `IsLunging()` | **`true`**（直到 cooldown 结束） |

客户端 `CLunge::IsActive()` 只看 `m_isLunging`，不包含 cooldown，因此这里存在服务端与客户端的状态语义差异。这个 `IsLunging()` 是一个“能力仍处于活跃/收尾窗口”的宽泛判定，并不是“物理上正在 lunge”的精确判定。

### 2. 非扑击碰撞分支在每个移动 tick 反复调用 `OnLungedInto`

`CTerrorGameMovement::HandleCustomCollision()` 在 Hunter 与生还者碰撞时先判断：

```cpp
if ( IsA(ZOMBIE_HUNTER) && IsLunging() )
```

随后根据 `!IsAttemptingToPounce()` 进入**非扑击分支**，调用：

```text
CTerrorPlayer::OnLungedInto(CTerrorPlayer *victim)
  → OnLungedInto 中 attempting == false
  → victim->OnShovedByLunge(this, stagger)
  → 幸存者 IsShoving() && Hunter 在 FOV 内
  → OnShovedBySurvivor(...)
```

问题在于：

- `IsLunging()` 因 cooldown 仍为 `true`；
- 实际 `m_isLunging == false`、`m_isAttemptingToPounce == false`；
- 只要碰撞持续存在，`HandleCustomCollision()` 每个移动 tick 都会再次走这条路径。

### 3. 高 tick 把重复调用放大成 4~5 次 shove

- `CTerrorGameMovement::ProcessMovement()` 每个玩家移动 tick 都会清空 `m_pushedPlayers`；
- 同一生还者对同一 Hunter，一个 tick 最多触发一次 `OnLungedInto`；
- 因此 0.1 秒 cooldown 内的虚推次数大致是 `tickrate × 0.1`：
  - 128 tick：约 12~13 次；
  - 100 tick：约 10~11 次；
  - 64 tick：约 6 次。
- 生还者只需要按住右键、保持面向 Hunter，就能在这 0.1 秒里触发远远超过阈值的虚推次数。

### 4. `m_shoveTimes` 累计达到阈值后触发 250 DMG_CLUB

`CTerrorPlayer::OnShovedBySurvivor()` 没有对 `IsStaggering()` 做早退。每次调用都会：

```cpp
m_shoveTimes.AddToTail(gpGlobals->curtime);
if (m_shoveTimes.Count() >= m_shoveMaxCount)
{
    CTakeDamageInfo damageInfo(this, survivor, 250.0f, DMG_CLUB);
    ...
}
```

其中：

- `m_shoveMaxCount` 在初始化时随机为 **4~5**（`z_exploding_shove_min` / `z_exploding_shove_max` 默认 4/5）；
- `z_exploding_shove_interval` 默认 10 秒，0.1 秒内的多次调用全部计入；
- 250 HP 的 Hunter 一旦累计达到阈值，就会被 250 `DMG_CLUB` 直接击杀。

所以 BUG 的本质不是“第一下虚推”，而是：

> **cooldown 期间 `IsLunging()` 仍为 true，使非扑击碰撞分支每 tick 重复进入 `OnShovedByLunge → OnShovedBySurvivor`，在硬直建立后仍继续累计 `m_shoveTimes`，最终触发 250 秒杀。**

---

## 为什么这个虚推不走常规的虚推防控/检测路径

常规 Hunter deadstop / 推停检测与防推逻辑，通常依赖以下条件之一：

1. `player_shoved` 事件触发时，`m_isAttemptingToPounce != 0`（正在扑击/空中的 Hunter）；
2. 真实的 M2/枪托命中，经 `CTerrorWeapon::OnHit` → `L4D2_OnEntityShoved` 进入；
3. 防推插件以 `ability_use(ability_lunge)`、离地/落地窗口或 `m_isAttemptingToPounce` 为状态机建模。

本 BUG 的虚推发生在：

```text
CTerrorGameMovement::HandleCustomCollision (非扑击分支)
  attempting = 0
  actual m_isLunging = 0
  IsLunging() = 1（仅因为 CLunge::IsActive() 把 m_cooldownTimer 算入）
```

它虽然最终仍会执行 `OnShovedByLunge → player_shoved → OnShovedBySurvivor`，但：

- 不满足 `m_isAttemptingToPounce != 0` 的常规 Hunter deadstop 判据；
- 不是真实 `CTerrorWeapon::OnHit` 命中；
- 也不在常规扑击/空中状态机窗口内。

因此，**大部分技能检测/播报插件不会把它识别为一次普通的 Hunter 虚推，也不会播报**；只针对扑击/离地窗口建模的防推插件也未必能覆盖这个 cooldown 尾部。

`l4d2_virtual_shove_guard` 选择在引擎统一的 `L4D_OnShovedBySurvivor` 入口处理：

- 不依赖 `m_isAttemptingToPounce` 或 `IsLunging()` 语义；
- 用 `L4D2_OnEntityShoved` 区分实推与虚推；
- 根据引擎硬直状态拦截重复虚推。

因此它可以覆盖这条非典型路径。

---

## 信号支持：让播报插件可以播报这个虚推

`l4d2_virtual_shove_guard` 本身不负责聊天播报、MVP 统计或第三方技能检测；它提供的是一个**显式信号**：

```sourcepawn
forward void l4d2_virtual_shove_guard_OnVirtualShoveAllowed(int attacker, int victim);
```

### 触发条件

仅在以下条件同时满足时触发：

- guard 已启用（`l4d2_virtual_shove_guard_enable=1`）；
- `attacker` 是生还者，`victim` 是 Hunter/Jockey；
- 本次不是实推（没有 `L4D2_OnEntityShoved` 实推标记）；
- `victim` 当前不处于引擎硬直状态（`IsVictimStaggered` 为 false）；
- 在 guard 返回 `Plugin_Continue`、引擎真正执行 `OnShovedBySurvivor` **之前**触发；
- 被 `Plugin_Handled` 拦截的重复虚推（`BLOCK`）不触发；实推、营救不触发。

### 消费者必须做 Post / PostHandled 确认

forward 仅表示“guard 放行了一次虚推”，并不保证后续没有其他防推插件把它拦下。因此播报/检测插件应：

```sourcepawn
// 1. 收到 guard 信号：只排队，不立即播报
public void l4d2_virtual_shove_guard_OnVirtualShoveAllowed(int attacker, int victim)
{
    // enqueue pending Hunter deadstop for (attacker, victim)
}

// 2. 引擎实际执行完 OnShovedBySurvivor 后才确认播报/计分
public void L4D_OnShovedBySurvivor_Post(int client, int victim, const float vecDir[3])
{
    // confirm pending deadstop
}

// 3. 被其他防推插件拦截时取消，避免误报
public void L4D_OnShovedBySurvivor_PostHandled(int client, int victim, const float vecDir[3])
{
    // cancel pending deadstop
}
```

### 与 All_round_record 的关系

- `All_round_record` v1.8.0+ 已实现同名 public 回调，会：
  - 接收 `l4d2_virtual_shove_guard_OnVirtualShoveAllowed`；
  - 过滤存活 Hunter、`m_isAttemptingToPounce == 0`、`m_pounceVictim <= 0`；
  - 排队并在 `L4D_OnShovedBySurvivor_Post` 确认后按一次 deadstop 播报/计分/MVP；
  - 被 `PostHandled` 取消时不播报。
- 这不是硬依赖：guard 可以在没有 AR 的情况下独立工作；AR 也可以在没有 guard 时正常工作，只是不会收到这条非典型虚推的信号。
- 其他技能检测/播报插件如果希望播报这类虚推，可以订阅同一个 forward，并遵循 Post/PostHandled 确认模式。**guard 不修改这些插件的内部逻辑，也不强制其播报。**

---

## 最终方案：`l4d2_virtual_shove_guard`

### 工作方式

1. 通过 `L4D2_OnEntityShoved` 标记真实 M2/枪托推击；
2. 在 `L4D_OnShovedBySurvivor` pre-forward 中：
   - 实推：直接放行；
   - 目标当前处于硬直（`m_staggerTimer` 已启动，或空中排队硬直 `m_staggerDist > 0` 且 timer 未启动）：`Plugin_Handled` 拦截；
   - 否则：放行，并触发 `l4d2_virtual_shove_guard_OnVirtualShoveAllowed` 信号。

### 为什么有效

- 第一条虚推被放行后，引擎在 `OnShovedBySurvivor` 内为 Hunter 设置硬直；
- 后续每 tick 的重复虚推在进入 `OnShovedBySurvivor` 前被 guard 拦截，无法继续累计 `m_shoveTimes`；
- 因而不需要修改 `z_lunge_cooldown`、`IsLunging()` 或引擎动画/扑击逻辑；
- 不设“被推后 N 秒内都算硬直”的伪造时间窗；硬直一旦被 `CancelStagger` 清除，guard 立即放行下一次合法推击。

### 优点

- **无 gamedata、无 DHook detour**：只使用 Left4DHooks 的 pre-forward，没有引擎函数签名维护成本；
- 跨平台部署简单，Linux/Windows 都只依赖 Left4DHooks；
- 对排队扑击、反击虚推、控制链没有干预；
- 第一条虚推正常执行，保留引擎原生硬直与后续播报信号；
- 实推、枪托、营救始终放行。

### 已知边界

- 第一次虚推仍然会执行；guard 的设计目标是阻止“重复虚推累计到 250”，而不是禁止第一下虚推；
- 拦截依赖引擎在第一次虚推后建立硬直状态；如果未来引擎修改导致首次虚推不再产生硬直，需要重新评估；
- 不处理 `HandleCustomCollision` 在调用 `OnLungedInto` 之前的重复推挤（`TryOtherPlayerMove`）；它不会造成 250 或重复播报。

---

## 参考方案：`l4d2_hunter_lunge_shove_fix`

该插件放在 `（没必要使用）l4d2_hunter_lunge_shove_fix/`，仅作为技术参考，不推荐生产使用。

### 它的修复方式

- 通过 DHook pre-detour `CTerrorPlayer::OnLungedInto`；
- `m_isAttemptingToPounce=1` 的排队扑击路径始终放行；
- 非 attempting 的第一条 `OnLungedInto` 放行，让引擎正常执行一次虚推；
- 在 `L4D_OnShovedBySurvivor_Post` 确认“一次 Hunter shove 实际发生”后设置 latch；
- 同周期后续重复的 `OnLungedInto` 直接 `MRES_Supercede`，不再进入 `OnShovedByLunge`；
- latch 在 `ability_use(ability_lunge)`、回合/地图切换、重生、死亡、断线时复位。

它确实能在更早的调用点去掉重复虚推，避免重复 `player_shoved` 事件和 guard 的 `BLOCK` 日志。

### 为什么最终不采用

1. **外部效果几乎一致**  
guard 已经是“第一下放行 + 硬直 + 后续拦截 + 信号”；本插件只是把重复拦截提前到 `OnLungedInto`。在 BUG 场景中，第一条虚推依然满足 `attempting=0 / actualLunge=0`，并没有变成常规 `attempting=1` 扑击虚推；常规播报插件仍然不会自动播报，依然需要信号/播报端适配。

2. **需要 gamedata 和 DHook**  
   必须为 `CTerrorPlayer::OnLungedInto` 维护引擎函数签名，并引入 DHooks pre-detour。与 guard 仅使用 Left4DHooks 的 `L4D_OnShovedBySurvivor` / `L4D2_OnEntityShoved` forward 相比，部署门槛、签名失效风险、跨平台验证成本都更高。

3. **与现有 detour 存在耦合**  
   `All_round_record` 的 `CLunge::HandleCustomCollision` detour 会通过 `SDKCall` 再次调用 `OnLungedInto`。在这种调用路径下，DHooks 传入的 `hParams` / `hReturn` 可能是 `INVALID_HANDLE(0)`，v1.0.0 因此触发过 `Invalid Handle 0`；v1.0.1 改为完全不读取 pre 的 `hParams` / `hReturn` 才规避。虽然问题已修复，但它说明了额外 detour 会带来更多的交互面和失效模式。

4. **本包只验证了 Linux gamedata**  
`l4d2_hunter_lunge_shove_fix` 的 gamedata 在本修复包中**只验证了 Linux 签名**；Windows 签名未在该插件上单独验证，不建议直接用于 Windows 生产服务器。guard 没有 gamedata，不存在该平台验证负担。

5. **更简单的方案已经满足需求**  
   `l4d2_virtual_shove_guard` 代码更短、依赖更少、行为更容易审计，且已经覆盖了“第一下正常 + 重复不累计 250 + 播报信号”这三个目标。因此将本插件归档为“没必要使用”，保留源码和验证日志供研究。

---

## 支持环境与依赖

### `l4d2_virtual_shove_guard`

- Left 4 Dead 2 专用服务器（Linux 已实际验证；Windows 依赖相同 SourceMod/Left4DHooks API，但本包未单独实测）
- SourceMod 1.11+（推荐 1.12+）
- MetaMod:Source 1.11+
- **Left4DHooks**：必需（使用 `L4D_OnShovedBySurvivor`、`L4D2_OnEntityShoved` 系列 forward）
- 本插件不直接使用 DHooks detour，也不使用 gamedata；Left4DHooks 自身的运行环境依赖（如 DHooks/SDKHooks）按其安装要求准备即可
- 不硬依赖 `All_round_record`；若使用 AR v1.8.0+，可自动消费 guard 的虚推信号

### `（没必要使用）l4d2_hunter_lunge_shove_fix`（仅参考）

- 额外需要 DHooks + 本插件 gamedata；仅 Linux 验证
- 与 guard 可同时加载但功能冗余；不建议生产部署
- 需要 `CTerrorPlayer::OnLungedInto` 签名，适合 2155/2243 Linux 环境参考

---

## 安装

### 推荐：只安装 `l4d2_virtual_shove_guard`

将对应语言目录中的 `left4dead2` 合并到服务器根目录（以下以简体中文版为例）：

```text
left4dead2/addons/sourcemod/plugins/l4d2_virtual_shove_guard.smx
left4dead2/addons/sourcemod/scripting/l4d2_virtual_shove_guard.sp
left4dead2/cfg/sourcemod/l4d2_virtual_shove_guard.cfg
```

- 确保服务器已加载 Left4DHooks；
- 配置文件使用 SourceMod `AutoExecConfig` 的默认路径 `cfg/sourcemod/`；首次加载时若文件缺失会自动生成；
- 如果你的服务器仍保留旧路径 `cfg/All_round_cfg/All_round_auto_cfg/Fix/` 下的配置文件，请移动到 `cfg/sourcemod/` 或删除，让插件按默认路径重新生成；
- 也可直接使用 `sm_cvar` 或修改 cfg 中的 cvar：
  - `l4d2_virtual_shove_guard_enable`（默认 `1`）
  - `l4d2_virtual_shove_guard_debug`（默认 `0`）

### 不推荐：`l4d2_hunter_lunge_shove_fix`

仅用于研究/测试时，再把该目录中的 `left4dead2` 合并到服务器：

```text
left4dead2/addons/sourcemod/plugins/l4d2_hunter_lunge_shove_fix.smx
left4dead2/addons/sourcemod/scripting/l4d2_hunter_lunge_shove_fix.sp
left4dead2/addons/sourcemod/gamedata/l4d2_hunter_lunge_shove_fix.txt
left4dead2/cfg/sourcemod/l4d2_hunter_lunge_shove_fix.cfg
```

需要 DHooks 和 Linux gamedata；Windows 未验证。配置同样使用 SourceMod 默认路径 `cfg/sourcemod/`。

---

## 目录结构

```text
Hunter-Virtual-Shove-Fix/
├── README.md
├── LICENSE
├── THIRD_PARTY_NOTICES.md
├── .gitattributes
├── English/
│   ├── README.md
│   └── l4d2_virtual_shove_guard/
│       ├── README.md
│       └── left4dead2/
├── 简体中文版/
│   ├── README.md
│   └── l4d2_virtual_shove_guard/
│       ├── README.md
│       └── left4dead2/
└── （没必要使用）l4d2_hunter_lunge_shove_fix/
    ├── README.md
    └── left4dead2/
```

---

## 验证与调试

### guard 调试日志

```text
sm_cvar l4d2_virtual_shove_guard_debug 1
```

复现原 BUG 场景（高 tick 下 Hunter 极限飞扑/落地，生还者按住右键面向 Hunter）时，预期：

```text
[VSGuard] ALLOW virtual shove | ... attempting=0 | reason=not_staggered
[VSGuard] BLOCK virtual shove | ... attempting=0 | reason=stagger
[VSGuard] BLOCK virtual shove | ...
...
```

- 第一条虚推 `ALLOW`，Hunter 进入硬直；
- 后续重复虚推 `BLOCK`，不再累计 250；
- 实推应出现 `[VSGuard] REAL-ALLOW real shove ...`；
- 若接入 AR v1.8.0+，同一场景应只产生一次虚推 deadstop 播报/计分。

### 参考插件的预期日志（仅研究）

```text
[LungeShoveFix] ALLOW attempting | hunter=Hunter(2) actualLunge=1
[LungeShoveFix] ALLOW first | hunter=Hunter(2) attempting=0 actualLunge=0 age=0.00
[LungeShoveFix] latch set | hunter=Hunter(2) shover=Easy(1)
[LungeShoveFix] SKIP duplicate | hunter=Hunter(2) attempting=0 actualLunge=0 age=0.01
...
```

这组日志说明：

- 去重确实生效；
- 但第一条虚推仍然是 `attempting=0 / actualLunge=0`，并没有走常规扑击检测路径；
- guard 单独使用时已经能实现几乎相同的外部结果，因此最终采用 guard。

---

## 已知边界与兼容性

1. 第一次虚推保留并正常执行，这是有意设计：保留引擎原生硬直，避免破坏后续正常的推停/控制语义；
2. guard 通过 `L4D_OnShovedBySurvivor` 拦截重复虚推；被其他插件拦截的 shove 走 `PostHandled`，信号消费者必须确认，不能直接播报；
3. guard 不修改 `z_lunge_cooldown`、`IsLunging()`、动画、扑击伤害或控制逻辑；
4. 建议不要同时把两个插件都作为生产方案；若测试参考插件，需注意它会改变 guard 日志（重复 `BLOCK` 会变成提前跳过，不再到达 guard）；
5. `（没必要使用）l4d2_hunter_lunge_shove_fix` 的 gamedata 只验证了 Linux；Windows 生产环境请勿直接使用；
6. 本包附带的 guard 二进制为 v1.1.0；源码可直接通过 SourcePawn 1.12 编译。

---

## License

本修复包随 `l4d2_fix` 仓库采用 **GPL-3.0-or-later**。SourceMod 插件组件按 GPLv3 兼容衍生作品处理；第三方依赖与签名说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
