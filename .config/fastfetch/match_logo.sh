#!/usr/bin/env bash
LOGO_DIR="$HOME/.config/fastfetch/logos"
OUT_LINK="$HOME/.config/fastfetch/current_logo.png"
HEX="${1#\#}"

# 用 awk 解析 RGB 并计算 HSL 色相，直接输出颜色名
COLOR=$(awk -v hex="$HEX" 'BEGIN {
  r = strtonum("0x" substr(hex,1,2)) / 255
  g = strtonum("0x" substr(hex,3,2)) / 255
  b = strtonum("0x" substr(hex,5,2)) / 255

  max = r; if (g > max) max = g; if (b > max) max = b
  min = r; if (g < min) min = g; if (b < min) min = b
  d = max - min
  l = (max + min) / 2

  if (d == 0) { s = 0; h = 0 }
  else {
    s = (l > 0.5) ? d / (2 - max - min) : d / (max + min)
    if (max == r)      h = (g - b) / d + (g < b ? 6 : 0)
    else if (max == g) h = (b - r) / d + 2
    else               h = (r - g) / d + 4
    h *= 60
  }

  if (s < 0.10 || l < 0.08 || l > 0.95) print "gray"
  else if (h < 15 || h >= 340) print "red"
  else if (h < 45)  print "orange"
  else if (h < 70)  print "yellow"
  else if (h < 160) print "green"
  else if (h < 200) print "cyan"
  else if (h < 245) print "blue"
  else if (h < 315) print "purple"
  else              print "pink"}'
  )

TARGET="$LOGO_DIR/${COLOR}.png"
[ -f "$TARGET" ] || TARGET="$LOGO_DIR/gray.png"
ln -sf "$TARGET" "$OUT_LINK"
