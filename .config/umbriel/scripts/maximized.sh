#!/usr/bin/env bash
#
# 跟着「当前聚焦窗口是否最大化」切换 Noctalia 的顶栏和 dock：
#
#   最大化   → bar 和 dock 都转「自动隐藏」（鼠标贴边才出来）+ 关掉两者的预留区
#   其他情况 → bar 和 dock 都常住 + 打开两者的预留区
#
# 为什么这么写（2026-12 加 dock 和预留区时实测的结论）：
#   * bar 用 on/off，不用 smart。实测（截图 + layers）：`bar-auto-hide-set smart`
#     在 Noctalia 5.6 + Umbriel 下等价于 on——非最大化窗口聚焦时顶栏照样收起来，
#     它自己的「最大化」判定没生效；反正最大化/非最大化是我们自己从 Umbriel
#     事件里算出来的，直接下发 on/off 更可靠，也不需要它再判断一次。
#   * bar-auto-hide-set 必须放在最后一步。它是临时覆盖，`config-set`（改
#     reserve_space）会重载顶栏配置并把它冲掉：先 on 再 config-set，顶栏会重新
#     冒出来；先 config-set 再 on，才真正藏住。改顺序前先想想这条。
#   * bar 的 auto-hide 自己不释放空间：auto-hide 时那 40px 的 exclusive_zone
#     还在，最大化窗口照样被顶下去一条缝，所以要另外把 reserve_space 关掉。
#     bar-reserve-toggle 是「盲翻」——脚本重启后不知道当前是开是关，翻错就反了，
#     因此统一用 config-set 这种写绝对值的方式。
#   * dock 没有 bar-auto-hide-set 那样的开关，用 `config-set dock.auto_hide`
#     控制（截图验证过：true 立刻从底部收起、贴边才回来；false 常驻）。
#     两个坑：
#       1) `config-set dock.smart_auto_hide` 这个「智能」开关是坏的——实测
#          auto_hide=false 时它仍会把 dock 藏起来，导致「取消最大化后 dock 不回来」。
#          所以先把它关掉，隐藏时机完全由本脚本决定；退出时也不恢复它。
#       2) dock 自动隐藏后 86px 的 exclusive_zone 还在（和 bar 一样），所以
#          reserve_space 也要一起关，否则最大化窗口底下留一条空。
#     不要用 dock-hide：那是彻底隐藏、不会随鼠标贴边回来，不是「智能」。
#   * config-set 改的是 ~/.local/state/noctalia/settings.toml 的运行时状态，
#     不碰 dotfiles 里的 noctalia-config.toml，但会落盘，所以退出时要还原。
#
# 事件流这部分沿用 2026-11 的修复（原注释保留）：
#   * `umbriel subscribe windows` 每行是一条 {"event":"windows","data":[...]} 完整快照；
#   * compositor 对「不读数据」的订阅者有 256 KiB 背压上限，超了直接断开
#     （日志：`[ipc] subscriber fd N is not draining (...) , disconnecting`）；
#   * `umbriel subscribe` 收到 EOF 时静默退出（exit 0），旧写法 `while read` 于是自然结束，
#     看起来就是「脚本自己结束了」，没有任何报错。
#   旧写法每条事件都要再跑一次 `umbriel windows --json` + 3 个 jq 子进程（实测约 20 ms/条，
#   而上限约 88 条），拖拽窗口时事件按帧上报，几十秒就能把队列撑爆。
#
#   现在的做法：
#     1. 直接用事件负载里的 `data`，不再二次查询；
#     2. 解析交给 jq 流式处理（实测 1000 条事件约 5 ms），bash 侧只做字符串比较；
#     3. 事件是完整快照，连续到达时只保留最新一条，避免抖动；
#     4. 外层重连：万一仍被断开（compositor 重启、极端风暴），2 秒后自动续上。

set -u

BAR_NAME="${BAR_NAME:-top_main}"
RETRY=3
LAST_STATE=""

log() { printf '[maximize-bar] %s\n' "$*"; }

# 一个状态要做的全部动作。都是「设成某个值」而不是「翻转」，重复执行无副作用。
set_state() {
    case "$1" in
        SMART)
            noctalia msg config-set dock.smart_auto_hide false >/dev/null &&
            noctalia msg config-set dock.auto_hide true >/dev/null &&
            noctalia msg config-set dock.reserve_space false >/dev/null &&
            noctalia msg config-set "bar.$BAR_NAME.reserve_space" false >/dev/null &&
            noctalia msg bar-auto-hide-set on "$BAR_NAME" >/dev/null
            ;;
        NORMAL)
            noctalia msg config-set dock.auto_hide false >/dev/null &&
            noctalia msg config-set dock.reserve_space true >/dev/null &&
            noctalia msg config-set "bar.$BAR_NAME.reserve_space" true >/dev/null &&
            noctalia msg bar-auto-hide-set off "$BAR_NAME" >/dev/null
            ;;
        *) return 0 ;;
    esac
}

apply_state() {
    local state="$1"

    [[ "$state" == "$LAST_STATE" ]] && return 0

    if set_state "$state"; then
        LAST_STATE="$state"
        case "$state" in
            SMART)  log "最大化：顶栏/dock 转自动隐藏，预留区关闭" ;;
            NORMAL) log "非最大化：顶栏/dock 常住，预留区打开" ;;
        esac
        return 0
    fi

    log "应用 $state 失败（noctalia 还没起来？）"
    return 1
}

# 退出/被杀时还原，避免把「最大化」那套状态留给下一次登录。
restore() {
    trap - EXIT INT TERM
    noctalia msg config-set dock.auto_hide false >/dev/null 2>&1
    noctalia msg config-set dock.reserve_space true >/dev/null 2>&1
    # 注意：这里不把 dock.smart_auto_hide 恢复成 true。Noctalia 5.6 的这个
    # 「智能」判定有 bug：auto_hide=false 时它依然可能把 dock 藏着（实测过），
    # 恢复它反而会让 dock 在脚本退出后消失。关着它、由本脚本控制 auto_hide 最稳。
    noctalia msg config-set "bar.$BAR_NAME.reserve_space" true >/dev/null 2>&1
    noctalia msg bar-auto-hide-set off "$BAR_NAME" >/dev/null 2>&1
    log "退出：顶栏/dock/预留区已恢复"
}
trap restore EXIT
trap 'exit 0' INT TERM

# 事件流 → 每行一个状态。没有聚焦窗口时 jq 不输出任何内容，保持现状。
watch_once() {
    umbriel subscribe windows | jq --unbuffered -r '
        [ .data[] | select(.active == true) ][0] // empty
        | if .maximized then "SMART" else "NORMAL" end
    '
}

log "开始监听 Umbriel 窗口事件"
log "目标 Bar: $BAR_NAME（dock 跟随同一状态）"

while :; do
    while IFS= read -r state; do
        # 事件是完整快照：积压时只保留最新的一条，不必逐条应用
        # 注意：`read -t 0` 只探测、不读取也不赋值（变量在 set -u 下会未定义），
        # 所以这里给一个极小的超时，命中时才会真正读走一行。
        while IFS= read -r -t 0.01 next; do
            state="$next"
        done

        # 失败时重试几次（开机时 noctalia 可能还没起来），仍失败就等下一条事件。
        for _ in $(seq "$RETRY"); do
            apply_state "$state" && break
            sleep 0.5
        done
    done < <(watch_once)

    log "事件流断开，2 秒后重连"
    sleep 2
done
