# l4d2_virtual_shove_guard

> 修复高 tick 下 Hunter 在落地/飞扑收尾窗口被连续虚推，累计 4~5 次 shove 触发 250 秒杀的引擎 BUG。

- 插件：`l4d2_virtual_shove_guard.smx`
- 源码：`l4d2_virtual_shove_guard.sp`
- 版本：`1.1.0`
- 作者：`DeepSeek | Easy`
- gamedata：**无**
- 依赖：Left4DHooks（必需）；不需要 gamedata，也不直接使用 DHook detour

## 支持环境

- Left 4 Dead 2 专用服务器（Linux 已验证；Windows 依赖同一套 SourceMod/Left4DHooks forward，本包未单独实测）
- SourceMod 1.11+（推荐 1.12+）
- MetaMod:Source 1.11+
- **Left4DHooks**：必需
  - 使用 `L4D_OnShovedBySurvivor` pre-forward 拦截/放行；
  - 使用 `L4D2_OnEntityShoved` 系列 forward 标记实推；
  - 不依赖 Left4DHooks 的 gamedata 签名；Left4DHooks 自身运行环境（DHooks/SDKHooks 等）按其安装要求准备。

## 安装

将本目录中的 `left4dead2` 合并到服务器根目录：

```text
left4dead2/addons/sourcemod/plugins/l4d2_virtual_shove_guard.smx
left4dead2/addons/sourcemod/scripting/l4d2_virtual_shove_guard.sp
left4dead2/cfg/sourcemod/l4d2_virtual_shove_guard.cfg
```

- 确保服务器已加载 Left4DHooks；
- 配置文件由 `AutoExecConfig` 管理，使用 SourceMod 默认路径 `left4dead2/cfg/sourcemod/l4d2_virtual_shove_guard.cfg`；首次加载若缺失会自动生成；
- 如果服务器仍保留旧路径 `left4dead2/cfg/All_round_cfg/All_round_auto_cfg/Fix/l4d2_virtual_shove_guard.cfg`，请移动到 `cfg/sourcemod/` 或删除，让插件按默认路径重新生成；
- 若不使用该配置路径，可用 `sm_cvar` 直接设置 cvar；
- 本插件无 gamedata，无需复制 gamedata 文件，也不依赖 `All_round_record`。

## Console Variables

| cvar | 默认值 | 说明 |
|---|---|---|
| `l4d2_virtual_shove_guard_enable` | `1` | 插件总开关（`0`：关闭 \| `1`：开启） |
| `l4d2_virtual_shove_guard_debug` | `0` | 调试日志（`0`：关闭 \| `1`：开启） |

## 行为说明

### 1. 为什么要拦截重复虚推

Hunter 落地后，`CLunge` 的 `z_lunge_cooldown`（默认 0.1s）会让服务端 `CTerrorPlayer::IsLunging()` 继续返回 `true`，尽管实际 `m_isLunging` 与 `m_isAttemptingToPounce` 都已为 `false`。

`CTerrorGameMovement::HandleCustomCollision()` 的非扑击分支因此会在每个移动 tick 调用：

```text
OnLungedInto → OnShovedByLunge → OnShovedBySurvivor
```

`OnShovedBySurvivor` 不会因为已经硬直而提前返回，会持续把本次 shove 加入 `m_shoveTimes`；当计数达到 `m_shoveMaxCount`（4~5）时直接造成 250 `DMG_CLUB`。高 tick（如 128 tick）下，0.1s 内可产生约 12~13 次调用，足以超过阈值。

完整引擎机制见[项目首页 README](../../README.md)。

### 2. 放行第一次，拦截后续重复

插件在 `L4D_OnShovedBySurvivor` 中：

1. **实推判定**  
   若 `L4D2_OnEntityShoved` 已为本目标标记实推，则直接 `Plugin_Continue` 放行，不参与虚推拦截。实推包括：
   - 生还者 M2/枪托实际命中；
   - 对已被扑/被骑生还者的营救推击（`L4D2_OnEntityShoved` 的 entity 可能是生还者，插件会映射到对应 Hunter/Jockey）。

2. **硬直判定**  
   若目标当前处于引擎硬直状态，则 `Plugin_Handled` 拦截本次虚推：
   - 落地硬直：`m_staggerTimer` 已启动且未到期；
   - 空中排队硬直：目标离地、`m_staggerDist > 0`、`m_staggerTimer` 尚未启动。

3. **其余情况放行**  
   第一条虚推正常进入引擎 `OnShovedBySurvivor`，由引擎施加硬直；
   同时触发信号 forward（见下一节）。

### 3. 不设置伪造时间窗

插件不按“被推后 N 秒内都算硬直”这种时间窗口拦截；它只读取引擎当前的硬直状态。一旦 `CancelStagger`（如踩空、离开边缘等）清除了硬直，guard 立即放行下一次合法推击。

### 4. 不改变的东西

- 不修改 `z_lunge_cooldown`；
- 不修改 `IsLunging()` / `IsActive()` 语义；
- 不改变普通扑击、伤害、动画、硬直时长；
- 不触碰排队扑击（`UpdatePounce`）的控制链；
- 只拦截“硬直期间的虚推”，不拦截实推/枪托/营救。

## 信号支持（对外 forward）

v1.1.0 新增一个**仅通知、不改变拦截判定**的全局 forward：

```sourcepawn
forward void l4d2_virtual_shove_guard_OnVirtualShoveAllowed(int attacker, int victim);
```

### 触发条件

- `l4d2_virtual_shove_guard_enable=1`；
- `attacker` 是生还者，`victim` 是 Hunter 或 Jockey；
- 本次不是实推（没有实推标记）；
- `victim` 当前不处于硬直状态；
- 在 guard 返回 `Plugin_Continue`、引擎真正执行 `OnShovedBySurvivor` 之前触发。

以下情况**不会**触发：

- 被 `BLOCK` 拦截的重复虚推；
- 实推/枪托/营救；
- 插件被禁用；
- 目标不是 Hunter/Jockey。

### 为什么需要这个信号

本 BUG 的虚推走的是 `CTerrorGameMovement::HandleCustomCollision` 的**非扑击碰撞分支**：

- `m_isAttemptingToPounce=0`
- 实际 `m_isLunging=0`
- 仅 cooldown 让 `IsLunging()=true`

它虽然会触发 `player_shoved` 事件并走到 `OnShovedBySurvivor`，但不满足常规 Hunter deadstop 检测的 `attempting=1` / 空中扑击条件。因此大部分技能检测/播报插件不会播报它。

guard 提供该 forward，使播报/技能检测插件能够获得一个明确的“本次虚推已被放行”的信号，而无需各自重新解析 cooldown 状态。

### 消费者必须确认 Post / PostHandled

forward 只表示 guard 放行了本次虚推，不保证之后没有其他防推插件拦截。消费者应：

```sourcepawn
// 1. 收到信号：排队，不立即播报
public void l4d2_virtual_shove_guard_OnVirtualShoveAllowed(int attacker, int victim)
{
    // 记录 pending deadstop (attacker, victim)
}

// 2. 引擎实际执行完 OnShovedBySurvivor 后再确认
public void L4D_OnShovedBySurvivor_Post(int client, int victim, const float vecDir[3])
{
    // 确认 pending：播报/计分/MVP
}

// 3. 被其他防推插件拦截时取消
public void L4D_OnShovedBySurvivor_PostHandled(int client, int victim, const float vecDir[3])
{
    // 取消 pending
}
```

`All_round_record` v1.8.0+ 已经实现了这一回调：

- 接收信号；
- 过滤存活 Hunter、`m_isAttemptingToPounce == 0`、`m_pounceVictim <= 0`；
- 在 `Post` 后按一次 deadstop 播报/计分/MVP；
- 在 `PostHandled` 取消。

其他播报插件可订阅同名 forward 并按同样模式实现。guard 本身不依赖 AR，也不会强制或修改其他播报插件。

## 调试与验证

```text
sm_cvar l4d2_virtual_shove_guard_debug 1
```

复现条件：高 tick 服务器，Hunter 极限距离飞扑/落地，生还者按住右键并面向 Hunter。

预期日志：

```text
[VSGuard] ALLOW virtual shove | attacker=Easy(1) victim=Hunter(2) class=Hunter | health=250 attempting=0 | reason=not_staggered | staggerRemain=... staggerDist=0.0
[VSGuard] BLOCK virtual shove | attacker=Easy(1) victim=Hunter(2) class=Hunter | health=250 attempting=0 | reason=stagger | staggerRemain=... staggerDist=...
[VSGuard] BLOCK virtual shove | ...
```

- 第一条虚推 `ALLOW`，Hunter 进入硬直；
- 后续重复虚推 `BLOCK`，不会累计到 250；
- 实推/枪托/营救预期出现 `REAL-ALLOW real shove`；
- 接入 AR v1.8.0+ 时，同一次场景应只播报一次虚推 deadstop。

> 如果同时加载了 `（没必要使用）l4d2_hunter_lunge_shove_fix`，重复虚推会在到达 guard 前被该插件跳过，因此 guard 日志只会出现一次 `ALLOW`、不再刷 `BLOCK`；这是预期行为，也正说明参考插件与 guard 的外部效果高度重叠。

## 已知边界

1. 第一下虚推仍然会被放行；这是为了保留引擎原生硬直与信号。插件的目标是阻止重复虚推累计到 250，而不是禁止第一下虚推。
2. 拦截依赖引擎在第一次虚推后建立硬直。若首次虚推未使目标进入硬直（例如特殊状态/未来引擎改动），guard 不会凭空拦截后续调用。
3. 插件不处理 `HandleCustomCollision` 在调用 `OnLungedInto` 之前的 `TryOtherPlayerMove` 推挤；该推挤不会造成 250 或重复播报。
4. 实推标记有 0.25 秒保护窗口（正常由 `L4D2_OnEntityShoved_Post` / `PostHandled` 立即清理），用于避免同一帧内实推被误判为虚推。
5. 插件不修改 `z_lunge_cooldown`；改小该 cvar 会影响攻击锁定、动画、碰撞等其他语义，且不能覆盖所有路径，不建议用它来修复本 BUG。

## 编译

```text
spcomp64.exe left4dead2/addons/sourcemod/scripting/l4d2_virtual_shove_guard.sp -i left4dead2/addons/sourcemod/scripting/include -o left4dead2/addons/sourcemod/plugins/l4d2_virtual_shove_guard.smx
```

依赖标准 SourceMod includes、`<sdktools>`、`<left4dhooks>`。

## License

本插件随仓库采用 **GPL-3.0-or-later**；第三方说明见 [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)。
