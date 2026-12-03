#!/usr/bin/env bash
#
# 快捷键用：把聚焦窗口的 primary extent 在 1.0（满宽）和 0.5（半宽）之间来回切。
#
# Umbriel 没有「读当前 extent」的 IPC（windows --json 里只有几何，没有这个字段），
# 所以用几何反推：窗口宽度 / 输出逻辑宽度。实测本机 2048 宽的输出上，
#   满宽 w=2026 → 0.99，半宽 w=1007 → 0.49，取 0.75 当分界很稳。
# 好处是不记状态、外部改过宽度（Mod+Minus / Mod+R）之后也不会翻错方向。
set -u

FULL=1.0
HALF=0.5
SPLIT=0.75

# 聚焦窗口的输出和宽度；没有聚焦窗口就直接退出（快捷键按空不要报错）
win=$(umbriel windows --json | jq -r '[.[] | select(.active)][0] // empty | "\(.output) \(.w)"')
[[ -z "$win" ]] && exit 0
read -r output width <<<"$win"
[[ -z "${output:-}" || "$output" == "null" || "${width:-0}" -le 0 ]] && exit 0

out_w=$(umbriel outputs --json | jq -r --arg o "$output" '.[] | select(.name == $o) | .logical_size.width')
[[ -z "${out_w:-}" || "$out_w" == "null" || "$out_w" -le 0 ]] && exit 0

next=$(awk -v w="$width" -v W="$out_w" -v s="$SPLIT" -v full="$FULL" -v half="$HALF" \
    'BEGIN { printf "%s", (w / W > s) ? half : full }')

umbriel msg window-set-primary-extent "$next"
