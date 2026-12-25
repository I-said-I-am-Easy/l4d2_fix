/**
 * l4d2_virtual_shove_guard.sp  (v1.1.0)
 *
 * 修复 L4D2 高 tick / 高移动步进频率下 Hunter 虚推连续命中导致 250 秒杀的引擎 BUG。
 *
 * 现象：
 *   Hunter 在极限距离飞扑、即将落地时被生还者右键虚推；首次虚推后 Hunter 已进入硬直，
 *   但落地收尾的 CLunge 冷却（z_lunge_cooldown，默认 0.1s）仍让 IsLunging() 为 true。
 *   CTerrorGameMovement 非扑击碰撞分支每帧调用 OnLungedInto -> OnShovedByLunge ->
 *   OnShovedBySurvivor，在 128 tick/高步进下 0.1s 内累计 4~5 次 shove，触发 250 DMG_CLUB。
 *   该问题在完全没有插件的纯净高 tick 服务器也可复现。
 *
 * 修复思路（硬直期间拦截重复虚推）：
 *   1. 正常第一次虚推放行：引擎会把 Hunter/Jockey 置为硬直（空中排队硬直/落地硬直）；
 *   2. 之后只依据引擎当前的硬直状态拦截虚推：
 *      - m_staggerTimer 已启动且未到期（落地硬直）；
 *      - 目标离地 + m_staggerDist > 0 + staggerTimer 尚未启动（空中排队硬直）；
 *      不设任何“被推后 N 秒内都算硬直”的时间窗口，硬直一旦被 CancelStagger（如踩空/
 *      离开边缘）即时解除，生还者可以立刻再次推开特感。
 *   3. 只拦截“虚推”（非实推）；实推 M2、营救、真实推击一律放行。
 *      Hunter/Jockey 的实推（CTerrorWeapon::OnHit）会先触发 L4D2_OnEntityShoved；
 *      用该回调标记“当前是实推”，L4D_OnShovedBySurvivor 中直接放行。
 *
 * 调试日志（默认关闭；l4d2_virtual_shove_guard_debug 1 开启）：
 *   - [VSGuard] ALLOW virtual shove ...  放行一次虚推
 *   - [VSGuard] BLOCK virtual shove ...  拦截一次虚推
 *   - [VSGuard] REAL-ALLOW real shove ... 实推放行（用于区分实推/虚推）
 *   每次检测到虚推都会输出 ALLOW 或 BLOCK 之一。
 *
 * 依赖：Left4DHooks（仅用 L4D_OnShovedBySurvivor / L4D2_OnEntityShoved 系列 forward，无 gamedata/detour）。
 * 不修改 z_lunge_cooldown，不全局缩短冷却，不改变普通扑击/硬直时长/动画。
 *
 * 对外 forward（v1.1.0 新增，仅通知，不改变拦截/放行判定）：
 *   - l4d2_virtual_shove_guard_OnVirtualShoveAllowed(attacker, victim)
 *     仅当一次“虚推”被本插件实际放行（返回 Plugin_Continue，且不是实推/硬直期拦截）
 *     时触发；All_round_record 用它补充检测此前无法识别的 Hunter 虚推 deadstop。
 */

#pragma semicolon 1
#pragma tabsize 4
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <left4dhooks>

#define TEAM_SURVIVOR    2
#define TEAM_INFECTED    3
#define ZC_HUNTER        3
#define ZC_JOCKEY        5

#define REAL_SHOVE_GRACE 0.25    // 实推标记的有效时间（正常由 Post/PostHandled 立即清理）

/**
 * 一次虚推被本插件放行时触发。
 *
 * 说明：
 *   - 只在本插件启用（enable=1）、目标不是实推且当前不在硬直期时触发；
 *   - 被拦截的重复虚推（BLOCK）不会触发；
 *   - 仅为通知，不影响引擎是否执行 shove，也不改变任何拦截判定；
 *   - 触发时引擎尚未执行 OnShovedBySurvivor；消费者应等 Left4DHooks 的
 *     Post / PostHandled 确认是否真正执行。
 *
 * @param attacker  推人的生还者
 * @param victim    被推的 Hunter / Jockey
 */
forward void  l4d2_virtual_shove_guard_OnVirtualShoveAllowed(int attacker, int victim);

ConVar        g_hEnable;
ConVar        g_hDebug;

GlobalForward g_hFwdVirtualShoveAllowed;

float         g_fRealShoveUntil[MAXPLAYERS + 1];

public Plugin myinfo =
{
    name        = "Hunter/Jockey Virtual Shove Guard",
    author      = "DeepSeek | Easy",
    description = "修复高tick下Hunter在极限距离下会被虚推秒杀的BUG",
    version     = "1.1.0",
    url         = " "
};

public void OnPluginStart()
{
    g_hEnable = CreateConVar(
        "l4d2_virtual_shove_guard_enable", "1",
        "=== 插件总开关（0：关 | 1：开） === ",
        FCVAR_NONE, true, 0.0, true, 1.0);
    g_hDebug = CreateConVar(
        "l4d2_virtual_shove_guard_debug", "0",
        "=== 调试日志（0：关 | 1：开） === ",
        FCVAR_NONE, true, 0.0, true, 1.0);

    g_hFwdVirtualShoveAllowed = CreateGlobalForward(
        "l4d2_virtual_shove_guard_OnVirtualShoveAllowed",
        ET_Ignore, Param_Cell, Param_Cell);

    AutoExecConfig(true, "l4d2_virtual_shove_guard");

    HookEvent("round_start", Event_RoundReset, EventHookMode_PostNoCopy);
    HookEvent("round_end", Event_RoundReset, EventHookMode_PostNoCopy);
    HookEvent("map_transition", Event_RoundReset, EventHookMode_PostNoCopy);
    HookEvent("player_death", Event_PlayerDeath, EventHookMode_Post);
    HookEvent("player_spawn", Event_PlayerSpawn, EventHookMode_Post);
}

public void OnMapStart()
{
    ResetAllState();
}

public void OnClientDisconnect(int client)
{
    ClearClient(client);
}

public void Event_RoundReset(Event event, const char[] name, bool dontBroadcast)
{
    ResetAllState();
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    ClearClient(client);
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
    int client = GetClientOfUserId(event.GetInt("userid"));
    ClearClient(client);
}

// ============================================================================
// 实推检测：CTerrorWeapon::OnHit 是 CTerrorWeapon 的实推路径，先于 OnShovedBySurvivor。
// 标记本次 shove 为实推；L4D_OnShovedBySurvivor 中实推一律放行。
// ============================================================================
public Action L4D2_OnEntityShoved(int client, int entity, int weapon, float vecDir[3], bool bIsHighPounce)
{
    if (!g_hEnable.BoolValue)
        return Plugin_Continue;

    MarkRealShoveForEntity(entity);
    return Plugin_Continue;
}

public void L4D2_OnEntityShoved_Post(int client, int entity, int weapon, const float vecDir[3], bool bIsHighPounce)
{
    ClearRealShoveForEntity(entity);
}

public void L4D2_OnEntityShoved_PostHandled(int client, int entity, int weapon, const float vecDir[3], bool bIsHighPounce)
{
    ClearRealShoveForEntity(entity);
}

// 实推的 L4D2 forward 中，entity 可能是被扑/被骑的生还者（实推会转移到 Hunter/Jockey）。
void MarkRealShoveForEntity(int entity)
{
    if (entity < 1 || entity > MaxClients || !IsClientInGame(entity))
        return;

    if (IsTrackedInfected(entity))
    {
        g_fRealShoveUntil[entity] = GetEngineTime() + REAL_SHOVE_GRACE;
        return;
    }

    if (GetClientTeam(entity) == TEAM_SURVIVOR)
    {
        int hunter = GetEntPropEnt(entity, Prop_Send, "m_pounceAttacker");
        if (hunter >= 1 && hunter <= MaxClients && IsTrackedInfected(hunter))
            g_fRealShoveUntil[hunter] = GetEngineTime() + REAL_SHOVE_GRACE;

        int jockey = GetEntPropEnt(entity, Prop_Send, "m_jockeyAttacker");
        if (jockey >= 1 && jockey <= MaxClients && IsTrackedInfected(jockey))
            g_fRealShoveUntil[jockey] = GetEngineTime() + REAL_SHOVE_GRACE;
    }
}

void ClearRealShoveForEntity(int entity)
{
    if (entity < 1 || entity > MaxClients || !IsClientInGame(entity))
        return;

    g_fRealShoveUntil[entity] = 0.0;

    if (GetClientTeam(entity) == TEAM_SURVIVOR)
    {
        int hunter = GetEntPropEnt(entity, Prop_Send, "m_pounceAttacker");
        if (hunter >= 1 && hunter <= MaxClients)
            g_fRealShoveUntil[hunter] = 0.0;

        int jockey = GetEntPropEnt(entity, Prop_Send, "m_jockeyAttacker");
        if (jockey >= 1 && jockey <= MaxClients)
            g_fRealShoveUntil[jockey] = 0.0;
    }
}

// ============================================================================
// 虚推检测 / 硬直守卫
// ============================================================================
public Action L4D_OnShovedBySurvivor(int attacker, int victim, const float vecDir[3])
{
    if (!g_hEnable.BoolValue)
        return Plugin_Continue;

    if (attacker < 1 || attacker > MaxClients || !IsClientInGame(attacker)
        || GetClientTeam(attacker) != TEAM_SURVIVOR)
        return Plugin_Continue;

    if (!IsTrackedInfected(victim))
        return Plugin_Continue;

    float now = GetEngineTime();

    // 实推（M2/枪托）标记：始终放行，不参与硬直期虚推拦截。
    if (g_fRealShoveUntil[victim] > now)
    {
        if (g_hDebug.BoolValue)
            LogShove("REAL-ALLOW", attacker, victim, "weapon_shove");
        return Plugin_Continue;
    }

    // 只依据引擎当前硬直状态拦截：不设“被推后 N 秒内都算硬直”的时间窗口。
    if (IsVictimStaggered(victim))
    {
        if (g_hDebug.BoolValue)
            LogShove("BLOCK", attacker, victim, "stagger");

        return Plugin_Handled;
    }

    if (g_hDebug.BoolValue)
        LogShove("ALLOW", attacker, victim, "not_staggered");

    // 仅通知：本次“虚推”被放行（不是实推，也不在硬直期拦截）。
    // 被拦截的重复虚推走上面的 BLOCK 分支，不会触发。
    if (g_hFwdVirtualShoveAllowed != null)
    {
        Call_StartForward(g_hFwdVirtualShoveAllowed);
        Call_PushCell(attacker);
        Call_PushCell(victim);
        Call_Finish();
    }

    return Plugin_Continue;
}

// ============================================================================
// 状态判断 / 日志 / 清理
// ============================================================================

bool IsTrackedInfected(int client)
{
    if (client < 1 || client > MaxClients || !IsClientInGame(client))
        return false;
    if (!IsPlayerAlive(client) || GetClientTeam(client) != TEAM_INFECTED)
        return false;

    int zclass = GetEntProp(client, Prop_Send, "m_zombieClass");
    return (zclass == ZC_HUNTER || zclass == ZC_JOCKEY);
}

// 判断是否在当前硬直中，覆盖：
//   - 已启动且未到期的 m_staggerTimer（落地硬直）；
//   - 空中排队硬直：OnShovedBySurvivor 在目标离地时会设置 m_staggerDist 并排队，
//     但不启动 m_staggerTimer（要等落地 UpdateStagger 才启动）；
//     因此额外判断“离地 + m_staggerDist>0 + staggerTimer 尚未启动”。
//   - 硬直一旦被 CancelStagger（如踩空/离开边缘）会清 timer/dist，本函数立即返回 false，
//     不会再被任何残留时间窗挡住。
//   注意：非玩家控制模式下 AI 的旧 m_staggerDist 可能在 timer 到期后残留，不能仅凭
//   m_staggerDist>0 判断硬直，必须结合 timer 状态与是否离地。
bool IsVictimStaggered(int client)
{
    if (client < 1 || client > MaxClients)
        return false;

    float staggerTimer = 0.0;
    bool  hasTimer     = HasEntProp(client, Prop_Send, "m_staggerTimer");
    if (hasTimer)
    {
        staggerTimer = GetEntPropFloat(client, Prop_Send, "m_staggerTimer", 1);
        if (staggerTimer > 0.0 && staggerTimer >= GetGameTime())
            return true;
    }

    if (HasEntProp(client, Prop_Send, "m_staggerDist")
        && GetEntPropFloat(client, Prop_Send, "m_staggerDist") > 0.0)
    {
        // 空中排队硬直：staggerTimer 尚未启动（通常 <= 0）。
        // 若 timer 曾是旧值 >0，则不要误判。
        if (GetEntPropEnt(client, Prop_Data, "m_hGroundEntity") == -1
            && (!hasTimer || staggerTimer <= 0.0))
            return true;
    }

    return false;
}

void LogShove(const char[] action, int attacker, int victim, const char[] reason)
{
    char victimClass[16];
    if (GetEntProp(victim, Prop_Send, "m_zombieClass") == ZC_HUNTER)
        strcopy(victimClass, sizeof(victimClass), "Hunter");
    else
        strcopy(victimClass, sizeof(victimClass), "Jockey");

    float staggerRemain = 0.0;
    if (HasEntProp(victim, Prop_Send, "m_staggerTimer"))
        staggerRemain = GetEntPropFloat(victim, Prop_Send, "m_staggerTimer", 1) - GetGameTime();

    float staggerDist = 0.0;
    if (HasEntProp(victim, Prop_Send, "m_staggerDist"))
        staggerDist = GetEntPropFloat(victim, Prop_Send, "m_staggerDist");

    PrintToServer(
        "[VSGuard] %s %s shove | attacker=%N(%d) victim=%N(%d) class=%s | health=%d attempting=%d | reason=%s | staggerRemain=%.2f staggerDist=%.1f",
        action,
        (strcmp(action, "REAL-ALLOW", false) == 0) ? "real" : "virtual",
        attacker,
        attacker,
        victim,
        victim,
        victimClass,
        GetClientHealth(victim),
        GetEntProp(victim, Prop_Send, "m_isAttemptingToPounce", 1),
        reason,
        staggerRemain,
        staggerDist);
}

void ClearClient(int client)
{
    if (client < 1 || client > MaxClients)
        return;

    g_fRealShoveUntil[client] = 0.0;
}

void ResetAllState()
{
    for (int i = 0; i <= MAXPLAYERS; i++)
        ClearClient(i);
}
